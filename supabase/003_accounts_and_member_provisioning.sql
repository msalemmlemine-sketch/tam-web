-- Apply after 002 (staging first). Duplicate links must be reviewed, never auto-merged.
begin;
create unique index if not exists profiles_one_account_per_member
  on public.profiles(member_sync_uuid) where member_sync_uuid is not null;

-- Profile mutations have one authorized path. The function owner bypasses RLS
-- only after validating the live actor and writing the audit entry in the same transaction.
drop policy if exists profiles_admin_update on public.profiles;
drop policy if exists profiles_admin_select on public.profiles;
create policy profiles_admin_select on public.profiles for select
  using (id = auth.uid() or public.is_admin());
revoke insert, update, delete on public.profiles from authenticated, anon;

create or replace function public.manage_account_access(
  target_id uuid,
  requested_role text default null,
  requested_active boolean default null
) returns void
language plpgsql security definer set search_path = ''
as $$
declare
  target public.profiles%rowtype;
  next_role text;
  next_active boolean;
begin
  perform pg_catalog.pg_advisory_xact_lock(432698701);
  if public.is_admin() is distinct from true then
    raise exception 'Administrator permission required' using errcode = '42501';
  end if;
  if requested_role is not null and requested_role not in (
    'administrator', 'organization_secretary', 'finance_secretary',
    'regional_captain', 'member'
  ) then
    raise exception 'Invalid account role';
  end if;
  select * into target from public.profiles where id = target_id for update;
  if not found then raise exception 'Account does not exist'; end if;
  next_role := coalesce(requested_role, target.role);
  next_active := coalesce(requested_active, target.is_active);
  if (next_role, next_active) is not distinct from (target.role, target.is_active) then
    return;
  end if;
  if next_role = 'member' and target.role <> 'member' and target.member_sync_uuid is null then
    raise exception 'Member role requires a linked member';
  end if;
  if target.id = auth.uid() and (not next_active or next_role <> target.role) then
    raise exception 'Administrators cannot disable or change their own role';
  end if;
  if target.is_active and target.role in ('administrator','admin')
     and (not next_active or next_role not in ('administrator','admin'))
     and not exists (
       select 1 from public.profiles
        where id <> target_id and is_active and role in ('administrator','admin')
     ) then
    raise exception 'At least one active administrator is required';
  end if;
  update public.profiles set role = next_role, is_active = next_active where id = target_id;
  insert into public.audit_logs(actor_id, actor_role, action, entity, entity_id, details)
  values (auth.uid(), public.current_role(), 'update', 'account_access', target_id::text,
    pg_catalog.jsonb_build_object('before_role', target.role, 'after_role', next_role,
      'before_active', target.is_active, 'after_active', next_active));
end;
$$;
revoke all on function public.manage_account_access(uuid,text,boolean) from public;
grant execute on function public.manage_account_access(uuid,text,boolean) to authenticated;

-- An active member sees no organization-wide fund tables.
drop policy if exists expenses_select on public.regional_expenses;
create policy expenses_select on public.regional_expenses for select using (
  public.is_admin() or public.current_role() in ('organization_secretary','finance_secretary','regional_captain')
);
drop policy if exists opening_select on public.fund_opening_overrides;
create policy opening_select on public.fund_opening_overrides for select using (
  public.is_admin() or public.current_role() in ('organization_secretary','finance_secretary','regional_captain')
);

-- Observe actual Auth password changes. Only admins/service clients can set
-- app_metadata; a password set under a new issuance marker stays temporary.
create or replace function public.tam_observe_auth_password_change()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  update public.profiles set must_change_password =
    (old.raw_app_meta_data ->> 'tam_temporary_password_issuance') is distinct from
    (new.raw_app_meta_data ->> 'tam_temporary_password_issuance')
  where id = new.id;
  return new;
end;
$$;
revoke all on function public.tam_observe_auth_password_change() from public;
drop trigger if exists tam_auth_password_changed on auth.users;
create trigger tam_auth_password_changed after update of encrypted_password on auth.users
  for each row when (old.encrypted_password is distinct from new.encrypted_password)
  execute function public.tam_observe_auth_password_change();

-- Keep the app's existing post-update call, but never clear the flag directly.
create or replace function public.clear_must_change_password() returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.profiles where id = auth.uid() and is_active and not must_change_password
  ) then
    raise exception 'A verified password change is required' using errcode = '42501';
  end if;
end;
$$;
revoke all on function public.clear_must_change_password() from public;
grant execute on function public.clear_must_change_password() to authenticated;

-- Resume by stable ID so a single rejected member cannot block the following batch.
create or replace function public.pending_member_provisions(after_id uuid default null)
returns table(member_sync_uuid uuid)
language plpgsql security definer set search_path = ''
as $$
begin
  if coalesce(public.current_role(), '') not in ('administrator','admin','organization_secretary') then
    raise exception 'Provisioning permission required' using errcode = '42501';
  end if;
  return query
    select m.sync_uuid from public.members m
    where m.sync_uuid is not null and not coalesce(m.is_archived, false)
      and (after_id is null or m.sync_uuid > after_id)
      and not exists (select 1 from public.profiles p where p.member_sync_uuid = m.sync_uuid)
    order by m.sync_uuid
    limit 25;
end;
$$;
revoke all on function public.pending_member_provisions(uuid) from public;
grant execute on function public.pending_member_provisions(uuid) to authenticated;

-- GoTrue creates the profile in the same transaction as the Auth user. Only
-- server-controlled app_metadata can authorize automatic linkage or a staff role.
create or replace function public.handle_new_auth_user()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  purpose text := new.raw_app_meta_data ->> 'tam_purpose';
  account_role text := 'member';
  linked_member uuid;
  enabled boolean := false;
begin
  if purpose = 'member_provisioning' then
    linked_member := (new.raw_app_meta_data ->> 'tam_member_sync_uuid')::uuid;
    if linked_member is null or not exists (
      select 1 from public.members m where m.sync_uuid = linked_member and not coalesce(m.is_archived,false)
    ) then raise exception 'Member is not eligible'; end if;
    enabled := true;
  elsif purpose = 'admin_staff_creation' then
    account_role := new.raw_app_meta_data ->> 'tam_role';
    if account_role is null or account_role not in ('administrator','organization_secretary','finance_secretary','regional_captain') then
      raise exception 'Unsupported staff role';
    end if;
    enabled := true;
  end if;
  insert into public.profiles(id, username, display_name, role, member_sync_uuid, is_active, must_change_password)
  values (new.id, coalesce(new.raw_user_meta_data->>'username', split_part(coalesce(new.email,''),'@',1)),
    coalesce(new.raw_user_meta_data->>'display_name', split_part(coalesce(new.email,''),'@',1)),
    account_role, linked_member, enabled, true);
  return new;
end;
$$;
commit;

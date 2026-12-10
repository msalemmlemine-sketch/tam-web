begin;
set local lock_timeout = '5s';

-- Scope and eligibility checked on both listing and account creation.
create or replace function public.tam_members_awaiting_credentials(
  target uuid default null
)
returns table(member_key uuid, member_name text, login_name text)
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.is_active
      and p.role in ('administrator','admin')
  ) then raise exception 'Administrator required' using errcode='42501'; end if;

  return query
  select m.sync_uuid, m.name::text, lower(btrim(m.guide))
  from public.members m
  where m.sync_uuid is not null and (target is null or m.sync_uuid=target)
    and not coalesce(m.is_archived,false) and m.membership_status='active'
    and lower(btrim(m.guide)) ~ '^[a-z0-9][a-z0-9._-]{0,44}$'
    and not exists (select 1 from public.members other
      where other.id<>m.id and lower(btrim(other.guide))=lower(btrim(m.guide))
        and not coalesce(other.is_archived,false) and other.membership_status='active')
    and not exists (select 1 from public.profiles p where p.member_sync_uuid=m.sync_uuid
      or p.member_id::text in (m.id::text,m.legacy_id::text)
      or lower(p.username)=lower(btrim(m.guide)))
    and not exists (select 1 from auth.users u
      where lower(u.email)=lower(btrim(m.guide))||'@tam.local')
  order by m.name,m.sync_uuid limit 100;
end $$;
revoke all on function public.tam_members_awaiting_credentials(uuid) from public, anon;
grant execute on function public.tam_members_awaiting_credentials(uuid) to authenticated;

-- GoTrue's per-account transaction commits credentials and profile together.
-- Only server-controlled metadata can assign a role or opt into hand delivery.
create or replace function public.tam_create_scoped_auth_profile()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  purpose text := new.raw_app_meta_data->>'tam_purpose';
  role_key text := 'member';
  enabled boolean := false;
  target uuid;
  member_row public.members%rowtype;
  account public.profiles%rowtype;
  username_key text := lower(coalesce(nullif(new.raw_user_meta_data->>'username',''),split_part(new.email,'@',1)));
  name_label text := coalesce(nullif(new.raw_user_meta_data->>'display_name',''),username_key,'حساب جديد');
begin
  if purpose in ('member_provisioning','staff_issued_member') then
    target := (new.raw_app_meta_data->>'tam_member_sync_uuid')::uuid;
    select * into member_row from public.members m where m.sync_uuid=target
      and not coalesce(m.is_archived,false) and m.membership_status='active'
      for update;
    if not found then raise exception 'Member is not eligible'; end if;
    if purpose='staff_issued_member' then
      username_key := lower(btrim(member_row.guide));
      if username_key is null or username_key !~ '^[a-z0-9][a-z0-9._-]{0,44}$'
        or lower(new.email) is distinct from username_key||'@tam.local'
        or exists (select 1 from public.members other
          where other.id<>member_row.id and lower(btrim(other.guide))=username_key
            and not coalesce(other.is_archived,false) and other.membership_status='active')
      then raise exception 'Member login is ambiguous or invalid'; end if;
    end if;
    if exists (select 1 from public.profiles p where p.member_sync_uuid=target
      or p.member_id::text in (member_row.id::text,member_row.legacy_id::text))
    then raise exception 'Member already has an account'; end if;
    account.member_id := (pg_catalog.jsonb_populate_record(null::public.profiles,
      pg_catalog.jsonb_build_object('member_id',case when pg_catalog.pg_typeof(account.member_id)::text='uuid'
        then member_row.id::text else member_row.legacy_id::text end))).member_id;
    name_label := member_row.name;
    enabled := true;
  elsif purpose='admin_staff_creation' then
    role_key := new.raw_app_meta_data->>'tam_role';
    if role_key is null or role_key not in ('administrator','organization_secretary','finance_secretary','regional_captain')
    then raise exception 'Invalid staff role'; end if;
    enabled := true;
  end if;

  insert into public.profiles (id,username,display_name,role,is_active,must_change_password,member_sync_uuid,member_id)
  values (new.id,case when enabled then username_key end,name_label,role_key,enabled,true,target,account.member_id);
  return new;
end $$;
revoke all on function public.tam_create_scoped_auth_profile() from public, anon, authenticated;
drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
for each row execute function public.tam_create_scoped_auth_profile();
commit;

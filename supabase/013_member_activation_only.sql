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

-- This trigger handles only users created by the named administrative function.
-- Existing sign-up, password reset, account administration and accounts are untouched.
create or replace function public.tam_link_issued_member_access()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  target uuid;
  member_row public.members%rowtype;
  account public.profiles%rowtype;
  correct_login text;
begin
  target := (new.raw_app_meta_data->>'tam_member_sync_uuid')::uuid;
  if not exists (
    select 1 from public.profiles p
    where p.id=(new.raw_app_meta_data->>'tam_issued_by')::uuid
      and p.is_active and p.role in ('administrator','admin')
  ) then raise exception 'Administrator required' using errcode='42501'; end if;
  select * into member_row from public.members m where m.sync_uuid=target
    and not coalesce(m.is_archived,false) and m.membership_status='active'
    for update;
  if not found then raise exception 'Member is not eligible'; end if;
  correct_login := lower(btrim(member_row.guide));
  if correct_login is null or correct_login !~ '^[a-z0-9][a-z0-9._-]{0,44}$'
    or lower(new.email) is distinct from correct_login||'@tam.local'
    or exists (select 1 from public.members other
        where other.id<>member_row.id and lower(btrim(other.guide))=correct_login
          and not coalesce(other.is_archived,false) and other.membership_status='active')
    or exists (select 1 from public.profiles p where p.id<>new.id and
       (p.member_sync_uuid=target or p.member_id::text in
          (member_row.id::text, member_row.legacy_id::text)
        or lower(p.username)=correct_login))
  then raise exception 'Member already linked, or invalid or ambiguous login'; end if;

  account.member_id := (pg_catalog.jsonb_populate_record(null::public.profiles,
    pg_catalog.jsonb_build_object('member_id',case when pg_catalog.pg_typeof(account.member_id)::text='uuid'
      then member_row.id::text else member_row.legacy_id::text end))).member_id;
  -- The older Auth trigger may already have created this same user's profile.
  -- The Auth insert and final member link must commit or roll back together.
  insert into public.profiles
    (id,username,display_name,role,is_active,must_change_password,member_sync_uuid,member_id)
  values (new.id,correct_login,member_row.name,'member',true,true,target,account.member_id)
  on conflict (id) do update set
    username=excluded.username, display_name=excluded.display_name, role='member',
    is_active=true, must_change_password=true,
    member_sync_uuid=excluded.member_sync_uuid,member_id=excluded.member_id;

  return new;
end $$;
revoke all on function public.tam_link_issued_member_access() from public, anon, authenticated;
drop trigger if exists zz_tam_link_issued_member_access on auth.users;
create trigger zz_tam_link_issued_member_access after insert on auth.users
for each row when (new.raw_app_meta_data->>'tam_purpose'='staff_issued_member')
execute function public.tam_link_issued_member_access();
commit;

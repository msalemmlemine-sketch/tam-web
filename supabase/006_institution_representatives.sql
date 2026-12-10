-- Additive migration: member role remains restricted by existing RLS.
-- Institutional access is exposed only through a narrowly scoped, read-only RPC.
begin;
alter table public.members add column if not exists joined_on date;
alter table public.subscription_payments add column if not exists voided_at timestamptz;
create table if not exists public.institution_representatives (
  account_id uuid primary key references public.profiles(id) on delete cascade,
  institution_id uuid not null references public.institutions(id) on delete cascade,
  district_id uuid not null references public.districts(id) on delete cascade,
  scope_kind text not null check (scope_kind in ('institution','district')),
  assigned_by uuid references public.profiles(id) on delete set null,
  assigned_at timestamptz not null default now()
);
alter table public.institution_representatives enable row level security;
revoke all on public.institution_representatives from public, anon, authenticated;

-- Assignment is tied to the member's CURRENT institution. No arbitrary ID from client.
create or replace function public.set_institution_representative(target_account uuid, enabled boolean, requested_scope text default 'institution')
returns void language plpgsql security definer set search_path = '' as $$
declare target_role text; target_active boolean; target_institution uuid; target_district uuid;
begin
  if not exists (select 1 from public.profiles p where p.id=auth.uid()
    and p.is_active and not p.must_change_password and p.role in ('administrator','admin')) then
    raise exception 'Administrator permission required' using errcode='42501';
  end if;
  select p.role,p.is_active,m.institution_id,i.district_id into target_role,target_active,target_institution,target_district
    from public.profiles p left join public.members m on m.sync_uuid=p.member_sync_uuid
      and not m.is_archived and m.membership_status='active'
    left join public.institutions i on i.id=m.institution_id
    where p.id=target_account for update of p;
  if not found or enabled is null or requested_scope is null or requested_scope not in ('institution','district') then raise exception 'Invalid account'; end if;
  if enabled then
    if target_role <> 'member' or not target_active or target_institution is null or target_district is null then
      raise exception 'An active linked member is required' using errcode='42501';
    end if;
    insert into public.institution_representatives(account_id,institution_id,district_id,scope_kind,assigned_by)
      values(target_account,target_institution,target_district,requested_scope,auth.uid())
      on conflict(account_id) do update set institution_id=excluded.institution_id,
        district_id=excluded.district_id,scope_kind=excluded.scope_kind,
        assigned_by=excluded.assigned_by,assigned_at=now();
  else
    delete from public.institution_representatives where account_id=target_account;
  end if;
  insert into public.audit_logs(actor_id,actor_role,action,entity,entity_id,details)
    values(auth.uid(),public.current_role(),'update','institution_representative',
      target_account::text,jsonb_build_object('enabled',enabled,'institution_id',target_institution,'district_id',target_district,'scope',requested_scope));
end;
$$;
revoke all on function public.set_institution_representative(uuid,boolean,text) from public,anon;
grant execute on function public.set_institution_representative(uuid,boolean,text) to authenticated;

-- A role/link change or deactivation revokes designation, so reactivation
-- or conversion back to member cannot silently restore institutional access.
create or replace function public.revoke_institution_rep_on_account_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.role is distinct from old.role or new.member_sync_uuid is distinct from old.member_sync_uuid
     or not new.is_active then
    delete from public.institution_representatives where account_id=new.id;
  end if;
  return new;
end;
$$;
revoke all on function public.revoke_institution_rep_on_account_change() from public,anon,authenticated;
drop trigger if exists tam_revoke_institution_rep on public.profiles;
create trigger tam_revoke_institution_rep after update of role,member_sync_uuid,is_active on public.profiles
for each row execute function public.revoke_institution_rep_on_account_change();

-- Revoke on institutional transfer or inactive membership, even if later restored.
create or replace function public.revoke_institution_rep_on_member_change()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.institution_id is distinct from old.institution_id
     or new.sync_uuid is distinct from old.sync_uuid
     or new.is_archived or new.membership_status <> 'active' then
    delete from public.institution_representatives r
      using public.profiles p where p.id=r.account_id and p.member_sync_uuid=old.sync_uuid;
  end if;
  return new;
end;
$$;
revoke all on function public.revoke_institution_rep_on_member_change() from public,anon,authenticated;
drop trigger if exists tam_revoke_institution_rep_member on public.members;
create trigger tam_revoke_institution_rep_member after update of institution_id,sync_uuid,is_archived,membership_status on public.members
for each row execute function public.revoke_institution_rep_on_member_change();

create or replace function public.list_institution_representatives()
returns table(account_id uuid,institution_name text,scope_kind text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.profiles p where p.id=auth.uid()
    and p.is_active and not p.must_change_password and p.role in ('administrator','admin')) then
    raise exception 'Administrator permission required' using errcode='42501';
  end if;
  return query select r.account_id,case when r.scope_kind='district' then d.name else i.name end,r.scope_kind from public.institution_representatives r
    join public.institutions i on i.id=r.institution_id and i.district_id=r.district_id
    join public.districts d on d.id=r.district_id
    join public.profiles p on p.id=r.account_id and p.is_active and p.role='member'
    join public.members m on m.sync_uuid=p.member_sync_uuid and m.institution_id=r.institution_id
      and not m.is_archived and m.membership_status='active';
end;
$$;
revoke all on function public.list_institution_representatives() from public,anon;
grant execute on function public.list_institution_representatives() to authenticated;

-- No client-supplied institution or member parameter; live verification every call.
-- Exclude contacts, financial guide, card number, bank references, notes and credentials.
create or replace function public.my_institution_snapshot()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare iid uuid; did uuid; scope_type text; iname text;
begin
  select r.institution_id,r.district_id,r.scope_kind,case when r.scope_kind='district' then d.name else i.name end into iid,did,scope_type,iname
    from public.institution_representatives r
    join public.profiles p on p.id=r.account_id and p.id=auth.uid()
      and p.is_active and not p.must_change_password and p.role='member'
    join public.members m on m.sync_uuid=p.member_sync_uuid and m.institution_id=r.institution_id
      and not m.is_archived and m.membership_status='active'
    join public.institutions i on i.id=r.institution_id and i.district_id=r.district_id
    join public.districts d on d.id=r.district_id;
  if iid is null then return null; end if;
  return jsonb_build_object('institution',iname,'scope',scope_type,'as_of',current_date,
    'monthly_rate',100,
    'members',coalesce((select jsonb_agg(jsonb_build_object(
      'id',m.id,'name',m.name,'institution_name',school.name,'joined_on',m.joined_on,'membership_status',m.membership_status,
      'status_date',m.status_date,'payments',coalesce((
        select jsonb_agg(jsonb_build_object('payment_year',p.payment_year,
          'payment_month',p.payment_month,'payment_date',p.payment_date,
          'subscription_amount',p.subscription_amount,'card_fee',p.card_fee,
          'total_amount',p.total_amount,'created_at',p.created_at,
          'direct_to_executive',p.direct_to_executive) order by p.payment_date nulls last,p.id)
        from public.subscription_payments p
        where p.member_id=m.id and p.voided_at is null and p.payment_year>=2026
      ),'[]'::jsonb)) order by m.name,m.id)
      from public.members m join public.institutions school on school.id=m.institution_id
      where not m.is_archived and ((scope_type='institution' and m.institution_id=iid)
        or (scope_type='district' and school.district_id=did))),'[]'::jsonb));
end;
$$;
revoke all on function public.my_institution_snapshot() from public,anon;
grant execute on function public.my_institution_snapshot() to authenticated;
commit;

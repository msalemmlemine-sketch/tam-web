-- Authoritative cloud rate inputs. Only a reviewed finance migration/service
-- may write them. An empty policy leaves the installed local reports unchanged.
begin;
create table if not exists public.tam_ledger_policy (
  singleton boolean primary key default true check (singleton),
  monthly_amount numeric not null check (monthly_amount >= 0)
);
create table if not exists public.tam_ledger_rates (
  due_year integer not null check (due_year >= 2026),
  due_month integer not null check (due_month between 1 and 12),
  amount numeric not null check (amount >= 0), primary key (due_year,due_month)
);
create table if not exists public.tam_ledger_overrides (
  member_sync_uuid uuid not null references public.members(sync_uuid) on delete restrict,
  due_year integer not null check (due_year >= 2026),
  due_month integer not null check (due_month between 1 and 12),
  amount numeric not null check (amount >= 0),
  primary key (member_sync_uuid,due_year,due_month)
);
alter table public.tam_ledger_policy enable row level security;
alter table public.tam_ledger_rates enable row level security;
alter table public.tam_ledger_overrides enable row level security;
revoke all on public.tam_ledger_policy,public.tam_ledger_rates,
  public.tam_ledger_overrides from public,anon,authenticated;

create or replace function public.tam_ledger_inputs(until_year integer)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare actor public.profiles%rowtype; amount numeric;
begin
  select * into actor from public.profiles where id=auth.uid() and is_active
    and not must_change_password;
  if not found or actor.role not in ('administrator','admin','organization_secretary',
      'finance_secretary','regional_captain','member') then return null; end if;
  if until_year is null or until_year not between 2026 and 3000 then return null; end if;
  select monthly_amount into amount from public.tam_ledger_policy where singleton;
  if amount is null then return null; end if;
  return jsonb_build_object('monthly_rate',amount,
    'rates',coalesce((select jsonb_agg(to_jsonb(r)) from public.tam_ledger_rates r
      where r.due_year<=until_year),'[]'::jsonb),
    'booked_dues',coalesce((select jsonb_agg(to_jsonb(d)) from public.tam_ledger_overrides d
      where d.due_year<=until_year and
        (actor.role<>'member' or d.member_sync_uuid=actor.member_sync_uuid)),'[]'::jsonb));
end;
$$;
revoke all on function public.tam_ledger_inputs(integer) from public,anon,authenticated;
grant execute on function public.tam_ledger_inputs(integer) to authenticated;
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
    'monthly_rate',coalesce((select monthly_amount from public.tam_ledger_policy where singleton),100),
    'rates',coalesce((select jsonb_agg(to_jsonb(t) order by t.due_year,t.due_month)
      from public.tam_ledger_rates t where t.due_year between 2026 and extract(year from current_date)),'[]'::jsonb),
    'members',coalesce((select jsonb_agg(jsonb_build_object(
      'id',m.id,'name',m.name,'institution_name',school.name,'joined_on',m.joined_on,'membership_status',m.membership_status,
      'status_date',m.status_date,
      'booked_dues',coalesce((select jsonb_agg(jsonb_build_object(
        'due_year',q.due_year,'due_month',q.due_month,'amount',q.amount) order by q.due_year,q.due_month)
        from public.tam_ledger_overrides q where q.member_sync_uuid=m.sync_uuid
          and q.due_year between 2026 and extract(year from current_date)),'[]'::jsonb),
      'payments',coalesce((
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

begin;
-- A final review snapshot of office remittances and executive expenses only.
-- Never blocks subscription payments or mutations to a member's obligations.
create table public.office_year_snapshots (
 fiscal_year integer primary key check (fiscal_year between 2026 and 2200),
 closed_by uuid not null references public.profiles(id),
 closed_at timestamptz not null default statement_timestamp(),
 review_note text not null check (char_length(review_note) between 1 and 400),
 sent numeric(24,2) not null,
 confirmed numeric(24,2) not null,
 executive_expenses numeric(24,2) not null,
 activity_count bigint not null,
 check (sent >= confirmed and confirmed >= 0 and executive_expenses >= 0 and activity_count >= 0)
);
alter table public.office_year_snapshots enable row level security;
revoke all on public.office_year_snapshots from anon,authenticated;
grant select on public.office_year_snapshots to authenticated;
create policy office_year_snapshots_read on public.office_year_snapshots for select to authenticated
using (public.tam_can_read_office_ledger());
create function public.close_office_year(p_year integer,p_note text)
returns integer language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and is_active and not must_change_password
 and role in ('administrator','admin','finance_secretary')) then
  raise exception 'Permission denied' using errcode='42501';
 end if;
 if p_year is null or p_year>=extract(year from timezone('UTC',now())) or p_year<2026 then
  raise exception 'Only a completed financial year can be reviewed' using errcode='22023';
 end if;
 insert into public.office_year_snapshots(fiscal_year,closed_by,review_note,sent,confirmed,executive_expenses,activity_count)
 select p_year,auth.uid(),btrim(p_note),
 coalesce(sum(amount) filter(where entry_type='transfer'),0),
 coalesce(sum(amount) filter(where entry_type='transfer' and confirmed_at is not null),0),
 coalesce(sum(amount) filter(where entry_type='executive_expense'),0),count(*)
 from public.office_ledger where fiscal_year=p_year;
 return p_year;
end; $$;
revoke all on function public.close_office_year(integer,text) from public,anon;
grant execute on function public.close_office_year(integer,text) to authenticated;
commit;

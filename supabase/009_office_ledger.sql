begin;
create table public.office_ledger (
 id uuid primary key default gen_random_uuid(),
 fiscal_year integer not null check (fiscal_year between 2026 and 2200),
 entry_type text not null check (entry_type in ('transfer','executive_expense')),
 amount numeric(14,2) not null check (amount > 0),
 reference text not null check (char_length(reference) between 1 and 120),
 proof_reference text not null check (char_length(proof_reference) between 1 and 400),
 recorded_by uuid not null references public.profiles(id),
 recorded_at timestamptz not null default now(),
 confirmed_by uuid references public.profiles(id),
 confirmed_at timestamptz,
 check (confirmed_by is null or confirmed_by<>recorded_by),
 check ((confirmed_by is null)=(confirmed_at is null))
);
create unique index office_ledger_reference_unique on public.office_ledger (entry_type,lower(reference));
alter table public.office_ledger enable row level security;
revoke all on public.office_ledger from anon,authenticated;
grant select on public.office_ledger to authenticated;
-- A narrow check avoids granting access to the profiles table for ledger reads.
create function public.tam_can_read_office_ledger() returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from public.profiles p where p.id=auth.uid()
   and p.is_active and not p.must_change_password
   and p.role in ('administrator','admin','organization_secretary','finance_secretary'))
$$;
revoke all on function public.tam_can_read_office_ledger() from public,anon;
grant execute on function public.tam_can_read_office_ledger() to authenticated;
create policy office_ledger_read on public.office_ledger for select to authenticated
using (public.tam_can_read_office_ledger());
create function public.record_office_entry(p_year integer,p_type text,p_amount numeric,p_reference text,p_proof text)
returns uuid language plpgsql security definer set search_path='' as $$
declare r text; result uuid;
begin
 select role into r from public.profiles where id=auth.uid() and is_active and not must_change_password;
 if r is null or (p_type='transfer' and r not in ('administrator','admin','organization_secretary'))
 or (p_type='executive_expense' and r not in ('administrator','admin','finance_secretary'))
 or p_type is null or p_type not in ('transfer','executive_expense') then
 raise exception 'Permission denied' using errcode='42501';
 end if;
 if p_year > extract(year from current_date) or p_amount <> round(p_amount,2) then
 raise exception 'Invalid year or amount' using errcode='22023';
 end if;
 insert into public.office_ledger(fiscal_year,entry_type,amount,reference,proof_reference,recorded_by)
 values(p_year,p_type,p_amount,btrim(p_reference),btrim(p_proof),auth.uid()) returning id into result;
 return result;
end; $$;
create function public.confirm_office_transfer(p_id uuid)
returns void language plpgsql security definer set search_path='' as $$
begin
 if not exists(select 1 from public.profiles where id=auth.uid() and is_active and not must_change_password and role in ('administrator','admin','finance_secretary')) then
 raise exception 'Permission denied' using errcode='42501'; end if;
 update public.office_ledger set confirmed_by=auth.uid(), confirmed_at=now()
 where id=p_id and entry_type='transfer' and recorded_by<>auth.uid() and confirmed_by is null;
 if not found then raise exception 'Transfer unavailable or self-confirmation denied' using errcode='42501'; end if;
end; $$;
revoke all on function public.record_office_entry(integer,text,numeric,text,text),public.confirm_office_transfer(uuid) from public,anon;
grant execute on function public.record_office_entry(integer,text,numeric,text,text),public.confirm_office_transfer(uuid) to authenticated;
commit;

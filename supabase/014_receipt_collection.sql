-- The approved destination is configured privately during rollout, not published.
begin;
create table if not exists public.tam_receipt_collection (
  singleton boolean primary key default true check (singleton),
  phone text not null check (phone ~ '^(\+222)?[234][0-9]{7}$')
);
alter table public.tam_receipt_collection enable row level security;
revoke all on public.tam_receipt_collection from public, anon, authenticated;
create or replace function public.payment_receipt_snapshot(
  payment_key_input uuid, issue_input boolean default false,
  debt_input bigint default null, name_input text default null
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  pay public.subscription_payments%rowtype;
  acct public.profiles%rowtype;
  snap public.payment_receipt_snapshots%rowtype;
  staff boolean;
  resolved_name text;
begin
  select * into acct from public.profiles where id = auth.uid()
    and is_active and not must_change_password;
  if not found then raise exception 'Receipt not available' using errcode='42501'; end if;
  staff := acct.role in ('administrator','organization_secretary','finance_secretary','regional_captain');
  select * into pay from public.subscription_payments
    where sync_uuid = payment_key_input and voided_at is null for update;
  if not found then raise exception 'Receipt not available' using errcode='42501'; end if;
  if not staff and not exists (
    select 1 from public.members m where m.id=pay.member_id
      and m.sync_uuid=acct.member_sync_uuid and not m.is_archived
  ) then raise exception 'Receipt not available' using errcode='42501'; end if;

  if issue_input and acct.role in ('administrator','organization_secretary','finance_secretary') then
    select m.name into resolved_name from public.members m where m.id=pay.member_id;
    insert into public.payment_receipt_snapshots(payment_key,remaining_debt,member_name)
    values (payment_key_input,debt_input,left(coalesce(nullif(btrim(resolved_name),''),nullif(btrim(pay.member_name),''),nullif(btrim(name_input),''),'غير محدد'),300))
    on conflict (payment_key) do nothing;
  end if;
  select * into snap from public.payment_receipt_snapshots where payment_key=payment_key_input;
  if not found then return null; end if;
  return to_jsonb(snap) || jsonb_build_object('collection_phone',
    (select phone from public.tam_receipt_collection where singleton));

end;
$$;
revoke all on function public.payment_receipt_snapshot(uuid,boolean,bigint,text) from public,anon;
grant execute on function public.payment_receipt_snapshot(uuid,boolean,bigint,text) to authenticated;

commit;

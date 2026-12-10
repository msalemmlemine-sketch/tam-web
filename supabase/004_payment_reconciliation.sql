-- Apply only to a reviewed staging database after 001–003.
begin;
alter table public.subscription_payments
  add column if not exists voided_at timestamptz,
  add column if not exists void_reason text;

-- Read by the payment's owner, not by equality of two unrelated UUIDs.
drop policy if exists payments_select on public.subscription_payments;
create policy payments_select on public.subscription_payments for select using (
  exists (select 1 from public.profiles p where p.id = auth.uid() and p.is_active
    and (p.role in ('administrator','organization_secretary','finance_secretary','regional_captain')
      or (p.role = 'member' and exists (
        select 1 from public.members m
          where m.id = subscription_payments.member_id and m.sync_uuid = p.member_sync_uuid)))
  )
);

-- No hard delete through the app. Normal financial edits retain the existing
-- role rules. Tombstones are immutable for ordinary clients.
drop policy if exists payments_delete on public.subscription_payments;
drop policy if exists payments_update on public.subscription_payments;
create policy payments_update on public.subscription_payments for update using (
  voided_at is null and exists (select 1 from public.profiles p where p.id=auth.uid()
    and p.is_active and p.role in ('administrator','organization_secretary','finance_secretary'))
) with check (
  voided_at is null and void_reason is null and
  exists (select 1 from public.profiles p where p.id=auth.uid() and p.is_active
    and p.role in ('administrator','organization_secretary','finance_secretary'))
);
drop policy if exists payments_insert on public.subscription_payments;
create policy payments_insert on public.subscription_payments for insert with check (
  voided_at is null and void_reason is null and
  exists (select 1 from public.profiles p where p.id=auth.uid() and p.is_active
    and p.role in ('administrator','organization_secretary','finance_secretary'))
);

create or replace function public.void_subscription_payment(payment_sync_uuid uuid, reason text)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.profiles p where p.id=auth.uid() and p.is_active
    and p.role in ('administrator','organization_secretary')) then
    raise exception 'Payment cancellation is not permitted' using errcode='42501';
  end if;
  if reason is null or length(btrim(reason)) not between 1 and 250 then
    raise exception 'Payment cancellation requires a reason' using errcode='22023';
  end if;
  update public.subscription_payments
    set voided_at=now(),void_reason=btrim(reason)
    where sync_uuid=payment_sync_uuid and voided_at is null;
  if not found and not exists (
      select 1 from public.subscription_payments p where p.sync_uuid=payment_sync_uuid and p.voided_at is not null) then
    raise exception 'Payment not found' using errcode='P0002';
  end if;
end;
$$;
revoke all on function public.void_subscription_payment(uuid,text) from public;
grant execute on function public.void_subscription_payment(uuid,text) to authenticated;

create or replace function public.log_subscription_payment_change() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.audit_logs(actor_id, actor_role, action, entity, entity_id, details)
  values (auth.uid(), public.current_role(),
    case when tg_op='UPDATE' and old.voided_at is null and new.voided_at is not null then 'void' else lower(tg_op) end,
    'subscription_payment', coalesce(new.id,old.id)::text,
    case when tg_op='UPDATE' then jsonb_build_object('before',to_jsonb(old),'after',to_jsonb(new))
      when tg_op='DELETE' then to_jsonb(old) else to_jsonb(new) end);
  return coalesce(new,old);
end;
$$;
commit;

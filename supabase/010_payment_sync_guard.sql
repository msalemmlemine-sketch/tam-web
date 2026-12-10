begin;
-- The row lock holds across the controller's revision check and existing
-- audited void operation. No new write right is granted.
create or replace function public.void_subscription_payment_if_current(
  payment_sync_uuid uuid, reason text, expected_updated_at timestamptz)
returns boolean
language plpgsql security definer set search_path = ''
as $$
declare revision timestamptz;
begin
  if not exists (
    select 1 from public.profiles p where p.id=auth.uid() and p.is_active
      and not p.must_change_password
      and p.role in ('administrator','organization_secretary')
  ) then
    raise exception 'Payment cancellation is not permitted' using errcode='42501';
  end if;
  select p.updated_at into revision from public.subscription_payments p
    where p.sync_uuid=payment_sync_uuid and p.voided_at is null for update;
  if not found or revision is distinct from expected_updated_at then return false; end if;
  perform public.void_subscription_payment(payment_sync_uuid,reason);
  return true;
end;
$$;
revoke all on function public.void_subscription_payment_if_current(uuid,text,timestamptz)
  from public, anon;
grant execute on function public.void_subscription_payment_if_current(uuid,text,timestamptz)
  to authenticated;
commit;

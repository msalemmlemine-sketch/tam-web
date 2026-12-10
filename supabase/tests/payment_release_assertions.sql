-- Apply after 001–011 in the fresh disposable full-schema database.
begin;
insert into auth.users(id,email,raw_user_meta_data,raw_app_meta_data) values
 ('90000000-0000-0000-0000-000000000001','finance@example.invalid','{}','{}'),
 ('90000000-0000-0000-0000-000000000002','member@example.invalid','{}','{}');
update public.profiles set role='administrator', is_active=true, must_change_password=false
 where id='90000000-0000-0000-0000-000000000001';
update public.profiles set role='member', is_active=true, must_change_password=false
 where id='90000000-0000-0000-0000-000000000002';
insert into public.subscription_payments(sync_uuid,payment_year,subscription_amount,total_amount)
 values ('90000000-0000-0000-0000-000000000010',2026,100,100);
set local role authenticated;
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000002',true);
do $$ begin
 begin
  perform public.payment_receipt_snapshot('90000000-0000-0000-0000-000000000010',true,80,'Test');
  raise exception 'Unauthorized receipt issuance accepted';
 exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','90000000-0000-0000-0000-000000000001',true);
do $$ begin
 if (public.payment_receipt_snapshot('90000000-0000-0000-0000-000000000010',true,80,'Test')->>'remaining_debt')::int is distinct from 80
 then raise exception 'Receipt did not freeze'; end if;
 if (public.payment_receipt_snapshot('90000000-0000-0000-0000-000000000010',true,20,'Test')->>'remaining_debt')::int is distinct from 80
 then raise exception 'Receipt changed on retry'; end if;
 if public.void_subscription_payment_if_current('90000000-0000-0000-0000-000000000010','stale attempt','2000-01-01')
 then raise exception 'Stale cancellation accepted'; end if;
end $$;
reset role;
do $$ begin
 begin
  update public.subscription_payments set total_amount=20
   where sync_uuid='90000000-0000-0000-0000-000000000010';
  raise exception 'Issued payment edited';
 exception when check_violation then null; end;
end $$;
rollback;

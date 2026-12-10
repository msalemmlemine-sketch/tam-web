begin;
insert into public.profiles (id,role,is_active) values
 ('00000000-0000-0000-0000-000000000061','organization_secretary',true),
 ('00000000-0000-0000-0000-000000000062','finance_secretary',true);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000061',true);
select public.record_office_entry(2026,'transfer',50.25,'wire-1','bank-1');
do $$ begin
 begin
  perform public.record_office_entry(2026,'transfer',50.25,'WIRE-1','bank-2');
  raise exception 'duplicate accepted';
 exception when unique_violation then null; end;
 begin
  perform public.confirm_office_transfer((select id from public.office_ledger limit 1));
  raise exception 'sender confirmed';
 exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000062',true);
select public.confirm_office_transfer((select id from public.office_ledger where reference='wire-1'));
select public.record_office_entry(2026,'executive_expense',12,'invoice-1','file-1');
do $$ begin
 if not exists(select 1 from public.office_ledger where reference='wire-1' and confirmed_by=auth.uid()) then
  raise exception 'missing confirmation';
 end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',true);
do $$ begin
 if exists(select 1 from public.office_ledger) then raise exception 'member disclosed'; end if;
end $$;
rollback;

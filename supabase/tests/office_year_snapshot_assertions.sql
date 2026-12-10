begin;
insert into public.profiles (id,role,is_active) values
 ('00000000-0000-0000-0000-000000000061','organization_secretary',true),
 ('00000000-0000-0000-0000-000000000062','finance_secretary',true);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000061',true);
select public.record_office_entry(2026,'transfer',50,'close-wire-1','proof-1');
do $$ begin
 begin
  perform public.close_office_year(2026,'reviewed');
  raise exception 'unauthorized approval';
 exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000062',true);
do $$
declare this_year int=extract(year from timezone('UTC',now()));
begin
 begin
  perform public.close_office_year(this_year,'reviewed');
  raise exception 'current year approved';
 exception when invalid_parameter_value then null; end;
 if this_year>2026 then
  perform public.close_office_year(2026,'reviewed');
  perform public.confirm_office_transfer((select id from public.office_ledger where reference='close-wire-1'));
  if not exists(select 1 from public.office_year_snapshots where fiscal_year=2026 and sent=50 and confirmed=0) then
   raise exception 'closed snapshot altered by subsequent confirmation';
  end if;
  begin
   perform public.close_office_year(2026,'replace');
   raise exception 'snapshot replaced';
  exception when unique_violation then null; end;
 end if;
end $$;
rollback;

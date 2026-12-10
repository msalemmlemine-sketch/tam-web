-- After representative fixture, 006 migration, and 007 migration.
insert into public.tam_ledger_policy(monthly_amount) values (120);
insert into public.tam_ledger_rates values (2026, 1, 175);
insert into public.tam_ledger_overrides values
 ('00000000-0000-0000-0000-000000000022',2026,1,240),
 ('00000000-0000-0000-0000-000000000023',2026,1,430);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000031',false);
set role authenticated;
select public.set_institution_representative('00000000-0000-0000-0000-000000000032',true,'institution');
do $$ begin
 if jsonb_array_length(public.tam_ledger_inputs(2026)->'booked_dues') is distinct from 2
   then raise exception 'staff ledger policy incomplete'; end if;
end $$;
reset role;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',false);
set role authenticated;
do $$ declare snapshot jsonb := public.my_institution_snapshot(); begin
 if (snapshot->>'monthly_rate')::int is distinct from 120
 or (snapshot->'rates'->0->>'amount')::int is distinct from 175
 or not (snapshot->'members' @> '[{"name":"Member A","booked_dues":[{"amount":240}]}]'::jsonb)
 or snapshot->'members' @> '[{"name":"Member B"}]'::jsonb
 or jsonb_array_length(public.tam_ledger_inputs(2026)->'booked_dues') is distinct from 0
 then raise exception 'representative ledger scope/policy mismatch'; end if;
end $$;
reset role;

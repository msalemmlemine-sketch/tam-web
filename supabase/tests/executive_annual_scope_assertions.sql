-- Only on the disposable fixture with reviewed synthetic policy.
begin;
insert into public.tam_executive_annual_dues(member_sync_uuid,due_year) values
 ('00000000-0000-0000-0000-000000000022',2026),
 ('00000000-0000-0000-0000-000000000023',2026);
set local role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',true);
do $$ declare snap jsonb := public.my_institution_snapshot(); begin
 if not coalesce(snap->'members' @> '[{"name":"Member A","annual_dues":[{"amount":2400}]}]'::jsonb,false)
 or snap->'members' @> '[{"name":"Member B"}]'::jsonb
 or jsonb_array_length(public.tam_ledger_inputs(2026)->'annual_dues') is distinct from 0
 then raise exception 'Annual assessment scope violation'; end if;
end $$;
rollback;

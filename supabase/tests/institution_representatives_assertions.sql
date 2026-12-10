-- Disposable CI PostgreSQL instance only.
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',false);
do $$ begin
  if public.my_institution_snapshot() is not null then raise exception 'Unassigned member leaked data'; end if;
  begin
    perform public.set_institution_representative('00000000-0000-0000-0000-000000000032',true);
    raise exception 'Self-grant succeeded';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000031',false);
select public.set_institution_representative('00000000-0000-0000-0000-000000000032',true);
do $$ begin
  if (select count(*) from public.list_institution_representatives())<>1 then raise exception 'Missing assignment'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',false);
do $$ declare snapshot jsonb; begin
  snapshot:=public.my_institution_snapshot();
  if snapshot is null or snapshot->>'institution'<>'A' or jsonb_array_length(snapshot->'members')<>2 then raise exception 'Wrong institution scope'; end if;
  if snapshot::text like '%Member B%' then raise exception 'Cross-institution member leak'; end if;
  if (select sum(jsonb_array_length(m->'payments')) from jsonb_array_elements(snapshot->'members') m)<>1 then raise exception 'Payment leak or missing payment'; end if;
  begin
    perform * from public.institution_representatives;
    raise exception 'Direct table read succeeded';
  exception when insufficient_privilege then null; end;
  begin
    perform * from public.list_institution_representatives();
    raise exception 'Member listed all assignments';
  exception when insufficient_privilege then null; end;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000031',false);
select public.set_institution_representative('00000000-0000-0000-0000-000000000032',true,'district');
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',false);
do $$ declare snapshot jsonb; begin
 snapshot:=public.my_institution_snapshot();
 if snapshot is null or snapshot->>'scope'<>'district' or snapshot->>'institution'<>'D1' or jsonb_array_length(snapshot->'members')<>3 or snapshot::text like '%Member B%' or snapshot::text not like '%Member C%' then raise exception 'Wrong district scope'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000033',false);
do $$ begin
  if public.my_institution_snapshot() is not null then raise exception 'Unassigned B leaked data'; end if;
end $$;
reset role;
update public.members set institution_id='00000000-0000-0000-0000-000000000002' where id='00000000-0000-0000-0000-000000000011';
update public.members set institution_id='00000000-0000-0000-0000-000000000001' where id='00000000-0000-0000-0000-000000000011';
set role authenticated;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',false);
do $$ begin
  if public.my_institution_snapshot() is not null then raise exception 'Old appointment restored after transfer'; end if;
end $$;
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000031',false);
select public.set_institution_representative('00000000-0000-0000-0000-000000000032',true);
select public.set_institution_representative('00000000-0000-0000-0000-000000000032',false);
select set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000032',false);
do $$ begin
  if public.my_institution_snapshot() is not null then raise exception 'Revoked representative still has access'; end if;
end $$;
reset role;

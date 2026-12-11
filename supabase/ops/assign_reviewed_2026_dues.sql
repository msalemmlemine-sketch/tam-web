-- STAGING FIRST. Verify each member with the administrator against the roster.
-- The two UUIDs are members.sync_uuid, not login user IDs.
-- This deliberately stops if placeholders remain or any other assignee exists.
begin;
do $$
declare
  issa uuid := null;     -- Replace null with the verified UUID for عيسى باب.
  cheikh uuid := null;   -- Replace null with the verified UUID for الشيخ سيد اعل.
begin
  if issa is null or cheikh is null or issa=cheikh then
    raise exception 'Set two distinct, reviewed member UUIDs';
  end if;
  if (select count(*) from public.members where not is_archived and sync_uuid in (issa,cheikh)) <> 2 then
    raise exception 'Reviewed active-roster members not found';
  end if;
  lock table public.tam_executive_annual_dues in share row exclusive mode;
  if exists (select 1 from public.tam_executive_annual_dues
    where due_year=2026 and member_sync_uuid not in (issa,cheikh)) then
    raise exception 'Other 2026 assignments exist; review before changing any';
  end if;
  insert into public.tam_executive_annual_dues(member_sync_uuid,due_year,amount)
  values (issa,2026,2400),(cheikh,2026,2400)
  on conflict (member_sync_uuid,due_year) do nothing;
end;
$$;
commit;

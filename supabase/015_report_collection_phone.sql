-- Only roles already entitled to export financial reports receive this setting.
begin;
create or replace function public.tam_report_collection_phone()
returns text language sql stable security definer set search_path = '' as $$
 select c.phone from public.tam_receipt_collection c
 where c.singleton
 and exists (
   select 1 from public.profiles p where p.id=auth.uid() and p.is_active
   and not p.must_change_password
   and p.role in ('administrator','admin','organization_secretary','finance_secretary','regional_captain')
 );
$$;
revoke all on function public.tam_report_collection_phone() from public, anon, authenticated;
grant execute on function public.tam_report_collection_phone() to authenticated;
commit;

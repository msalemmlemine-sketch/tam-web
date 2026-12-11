-- Global, server-enforced read-only access; old clients still see a member.
BEGIN;
ALTER TABLE public.profiles ADD COLUMN is_union_auditor boolean NOT NULL DEFAULT false;
ALTER TABLE public.profiles ADD CONSTRAINT union_auditor_is_member
  CHECK (NOT is_union_auditor OR role = 'member');

CREATE FUNCTION public.set_tam_union_auditor(target_id uuid, enabled boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE updated boolean;
BEGIN
  IF enabled IS NULL OR target_id IS NULL OR target_id = auth.uid()
    OR NOT EXISTS (SELECT 1 FROM public.profiles p
       WHERE p.id=auth.uid() AND p.role='administrator'
       AND p.is_active AND NOT p.must_change_password)
  THEN RAISE EXCEPTION 'Administrator approval required' USING ERRCODE='42501';
  END IF;
  UPDATE public.profiles SET is_union_auditor=enabled
   WHERE id=target_id AND role='member' AND (is_active OR NOT enabled)
   RETURNING is_union_auditor INTO updated;
  IF NOT FOUND THEN RAISE EXCEPTION 'Eligible member account not found' USING ERRCODE='22023';
  END IF;
  RETURN updated;
END;
$$;
REVOKE ALL ON FUNCTION public.set_tam_union_auditor(uuid,boolean) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.set_tam_union_auditor(uuid,boolean) TO authenticated;

CREATE POLICY union_auditor_read ON public.members FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=(SELECT auth.uid())
  AND p.is_union_auditor AND p.is_active AND NOT p.must_change_password));
CREATE POLICY union_auditor_read ON public.subscription_payments FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=(SELECT auth.uid())
  AND p.is_union_auditor AND p.is_active AND NOT p.must_change_password));

-- Restrictive policies compose with existing grants, including self-audit writes.
-- They do not broaden any other role. Account/password verification remains separate.
DO $policies$
DECLARE t text;
  auditor text := 'EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=(SELECT auth.uid()) AND p.is_union_auditor)';
  locked_auditor text := 'EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=(SELECT auth.uid()) AND p.is_union_auditor AND (NOT p.is_active OR p.must_change_password))';
BEGIN
  FOREACH t IN ARRAY ARRAY['districts','institutions','members','subscription_payments',
    'regional_expenses','fund_opening_overrides','audit_logs','payment_receipt_snapshots',
    'institution_representatives','tam_executive_annual_dues','tam_ledger_overrides',
    'tam_ledger_policy','tam_ledger_rates','tam_receipt_collection']
  LOOP
    IF to_regclass('public.' || t) IS NULL THEN CONTINUE; END IF;
    EXECUTE format('CREATE POLICY auditor_no_insert ON public.%I AS RESTRICTIVE FOR INSERT TO authenticated WITH CHECK (NOT %s)',t,auditor);
    EXECUTE format('CREATE POLICY auditor_no_update ON public.%I AS RESTRICTIVE FOR UPDATE TO authenticated USING (NOT %s) WITH CHECK (NOT %s)',t,auditor,auditor);
    EXECUTE format('CREATE POLICY auditor_no_delete ON public.%I AS RESTRICTIVE FOR DELETE TO authenticated USING (NOT %s)',t,auditor);
    EXECUTE format('CREATE POLICY auditor_requires_active_access ON public.%I AS RESTRICTIVE FOR SELECT TO authenticated USING (NOT %s)',t,locked_auditor);
  END LOOP;
END;
$policies$;

CREATE OR REPLACE FUNCTION public.tam_ledger_inputs(until_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare actor public.profiles%rowtype; amount numeric;
begin
  select * into actor from public.profiles where id=auth.uid() and is_active
    and not must_change_password;
  if not found or actor.role not in ('administrator','admin','organization_secretary',
      'finance_secretary','regional_captain','member') then return null; end if;
  if until_year is null or until_year not between 2026 and 3000 then return null; end if;
  select monthly_amount into amount from public.tam_ledger_policy where singleton;
  amount := coalesce(amount, 100);
  return jsonb_build_object('monthly_rate',amount,
    'rates',coalesce((select jsonb_agg(to_jsonb(r)) from public.tam_ledger_rates r
      where r.due_year<=until_year),'[]'::jsonb),
    'annual_dues',coalesce((select jsonb_agg(to_jsonb(e)) from public.tam_executive_annual_dues e
      where e.due_year<=until_year and
        (actor.role<>'member' or actor.is_union_auditor or e.member_sync_uuid=actor.member_sync_uuid)),'[]'::jsonb),
    'booked_dues',coalesce((select jsonb_agg(to_jsonb(d)) from public.tam_ledger_overrides d
      where d.due_year<=until_year and
        (actor.role<>'member' or actor.is_union_auditor or d.member_sync_uuid=actor.member_sync_uuid)),'[]'::jsonb));
end;
$function$;

CREATE OR REPLACE FUNCTION public.tam_report_collection_phone()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 select c.phone from public.tam_receipt_collection c
 where c.singleton
 and exists (
   select 1 from public.profiles p where p.id=auth.uid() and p.is_active
   and not p.must_change_password
   and (p.role in ('administrator','admin','organization_secretary','finance_secretary','regional_captain')
        or p.is_union_auditor)
 );
$function$;

COMMIT;

-- Current contact follow-up metadata, not a payment or financial settlement.
BEGIN;
CREATE SCHEMA tam_followup_private;
REVOKE ALL ON SCHEMA tam_followup_private FROM PUBLIC, anon, authenticated;
CREATE TABLE tam_followup_private.status (
  institution_id uuid PRIMARY KEY REFERENCES public.institutions(id) ON DELETE CASCADE,
  status_code text NOT NULL CHECK (status_code IN ('not_contacted','contacted','awaiting_response','commitment','followup_due','closed')),
  updated_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  updated_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL
);
ALTER TABLE tam_followup_private.status ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON tam_followup_private.status FROM PUBLIC, anon, authenticated;

-- Actor is resolved only from trusted profiles/auth.uid(), never client params.
-- Administrative report roles retain existing regional read scope.
-- Representatives get precisely their existing active institution/district scope.
CREATE FUNCTION tam_followup_private.visible()
RETURNS TABLE(institution_id uuid, can_edit boolean)
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT i.id,
   p.role IN ('administrator','admin','organization_secretary','finance_secretary')
   AND NOT p.is_union_auditor
 FROM public.profiles p
 CROSS JOIN public.institutions i
 WHERE p.id=auth.uid() AND p.is_active AND NOT p.must_change_password
 AND pg_catalog.to_jsonb(i)->>'archived_at' IS NULL
 AND (
   p.role IN ('administrator','admin','organization_secretary','finance_secretary','regional_captain')
   OR p.is_union_auditor
   OR (p.role='district_manager' AND p.district_id=i.district_id)
   OR (p.role='member' AND EXISTS (
     SELECT 1 FROM public.institution_representatives r
     JOIN public.members m ON m.sync_uuid=p.member_sync_uuid
       AND m.institution_id=r.institution_id AND m.district_id=r.district_id
       AND NOT m.is_archived AND m.membership_status='active'
     JOIN public.institutions own_school ON own_school.id=r.institution_id
       AND own_school.district_id=r.district_id
       AND pg_catalog.to_jsonb(own_school)->>'archived_at' IS NULL
     WHERE r.account_id=p.id AND ((r.scope_kind='institution' AND r.institution_id=i.id)
       OR (r.scope_kind='district' AND r.district_id=i.district_id))
   ))
 )
$$;
REVOKE ALL ON FUNCTION tam_followup_private.visible() FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.tam_list_institution_followups()
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'institution_id', i.id, 'institution_name', i.name, 'district_name', d.name,
  'representative_names', coalesce(reps.names,'[]'::jsonb),
  'status_code', s.status_code, 'updated_at', s.updated_at, 'can_edit', v.can_edit
 ) ORDER BY d.name,i.name,i.id),'[]'::jsonb)
 FROM tam_followup_private.visible() v
 JOIN public.institutions i ON i.id=v.institution_id
 JOIN public.districts d ON d.id=i.district_id
 LEFT JOIN tam_followup_private.status s ON s.institution_id=i.id
 LEFT JOIN LATERAL (
   SELECT jsonb_agg(linked.name ORDER BY linked.name,linked.id) AS names
   FROM (
     SELECT DISTINCT m.id,m.name
     FROM public.institution_representatives r
     JOIN public.profiles p ON p.id=r.account_id AND p.role='member'
       AND p.is_active AND NOT p.must_change_password AND NOT p.is_union_auditor
     JOIN public.members m ON m.sync_uuid=p.member_sync_uuid
       AND m.institution_id=r.institution_id AND m.district_id=r.district_id
       AND NOT m.is_archived AND m.membership_status='active'
     WHERE r.scope_kind='institution' AND r.institution_id=i.id AND r.district_id=i.district_id
   ) linked
 ) reps ON true
$$;

CREATE FUNCTION public.tam_set_institution_followup(p_institution uuid,p_status text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actor_role text; changed boolean := false;
BEGIN
 IF p_status IS NULL OR p_status NOT IN ('not_contacted','contacted','awaiting_response','commitment','followup_due','closed') THEN
   RAISE check_violation USING MESSAGE='TAM_INVALID_FOLLOWUP_STATUS';
 END IF;
 SELECT p.role INTO actor_role FROM public.profiles p
 WHERE p.id=auth.uid() AND p.is_active AND NOT p.must_change_password
 AND NOT p.is_union_auditor AND p.role IN ('administrator','admin','organization_secretary','finance_secretary')
 FOR SHARE;
 IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM tam_followup_private.visible() v
     WHERE v.institution_id=p_institution AND v.can_edit) THEN
   RAISE insufficient_privilege USING MESSAGE='TAM_FOLLOWUP_NOT_ALLOWED';
 END IF;
 INSERT INTO tam_followup_private.status AS current_contact (institution_id,status_code,updated_at,updated_by)
 VALUES(p_institution,p_status,clock_timestamp(),auth.uid())
 ON CONFLICT (institution_id) DO UPDATE SET status_code=excluded.status_code,
  updated_at=excluded.updated_at,updated_by=excluded.updated_by
 WHERE current_contact.status_code IS DISTINCT FROM excluded.status_code
 RETURNING true INTO changed;
 IF coalesce(changed,false) THEN
   INSERT INTO public.audit_logs(actor_id,actor_role,action,entity,entity_id,details)
   VALUES(auth.uid(),actor_role,'update','institution_followup',p_institution::text,
      jsonb_build_object('status_code',p_status));
 END IF;
 RETURN coalesce(changed,false);
END;
$$;
REVOKE ALL ON FUNCTION public.tam_list_institution_followups() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.tam_set_institution_followup(uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.tam_list_institution_followups() TO authenticated;
GRANT EXECUTE ON FUNCTION public.tam_set_institution_followup(uuid,text) TO authenticated;
COMMIT;

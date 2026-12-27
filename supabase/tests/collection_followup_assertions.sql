BEGIN;
INSERT INTO auth.users(id,email,raw_user_meta_data,raw_app_meta_data) VALUES
 ('94100000-0000-0000-0000-000000000001','follow-admin@example.invalid','{}','{}'),
 ('94100000-0000-0000-0000-000000000002','follow-school@example.invalid','{}','{}'),
 ('94100000-0000-0000-0000-000000000003','follow-district@example.invalid','{}','{}'),
 ('94100000-0000-0000-0000-000000000004','follow-ordinary@example.invalid','{}','{}'),
 ('94100000-0000-0000-0000-000000000005','follow-auditor@example.invalid','{}','{}'),
 ('94100000-0000-0000-0000-000000000006','follow-finance@example.invalid','{}','{}');
INSERT INTO public.districts(id,name) VALUES
 ('94100000-0000-0000-0000-000000000021','Followup district 1'),
 ('94100000-0000-0000-0000-000000000022','Followup district 2');
INSERT INTO public.institutions(id,district_id,name) VALUES
 ('94100000-0000-0000-0000-000000000011','94100000-0000-0000-0000-000000000021','إ.  مدرسة تجريبية'),
 ('94100000-0000-0000-0000-000000000012','94100000-0000-0000-0000-000000000022','إ.  مدرسة تجريبية'),
 ('94100000-0000-0000-0000-000000000013','94100000-0000-0000-0000-000000000021','مؤسسة بلا ممثل');
INSERT INTO public.members(id,sync_uuid,district_id,institution_id,name) VALUES
 ('94100000-0000-0000-0000-000000000031','94100000-0000-0000-0000-000000000041','94100000-0000-0000-0000-000000000021','94100000-0000-0000-0000-000000000011','ممثل  المؤسسة'),
 ('94100000-0000-0000-0000-000000000032','94100000-0000-0000-0000-000000000042','94100000-0000-0000-0000-000000000021','94100000-0000-0000-0000-000000000011','مسؤول المقاطعة');
UPDATE public.profiles SET role='administrator',is_active=true,must_change_password=false WHERE id='94100000-0000-0000-0000-000000000001';
UPDATE public.profiles SET role='member',is_active=true,must_change_password=false,member_sync_uuid='94100000-0000-0000-0000-000000000041' WHERE id='94100000-0000-0000-0000-000000000002';
UPDATE public.profiles SET role='member',is_active=true,must_change_password=false,member_sync_uuid='94100000-0000-0000-0000-000000000042' WHERE id='94100000-0000-0000-0000-000000000003';
UPDATE public.profiles SET role='member',is_active=true,must_change_password=false WHERE id='94100000-0000-0000-0000-000000000004';
UPDATE public.profiles SET role='member',is_active=true,must_change_password=false,is_union_auditor=true WHERE id='94100000-0000-0000-0000-000000000005';
UPDATE public.profiles SET role='finance_secretary',is_active=true,must_change_password=false WHERE id='94100000-0000-0000-0000-000000000006';
INSERT INTO public.institution_representatives(account_id,institution_id,district_id,scope_kind) VALUES
 ('94100000-0000-0000-0000-000000000002','94100000-0000-0000-0000-000000000011','94100000-0000-0000-0000-000000000021','institution'),
 ('94100000-0000-0000-0000-000000000003','94100000-0000-0000-0000-000000000011','94100000-0000-0000-0000-000000000021','district');
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','94100000-0000-0000-0000-000000000001',true);
DO $$ DECLARE row_a jsonb; row_empty jsonb; BEGIN
 SELECT x INTO row_a FROM jsonb_array_elements(public.tam_list_institution_followups()) x WHERE x->>'institution_id'='94100000-0000-0000-0000-000000000011';
 SELECT x INTO row_empty FROM jsonb_array_elements(public.tam_list_institution_followups()) x WHERE x->>'institution_id'='94100000-0000-0000-0000-000000000013';
 IF row_a->'representative_names' IS DISTINCT FROM '["ممثل  المؤسسة"]'::jsonb OR row_a->>'institution_name' IS DISTINCT FROM 'إ.  مدرسة تجريبية' OR row_a->>'status_code' IS NOT NULL OR row_a->>'can_edit' IS DISTINCT FROM 'true' OR row_empty->'representative_names' IS DISTINCT FROM '[]'::jsonb THEN
   RAISE EXCEPTION 'Exact name / unassigned / undocumented mismatch';
 END IF;
 IF NOT public.tam_set_institution_followup('94100000-0000-0000-0000-000000000011','contacted') OR public.tam_set_institution_followup('94100000-0000-0000-0000-000000000011','contacted') THEN
   RAISE EXCEPTION 'Status change or no-op mismatch';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.tam_list_institution_followups()) x WHERE x->>'institution_id'='94100000-0000-0000-0000-000000000011' AND x->>'status_code'='contacted' AND x->>'updated_at' IS NOT NULL) THEN RAISE EXCEPTION 'Status/timestamp not restored'; END IF;
 BEGIN PERFORM public.tam_set_institution_followup('94100000-0000-0000-0000-000000000011','bogus'); RAISE EXCEPTION 'Invalid accepted'; EXCEPTION WHEN check_violation THEN NULL; END;
 BEGIN PERFORM 1 FROM tam_followup_private.status; RAISE EXCEPTION 'Direct access accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('request.jwt.claim.sub','94100000-0000-0000-0000-000000000002',true);
DO $$ BEGIN
 IF jsonb_array_length(public.tam_list_institution_followups())<>1 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.tam_list_institution_followups()) x WHERE x->>'institution_id'='94100000-0000-0000-0000-000000000011' AND x->>'can_edit'='false') THEN RAISE EXCEPTION 'Institution scope mismatch'; END IF;
 BEGIN PERFORM public.tam_set_institution_followup('94100000-0000-0000-0000-000000000011','closed'); RAISE EXCEPTION 'Representative write accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('request.jwt.claim.sub','94100000-0000-0000-0000-000000000003',true);
DO $$ BEGIN
 IF jsonb_array_length(public.tam_list_institution_followups())<>2 OR EXISTS(SELECT 1 FROM jsonb_array_elements(public.tam_list_institution_followups()) x WHERE x->>'institution_id'='94100000-0000-0000-0000-000000000012') THEN RAISE EXCEPTION 'District scope leaked'; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub','94100000-0000-0000-0000-000000000004',true);
DO $$ BEGIN IF jsonb_array_length(public.tam_list_institution_followups())<>0 THEN RAISE EXCEPTION 'Ordinary member leaked'; END IF; END $$;
SELECT set_config('request.jwt.claim.sub','94100000-0000-0000-0000-000000000005',true);
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(public.tam_list_institution_followups()) x WHERE x->>'can_edit'='true') THEN RAISE EXCEPTION 'Auditor can edit'; END IF;
 BEGIN PERFORM public.tam_set_institution_followup('94100000-0000-0000-0000-000000000011','closed'); RAISE EXCEPTION 'Auditor write accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
SELECT set_config('request.jwt.claim.sub','94100000-0000-0000-0000-000000000006',true);
DO $$ BEGIN
 IF NOT public.tam_set_institution_followup('94100000-0000-0000-0000-000000000011','followup_due') THEN RAISE EXCEPTION 'Finance write rejected'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.audit_logs WHERE entity='institution_followup' AND entity_id='94100000-0000-0000-0000-000000000011')<>2 THEN RAISE EXCEPTION 'Audit/no-op count mismatch'; END IF;
END $$;
UPDATE public.profiles SET is_active=false WHERE id='94100000-0000-0000-0000-000000000002';
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','94100000-0000-0000-0000-000000000001',true);
DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.tam_list_institution_followups()) x WHERE x->>'institution_id'='94100000-0000-0000-0000-000000000011' AND x->'representative_names'='[]'::jsonb) THEN RAISE EXCEPTION 'Inactive representative retained'; END IF; END $$;
RESET ROLE;
ROLLBACK;

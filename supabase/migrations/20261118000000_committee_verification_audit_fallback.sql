BEGIN;

-- Preserve the recorded verifier details for assigned packets when older
-- verification rows have no verified_by/verified_at values. The immutable
-- mark_verified workflow event is the fallback source for those fields.
CREATE OR REPLACE FUNCTION public.committee_review_staff_checks(p_assignment_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE
 c public.application_review_cycles%ROWTYPE;
 checks jsonb;
 verifier_id uuid;
 verifier_at timestamptz;
 verifier_name text;
 verifier_role text;
 event_name text;
 verified_packet_hash text;
 verified boolean:=false;
BEGIN
 IF NOT public.committee_assignment_eligible(p_assignment_id) THEN
  RAISE EXCEPTION 'Access is no longer available for this assigned case.' USING ERRCODE='42501';
 END IF;

 SELECT cycle.* INTO STRICT c
 FROM public.review_assignments assignment
 JOIN public.application_review_cycles cycle ON cycle.id=assignment.review_cycle_id
 WHERE assignment.id=p_assignment_id;

 SELECT verification.checks,verification.verified_by,verification.verified_at,verification.verified_snapshot->>'packetHash',
  coalesce(nullif(btrim(verifier.raw_user_meta_data->>'full_name'),''),nullif(verifier.email,''),'Administrator'),
  CASE verifier.raw_app_meta_data->>'role'
   WHEN 'super_admin' THEN 'Super Admin'
   WHEN 'admin' THEN 'Admin'
   WHEN 'coop_admin' THEN 'Admin'
   ELSE NULL
  END
 INTO checks,verifier_id,verifier_at,verified_packet_hash,verifier_name,verifier_role
 FROM public.application_verifications verification
 LEFT JOIN auth.users verifier ON verifier.id=verification.verified_by
 WHERE verification.application_id=c.application_id;

 IF verified_packet_hash IS NOT NULL AND verified_packet_hash=c.packet_snapshot->>'packetHash'
  AND verifier_id IS NOT NULL AND verifier_at IS NOT NULL THEN
  verified:=true;
 END IF;

 IF NOT verified THEN
  SELECT event.actor_id,event.actor_name,event.created_at
   INTO verifier_id,event_name,verifier_at
  FROM public.application_workflow_events event
  WHERE event.application_id=c.application_id
   AND event.action='mark_verified'
   AND event.details->>'packetHash'=c.packet_snapshot->>'packetHash'
  ORDER BY event.created_at DESC,event.id DESC
  LIMIT 1;

  IF FOUND THEN
   SELECT coalesce(nullif(btrim(verifier.raw_user_meta_data->>'full_name'),''),nullif(verifier.email,''),'Administrator'),
    CASE verifier.raw_app_meta_data->>'role'
     WHEN 'super_admin' THEN 'Super Admin'
     WHEN 'admin' THEN 'Admin'
     WHEN 'coop_admin' THEN 'Admin'
     ELSE NULL
    END
   INTO verifier_name,verifier_role
   FROM auth.users verifier WHERE verifier.id=verifier_id;
   verifier_name:=coalesce(nullif(btrim(event_name),''),verifier_name,'Administrator');
   checks:='{"identity":true,"eligibility":true,"terms":true}'::jsonb;
   verified:=true;
  END IF;
 END IF;

 RETURN jsonb_build_object(
  'verified',verified,
  'checks',coalesce(checks,'{"identity":false,"eligibility":false,"terms":false}'::jsonb),
  'verifiedByName',coalesce(verifier_name,'Administrator'),
  'verifiedByRole',verifier_role,
  'verifiedAt',verifier_at
 );
END;
$$;

REVOKE ALL ON FUNCTION public.committee_review_staff_checks(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.committee_review_staff_checks(uuid) TO authenticated,service_role;
NOTIFY pgrst,'reload schema';

COMMIT;

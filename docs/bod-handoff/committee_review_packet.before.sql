CREATE OR REPLACE FUNCTION public.committee_review_packet(p_assignment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c public.application_review_cycles%ROWTYPE; a public.review_assignments%ROWTYPE; state jsonb; assignment jsonb; own_decision jsonb; thread jsonb; app_revision integer;
BEGIN
 IF NOT public.committee_assignment_eligible(p_assignment_id) THEN RAISE EXCEPTION 'Access is no longer available for this assigned case.' USING ERRCODE='42501'; END IF;
 SELECT * INTO STRICT a FROM public.review_assignments WHERE id=p_assignment_id;
 SELECT * INTO STRICT c FROM public.application_review_cycles WHERE id=a.review_cycle_id;
 state:=public.private_application_verification_state(c.application_id);
 SELECT revision INTO app_revision FROM public.application_verifications WHERE application_id=c.application_id;
 SELECT x INTO assignment FROM jsonb_array_elements(public.committee_workspace()->'assignments')x WHERE x->>'id'=p_assignment_id::text;
 SELECT jsonb_build_object('id',id,'decision',decision,'reason',reason,'createdAt',created_at,'reviewer',reviewer_name,'confirmation',confirmation_text,'method',confirmation_method,'signatoryRole',signatory_role,'committeeMemberNumber',member_number) INTO own_decision FROM public.individual_review_decisions WHERE assignment_id=a.id AND reviewer_auth_id=auth.uid();
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'action',action,'actor',actor_name,'reason',reason,'createdAt',created_at,'assignmentId',assignment_id) ORDER BY created_at),'[]') INTO thread
 FROM public.committee_review_events WHERE assignment_id=a.id AND action IN ('clarify','reply','recuse');
 RETURN jsonb_build_object('assignment',assignment,'summary',c.packet_snapshot->'summary','findings',coalesce(c.packet_snapshot->>'staffFindings',''),
  'consentSummary',coalesce(c.packet_snapshot->>'consentSummary',''),'documents',(SELECT coalesce(jsonb_agg(x-'storagePath'-'contentType'),'[]') FROM jsonb_array_elements(coalesce(c.packet_snapshot->'documents','[]'))x),
  'appRevision',app_revision,'stateHash',state->>'stateHash','stale',c.status='open' AND NOT public.committee_packet_is_current(c.id),'requiredApprovals',c.required_approvals,'reviewerTarget',c.reviewer_target,
  'canRespond',c.status='open' AND a.state='assigned' AND public.committee_packet_is_current(c.id) AND NOT EXISTS(SELECT 1 FROM public.application_final_decisions WHERE application_id=c.application_id),
  'myDecision',own_decision,'thread',thread,'cycleStatus',c.status,'outcome',c.outcome);
END;
$function$

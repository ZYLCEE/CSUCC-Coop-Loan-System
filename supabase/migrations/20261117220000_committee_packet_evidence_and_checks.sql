BEGIN;

-- Permit evidence details only to staff or a currently eligible reviewer for
-- the exact frozen packet assigned to that reviewer.
CREATE OR REPLACE FUNCTION public.application_evidence_details(p_application_id text,p_packet_hash text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE state jsonb; app public.loan_applications%ROWTYPE; records jsonb; committee_packet_allowed boolean:=false;
BEGIN
 IF NOT public.document_staff_access() THEN
  SELECT EXISTS(
   SELECT 1 FROM public.loan_applications a
   JOIN public.application_review_cycles c ON c.application_id=a.id
   JOIN public.review_assignments ra ON ra.review_cycle_id=c.id
   WHERE a.application_id=p_application_id AND c.packet_snapshot->>'packetHash'=p_packet_hash
    AND public.committee_assignment_eligible(ra.id)
  ) INTO committee_packet_allowed;
  IF NOT committee_packet_allowed THEN RAISE EXCEPTION 'Evidence is not available for this assigned packet.' USING ERRCODE='42501'; END IF;
 ELSE
  state:=public.get_application_verification(p_application_id);
  IF p_packet_hash IS DISTINCT FROM state->>'packetHash' THEN RAISE EXCEPTION 'The application changed. Refresh before viewing its evidence.' USING ERRCODE='40001'; END IF;
 END IF;
 SELECT * INTO STRICT app FROM public.loan_applications WHERE application_id=p_application_id;
 SELECT coalesce(jsonb_agg(record ORDER BY occurred DESC),'[]') INTO records FROM (
  SELECT e.occurred_at AS occurred,jsonb_build_object('id',e.id,'kind',e.kind,
   'subject_reference',e.subject_reference,
   'subject_name',CASE WHEN e.kind='witness' THEN e.subject_reference ELSE coalesce(nullif(concat_ws(' ',person.first_name,person.last_name),''),e.subject_reference) END,
   'method',e.method,'occurred_at',e.occurred_at,'evidence_reference',e.evidence_reference,
   'status',CASE WHEN e.kind='witness' THEN 'named' WHEN e.kind='borrower' AND agreement.terms_accepted IS TRUE AND agreement.information_certified IS TRUE THEN 'approved' ELSE 'recorded' END,
   'source',CASE WHEN e.kind='witness' THEN 'borrower_witness_names' ELSE 'consent_evidence' END,
   'terms_accepted',agreement.terms_accepted,'information_certified',agreement.information_certified,
   'terms_version',agreement.terms_version,'terms_text',agreement.terms_text) AS record
  FROM public.application_consent_evidence e
  LEFT JOIN public.loan_submission_agreements agreement ON agreement.application_id=e.application_id AND agreement.packet_hash=e.packet_hash AND e.kind='borrower'
  LEFT JOIN LATERAL (SELECT m.first_name,m.last_name FROM public.members m WHERE
   (e.subject_user_id IS NOT NULL AND m.user_id=e.subject_user_id) OR m.member_id=e.subject_reference OR m.id::text=e.subject_reference OR m.user_id::text=e.subject_reference ORDER BY m.id LIMIT 1)person ON true
  WHERE e.application_id=app.id AND e.packet_hash=p_packet_hash AND e.invalidated_at IS NULL
   AND e.occurred_at<=now() AND (e.expires_at IS NULL OR e.expires_at>now())
  UNION ALL
  SELECT r.accepted_at,jsonb_build_object('id',r.id::text,'kind','co_maker','subject_reference',coalesce(m.member_id,r.co_maker_name),
   'subject_name',r.co_maker_name,'method','member_approval','occurred_at',r.accepted_at,'evidence_reference',r.id,
   'status','approved','source','co_maker_request','relationship',r.relationship,'borrower_name',r.borrower_name,
   'amount',r.amount,'tenure_months',r.tenure_months,'loan_type',r.loan_type)
  FROM public.co_maker_requests r LEFT JOIN public.members m ON m.id=r.co_maker_member_id
  WHERE r.id=app.co_maker_request_id AND r.application_id=app.application_id AND r.co_maker_member_id=app.co_maker_member_id
   AND r.borrower_member_id=app.member_id AND r.status='accepted' AND r.accepted_at IS NOT NULL AND r.accepted_at<=now()
  UNION ALL
  SELECT receipt.accepted_at,jsonb_build_object('id',receipt.id::text||':witness:'||w.position,'kind','witness',
   'subject_reference',w.name,'subject_name',w.name,'method','borrower_declaration','occurred_at',receipt.accepted_at,
   'evidence_reference','Loan application witness names','status','named','source','borrower_witness_names')
  FROM public.loan_submission_agreements receipt
  CROSS JOIN LATERAL jsonb_array_elements_text(receipt.witness_names) WITH ORDINALITY w(name,position)
  WHERE receipt.application_id=app.id AND receipt.packet_hash=p_packet_hash
 ) proof;
 RETURN jsonb_build_object('records',records);
END;
$$;

CREATE OR REPLACE FUNCTION public.committee_review_staff_checks(p_assignment_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE c public.application_review_cycles%ROWTYPE; checks jsonb; verification_found boolean:=false;
 verifier_id uuid; verifier_at timestamptz; verifier_name text; verifier_role text; event_name text;
BEGIN
 IF NOT public.committee_assignment_eligible(p_assignment_id) THEN RAISE EXCEPTION 'Access is no longer available for this assigned case.' USING ERRCODE='42501'; END IF;
 SELECT cycle.* INTO STRICT c FROM public.review_assignments assignment
 JOIN public.application_review_cycles cycle ON cycle.id=assignment.review_cycle_id WHERE assignment.id=p_assignment_id;
 IF NOT public.committee_packet_is_current(c.id) THEN
  RETURN jsonb_build_object('verified',false,'checks',NULL);
 END IF;
 SELECT verification.checks,verification.verified_by,verification.verified_at,
  coalesce(nullif(btrim(verifier.raw_user_meta_data->>'full_name'),''),nullif(verifier.email,''),'Administrator'),
  CASE verifier.raw_app_meta_data->>'role' WHEN 'super_admin' THEN 'Super Admin' WHEN 'admin' THEN 'Admin' WHEN 'coop_admin' THEN 'Admin' ELSE NULL END,
  true
 INTO checks,verifier_id,verifier_at,verifier_name,verifier_role,verification_found
 FROM public.application_verifications verification LEFT JOIN auth.users verifier ON verifier.id=verification.verified_by
 WHERE verification.application_id=c.application_id;
 -- Some earlier verification rows may lack the denormalized verified_by/at
 -- fields even though the immutable workflow event records the verification.
 IF verifier_id IS NULL OR verifier_at IS NULL THEN
  SELECT event.actor_id,event.actor_name,event.created_at INTO verifier_id,event_name,verifier_at
  FROM public.application_workflow_events event
  WHERE event.application_id=c.application_id AND event.action='mark_verified'
   AND event.details->>'packetHash'=c.packet_snapshot->>'packetHash'
  ORDER BY event.created_at DESC,event.id DESC LIMIT 1;
  IF FOUND THEN
   SELECT coalesce(nullif(btrim(verifier.raw_user_meta_data->>'full_name'),''),nullif(verifier.email,''),'Administrator'),
    CASE verifier.raw_app_meta_data->>'role' WHEN 'super_admin' THEN 'Super Admin' WHEN 'admin' THEN 'Admin' WHEN 'coop_admin' THEN 'Admin' ELSE NULL END
   INTO verifier_name,verifier_role FROM auth.users verifier WHERE verifier.id=verifier_id;
   verifier_name:=coalesce(nullif(btrim(event_name),''),verifier_name,'Administrator');
  END IF;
 END IF;
 RETURN jsonb_build_object('verified',verification_found AND verifier_id IS NOT NULL AND verifier_at IS NOT NULL,
  'checks',coalesce(checks,'{"identity":false,"eligibility":false,"terms":false}'::jsonb),
  'verifiedByName',coalesce(verifier_name,'Administrator'),'verifiedByRole',verifier_role,'verifiedAt',verifier_at);
END;
$$;

CREATE OR REPLACE FUNCTION public.committee_review_evidence(p_assignment_id uuid,p_kind text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE c public.application_review_cycles%ROWTYPE; app_id text; records jsonb;
BEGIN
 IF NOT public.committee_assignment_eligible(p_assignment_id) THEN RAISE EXCEPTION 'Evidence is not available for this assigned case.' USING ERRCODE='42501'; END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('borrower','co_maker','witness') THEN RAISE EXCEPTION 'Choose a valid evidence type.'; END IF;
 SELECT cycle.* INTO STRICT c FROM public.review_assignments assignment
 JOIN public.application_review_cycles cycle ON cycle.id=assignment.review_cycle_id WHERE assignment.id=p_assignment_id;
 SELECT application.application_id INTO STRICT app_id FROM public.loan_applications application WHERE application.id=c.application_id;
 SELECT coalesce(jsonb_agg(item ORDER BY item->>'occurred_at' DESC),'[]') INTO records
 FROM jsonb_array_elements(public.application_evidence_details(app_id,c.packet_snapshot->>'packetHash')->'records') item
 WHERE item->>'kind'=p_kind;
 RETURN jsonb_build_object('records',records);
END;
$$;

REVOKE ALL ON FUNCTION public.application_evidence_details(text,text),public.committee_review_staff_checks(uuid),public.committee_review_evidence(uuid,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.application_evidence_details(text,text),public.committee_review_staff_checks(uuid),public.committee_review_evidence(uuid,text) TO authenticated,service_role;
NOTIFY pgrst,'reload schema';
COMMIT;

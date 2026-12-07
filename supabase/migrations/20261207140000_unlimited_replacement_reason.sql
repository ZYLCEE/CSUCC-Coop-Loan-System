BEGIN;

-- CRECOM and BOD reviewers may write a replacement reason of any practical
-- length. A 20,000-character ceiling (about four pages) remains only as a
-- safety limit against runaway input; the interface shows no limit.

DO $$
DECLARE item record;
BEGIN
  -- Replace the 1,000-character reason check on replacement requests.
  FOR item IN SELECT conname FROM pg_constraint
    WHERE conrelid='public.document_replacement_requests'::regclass AND contype='c'
      AND pg_get_constraintdef(oid) ILIKE '%reason%'
  LOOP
    EXECUTE format('ALTER TABLE public.document_replacement_requests DROP CONSTRAINT %I',item.conname);
  END LOOP;
  -- The stored document review reason adds the deadline sentence to the
  -- reviewer's text, so its 2,000-character cap is raised to match. Staff
  -- review functions still validate their own input lengths.
  FOR item IN SELECT conname FROM pg_constraint
    WHERE conrelid='public.loan_document_reviews'::regclass AND contype='c'
      AND pg_get_constraintdef(oid) ILIKE '%length(reason)%<=%'
  LOOP
    EXECUTE format('ALTER TABLE public.loan_document_reviews DROP CONSTRAINT %I',item.conname);
  END LOOP;
END;
$$;
ALTER TABLE public.document_replacement_requests ADD CONSTRAINT document_replacement_requests_reason_check
  CHECK(length(btrim(reason)) BETWEEN 1 AND 20000);
ALTER TABLE public.loan_document_reviews ADD CONSTRAINT loan_document_reviews_reason_length_check
  CHECK(length(reason) <= 21000);

CREATE OR REPLACE FUNCTION public.committee_request_document_replacement(
  p_assignment_id uuid,p_document_id uuid,p_version_id uuid,p_reason text,p_request_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actor uuid:=auth.uid(); clean text:=btrim(coalesce(p_reason,''));
  assignment public.review_assignments%ROWTYPE; cycle public.application_review_cycles%ROWTYPE;
  app public.loan_applications%ROWTYPE; doc public.loan_documents%ROWTYPE;
  existing public.document_replacement_requests%ROWTYPE; created public.document_replacement_requests%ROWTYPE;
  latest uuid; review_id uuid; deadline timestamptz; label text; reviewer text; person record;
BEGIN
  IF actor IS NULL THEN RAISE EXCEPTION 'Sign in to request a replacement.' USING ERRCODE='42501'; END IF;
  IF p_request_id IS NULL OR p_document_id IS NULL OR length(clean) NOT BETWEEN 1 AND 20000 THEN
    RAISE EXCEPTION 'Describe what is wrong with the document.' USING ERRCODE='22023';
  END IF;
  SELECT * INTO existing FROM public.document_replacement_requests WHERE request_id=p_request_id;
  IF FOUND THEN
    IF existing.requested_by<>actor OR existing.document_id<>p_document_id OR existing.reason<>clean THEN
      RAISE EXCEPTION 'This request reference was already used. Refresh and try again.' USING ERRCODE='23505';
    END IF;
    RETURN jsonb_build_object('id',existing.id,'documentKind',existing.document_kind,
      'documentLabel',public.document_kind_label(existing.document_kind),'deadlineAt',existing.deadline_at);
  END IF;
  IF NOT public.committee_assignment_eligible(p_assignment_id) THEN
    RAISE EXCEPTION 'Access is no longer available for this assigned case.' USING ERRCODE='42501';
  END IF;
  SELECT * INTO STRICT assignment FROM public.review_assignments WHERE id=p_assignment_id FOR UPDATE;
  SELECT * INTO STRICT cycle FROM public.application_review_cycles WHERE id=assignment.review_cycle_id;
  SELECT * INTO STRICT app FROM public.loan_applications WHERE id=cycle.application_id FOR UPDATE;
  IF assignment.reviewer_auth_id IS DISTINCT FROM actor THEN
    RAISE EXCEPTION 'Access is no longer available for this assigned case.' USING ERRCODE='42501';
  END IF;
  IF cycle.status<>'open' OR assignment.state NOT IN ('assigned','awaiting_clarification')
    OR NOT public.committee_packet_is_current(cycle.id) OR app.status NOT IN ('pending','under review')
    OR EXISTS(SELECT 1 FROM public.application_final_decisions WHERE application_id=app.id) THEN
    RAISE EXCEPTION 'A replacement can be requested only on the current review, before you record your decision.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(cycle.packet_snapshot->'documents','[]'::jsonb)) item
    WHERE item->>'documentId'=p_document_id::text AND (item->>'versionId') IS NOT DISTINCT FROM p_version_id::text) THEN
    RAISE EXCEPTION 'This document version is not part of your assigned packet.' USING ERRCODE='42501';
  END IF;
  -- Serialize with member replacements and staff document reviews.
  PERFORM d.id FROM public.loan_documents d WHERE d.loan_application_id=app.id ORDER BY d.id FOR UPDATE;
  SELECT * INTO STRICT doc FROM public.loan_documents WHERE id=p_document_id AND loan_application_id=app.id;
  SELECT v.id INTO latest FROM public.loan_document_versions v WHERE v.document_id=doc.id ORDER BY v.version DESC LIMIT 1;
  IF latest IS DISTINCT FROM p_version_id THEN
    RAISE EXCEPTION 'A newer file was uploaded for this document. Refresh the application.' USING ERRCODE='40001';
  END IF;
  IF EXISTS(SELECT 1 FROM public.document_replacement_requests WHERE document_id=doc.id AND status='open') THEN
    RAISE EXCEPTION 'A replacement was already requested for this document.' USING ERRCODE='23505';
  END IF;

  deadline:=clock_timestamp()+interval '3 days';
  label:=public.document_kind_label(doc.kind);
  reviewer:=left(coalesce(nullif(auth.jwt()->'user_metadata'->>'full_name',''),nullif(auth.jwt()->>'email',''),cycle.stage||' reviewer'),160);

  -- Marks the file for replacement and notifies and emails the member through
  -- the existing document-review notice. Members see the committee, not the
  -- individual reviewer.
  INSERT INTO public.loan_document_reviews(document_id,version_id,status,reason,reviewer_id,reviewer_name)
  VALUES(doc.id,latest,'needs_replacement',
    clean||' Please upload a replacement by '||public.philippine_time_label(deadline)
      ||' (Philippine time). If it is not replaced by then, this application will be cancelled.',
    actor,cycle.stage||' reviewer')
  RETURNING id INTO review_id;

  -- Let the other reviewers know the review is paused.
  FOR person IN
    SELECT DISTINCT ra.reviewer_auth_id FROM public.review_assignments ra
    WHERE ra.review_cycle_id=cycle.id AND ra.reviewer_auth_id<>actor
      AND ra.state IN ('assigned','awaiting_clarification','decision_recorded')
  LOOP
    INSERT INTO public.notifications(user_id,title,message,type,read,data)
    VALUES(person.reviewer_auth_id,'Review paused: document replacement requested',
      format('%s · A %s reviewer asked the member to replace the %s. This review is closed; the application will be sent back for a fresh review after the replacement is checked, or cancelled if it is not replaced by %s (Philippine time).',
        app.application_id,cycle.stage,label,public.philippine_time_label(deadline)),
      'info',false,jsonb_build_object('category','approvals','entityType','application','entityKey',app.application_id,'event','committee_replacement_requested'));
  END LOOP;

  -- The current packet is no longer valid: close the committee review and
  -- return verification to the automated checks.
  UPDATE public.application_review_cycles SET status='superseded',closed_at=clock_timestamp()
    WHERE application_id=app.id AND status<>'superseded';
  UPDATE public.review_assignments ra SET state='cancelled',revision=ra.revision+1
    WHERE ra.review_cycle_id IN (SELECT id FROM public.application_review_cycles WHERE application_id=app.id)
      AND ra.state IN ('assigned','awaiting_clarification','recused');
  UPDATE public.application_verifications SET stage='needs_verification',
    checks='{"identity":false,"eligibility":false,"terms":false}',verified_state_hash=NULL,verified_snapshot=NULL,
    verified_by=NULL,verified_at=NULL,revision=revision+1,updated_by=actor,updated_at=clock_timestamp()
    WHERE application_id=app.id;

  INSERT INTO public.document_replacement_requests(request_id,application_id,document_id,version_id,document_kind,
    review_id,assignment_id,stage,requested_by,requested_by_name,reason,deadline_at)
  VALUES(p_request_id,app.id,doc.id,latest,doc.kind,review_id,assignment.id,cycle.stage,actor,reviewer,clean,deadline)
  RETURNING * INTO created;

  INSERT INTO public.admin_activity_logs(actor_id,action_name,target_id,result,details)
  VALUES(actor,'committee-document-replacement-requested',app.application_id,'success',jsonb_build_object(
    'requestId',created.id,'documentKind',doc.kind,'reason',clean,'stage',cycle.stage,'deadlineAt',deadline));

  RETURN jsonb_build_object('id',created.id,'documentKind',doc.kind,'documentLabel',label,'deadlineAt',deadline);
END;
$$;
REVOKE ALL ON FUNCTION public.committee_request_document_replacement(uuid,uuid,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.committee_request_document_replacement(uuid,uuid,uuid,text,uuid) TO authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

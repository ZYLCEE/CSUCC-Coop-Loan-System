BEGIN;

-- Committee replacement requests must also work for original uploads.
-- An original file has no loan_document_versions row, so its packet entry
-- and review have a NULL version id. Make every version comparison in the
-- replacement flow NULL-safe, and carry the member's consent across when an
-- original upload is replaced on request.

ALTER TABLE public.document_replacement_requests ALTER COLUMN version_id DROP NOT NULL;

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
  IF p_request_id IS NULL OR p_document_id IS NULL OR length(clean) NOT BETWEEN 1 AND 1000 THEN
    RAISE EXCEPTION 'Describe what is wrong with the document in up to 1,000 characters.' USING ERRCODE='22023';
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

CREATE OR REPLACE FUNCTION public.resolve_document_replacement_request()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  UPDATE public.document_replacement_requests SET status='replaced',resolved_at=clock_timestamp(),replacement_version_id=NEW.id
  WHERE document_id=NEW.document_id AND status='open' AND version_id IS DISTINCT FROM NEW.id;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_document_replacement_request() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.automation_process_replacement_requests(p_limit integer DEFAULT 50)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE r record; label text; outcome jsonb:='[]'; now_at timestamptz:=clock_timestamp(); actor uuid:=public.automation_actor_id();
  notice jsonb;
BEGIN
  FOR r IN
    SELECT q.*,a.application_id AS reference,a.status AS application_status,m.user_id AS owner
    FROM public.document_replacement_requests q
    JOIN public.loan_applications a ON a.id=q.application_id
    LEFT JOIN public.members m ON m.id=a.member_id AND m.status='active'
    WHERE q.status='open'
    ORDER BY q.deadline_at,q.id
    LIMIT greatest(1,least(coalesce(p_limit,50),200))
    FOR UPDATE OF q SKIP LOCKED
  LOOP
    label:=public.document_kind_label(r.document_kind);
    notice:=jsonb_build_object('category','loans','entityType','application','entityKey',r.reference,'applicationId',r.application_id);
    IF EXISTS(SELECT 1 FROM public.loan_document_versions v
      WHERE v.document_id=r.document_id AND v.id IS DISTINCT FROM r.version_id
        AND (r.version_id IS NULL OR v.version>(SELECT old.version FROM public.loan_document_versions old WHERE old.id=r.version_id))) THEN
      UPDATE public.document_replacement_requests SET status='replaced',resolved_at=now_at,
        replacement_version_id=(SELECT v.id FROM public.loan_document_versions v WHERE v.document_id=r.document_id ORDER BY v.version DESC LIMIT 1)
      WHERE id=r.id;
      outcome:=outcome||jsonb_build_object('applicationId',r.reference,'result','replaced');
    ELSIF r.application_status NOT IN ('pending','under review') THEN
      UPDATE public.document_replacement_requests SET status='closed',resolved_at=now_at WHERE id=r.id;
      outcome:=outcome||jsonb_build_object('applicationId',r.reference,'result','closed');
    ELSIF now_at>=r.deadline_at THEN
      UPDATE public.loan_applications SET status='cancelled' WHERE id=r.application_id;
      UPDATE public.application_review_cycles SET status='superseded',closed_at=now_at
        WHERE application_id=r.application_id AND status<>'superseded';
      UPDATE public.review_assignments ra SET state='cancelled',revision=ra.revision+1
        WHERE ra.review_cycle_id IN (SELECT id FROM public.application_review_cycles WHERE application_id=r.application_id)
          AND ra.state IN ('assigned','awaiting_clarification','recused');
      UPDATE public.document_replacement_requests SET status='cancelled',resolved_at=now_at
        WHERE application_id=r.application_id AND status='open';
      IF r.owner IS NOT NULL THEN
        INSERT INTO public.notifications(user_id,title,message,type,read,data)
        VALUES(r.owner,'Loan application cancelled',
          format('%s: Your application was cancelled because the %s was not replaced within 3 days. The replacement was requested because: %s You may submit a new application at any time.',
            r.reference,label,r.reason),
          'warning',false,notice||jsonb_build_object('event','application_cancelled'));
      END IF;
      IF actor IS NOT NULL THEN
        INSERT INTO public.admin_activity_logs(actor_id,action_name,target_id,result,details)
        VALUES(actor,'application-cancelled-replacement-overdue',r.reference,'success',jsonb_build_object(
          'requestId',r.id,'documentKind',r.document_kind,'reason',r.reason,'deadlineAt',r.deadline_at));
      END IF;
      outcome:=outcome||jsonb_build_object('applicationId',r.reference,'result','cancelled');
    ELSIF r.reminders_sent<2 AND now_at>=r.requested_at+interval '2 days' THEN
      IF r.owner IS NOT NULL THEN
        INSERT INTO public.notifications(user_id,title,message,type,read,data)
        VALUES(r.owner,'Last reminder: document replacement needed',
          format('%s: Please replace your %s by %s (Philippine time). If it is not replaced by then, this application will be cancelled. Reason: %s',
            r.reference,label,public.philippine_time_label(r.deadline_at),r.reason),
          'warning',false,notice||jsonb_build_object('event','document_replacement_reminder'));
      END IF;
      UPDATE public.document_replacement_requests SET reminders_sent=2,last_reminder_at=now_at WHERE id=r.id;
      outcome:=outcome||jsonb_build_object('applicationId',r.reference,'result','last_reminder');
    ELSIF r.reminders_sent<1 AND now_at>=r.requested_at+interval '1 day' THEN
      IF r.owner IS NOT NULL THEN
        INSERT INTO public.notifications(user_id,title,message,type,read,data)
        VALUES(r.owner,'Reminder: document replacement needed',
          format('%s: Please replace your %s. You have until %s (Philippine time) before this application is cancelled. Reason: %s',
            r.reference,label,public.philippine_time_label(r.deadline_at),r.reason),
          'warning',false,notice||jsonb_build_object('event','document_replacement_reminder'));
      END IF;
      UPDATE public.document_replacement_requests SET reminders_sent=1,last_reminder_at=now_at WHERE id=r.id;
      outcome:=outcome||jsonb_build_object('applicationId',r.reference,'result','reminder');
    END IF;
  END LOOP;
  RETURN outcome;
END;
$$;
REVOKE ALL ON FUNCTION public.automation_process_replacement_requests(integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.automation_process_replacement_requests(integer) TO service_role;

CREATE OR REPLACE FUNCTION public.carry_consent_after_requested_replacement()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $function$
DECLARE
  document_row public.loan_documents%ROWTYPE;
  app public.loan_applications%ROWTYPE;
  receipt public.loan_submission_agreements%ROWTYPE;
  member_user uuid;
  previous_version uuid;
  new_packet_hash text;
BEGIN
  SELECT * INTO document_row
  FROM public.loan_documents
  WHERE id = NEW.document_id;
  IF document_row.id IS NULL THEN RETURN NEW; END IF;

  SELECT id INTO previous_version
  FROM public.loan_document_versions
  WHERE document_id = NEW.document_id AND id <> NEW.id
  ORDER BY version DESC
  LIMIT 1;
  -- previous_version is NULL when the original upload (no version row) is replaced.
  IF NOT EXISTS (
    SELECT 1 FROM public.loan_document_reviews review
    WHERE review.document_id = NEW.document_id
      AND review.version_id IS NOT DISTINCT FROM previous_version
      AND review.status = 'needs_replacement'
      AND review.id = (
        SELECT latest.id FROM public.loan_document_reviews latest
        WHERE latest.document_id = NEW.document_id
          AND latest.version_id IS NOT DISTINCT FROM previous_version
        ORDER BY latest.created_at DESC, latest.id DESC
        LIMIT 1
      )
  ) THEN RETURN NEW; END IF;

  SELECT * INTO app
  FROM public.loan_applications
  WHERE id = document_row.loan_application_id;
  SELECT user_id INTO member_user
  FROM public.members
  WHERE id = app.member_id;
  IF app.id IS NULL OR member_user IS NULL
    OR NEW.uploaded_by IS DISTINCT FROM member_user
    OR document_row.user_id IS DISTINCT FROM member_user
    OR app.status NOT IN ('pending', 'under review', 'returned', 'returned_for_requirements')
    THEN RETURN NEW;
  END IF;

  SELECT * INTO receipt
  FROM public.loan_submission_agreements
  WHERE application_id = app.id
    AND borrower_user_id = member_user
    AND terms_accepted IS TRUE
    AND information_certified IS TRUE;
  IF receipt.id IS NULL THEN RETURN NEW; END IF;

  new_packet_hash := public.private_application_verification_state(app.id)->>'packetHash';
  IF new_packet_hash IS NULL OR new_packet_hash = receipt.packet_hash THEN RETURN NEW; END IF;

  UPDATE public.loan_submission_agreements
  SET packet_hash = new_packet_hash
  WHERE id = receipt.id AND packet_hash = receipt.packet_hash;

  UPDATE public.application_consent_evidence evidence
  SET packet_hash = new_packet_hash
  WHERE evidence.application_id = app.id
    AND evidence.packet_hash = receipt.packet_hash
    AND evidence.invalidated_at IS NULL
    AND ((evidence.kind = 'borrower' AND evidence.id = receipt.id)
      OR (evidence.kind = 'witness'
        AND evidence.evidence_reference = 'Witness name submitted with OTP-confirmed borrower agreement: ' || receipt.id::text));

  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.carry_consent_after_requested_replacement() FROM PUBLIC, anon, authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;

-- Committee document replacement requests.
--
-- A CRECOM or BOD reviewer who finds an unclear or unacceptable document can
-- ask the member to replace it, before recording their own decision. The
-- request is handled without staff:
--   * the file is marked "needs replacement" (the member is notified and
--     emailed through the existing document-review notice), the open
--     committee review is closed, and verification returns to the automated
--     checks;
--   * when the member uploads a replacement, the automated worker checks it
--     and forwards the application to a fresh CRECOM review (earlier
--     approvals were for the old file and no longer count);
--   * the member is reminded after 1 and 2 days; after 3 days without a
--     replacement the application is cancelled and the member is notified.
-- Consent and witness records carry over to the replacement through the
-- existing carry_consent_after_requested_replacement trigger.
BEGIN;

-- A cancelled application ended because the member did not complete a
-- requested correction in time. It is not a committee rejection.
ALTER TABLE public.loan_applications DROP CONSTRAINT IF EXISTS loan_applications_status_check;
ALTER TABLE public.loan_applications ADD CONSTRAINT loan_applications_status_check
  CHECK(status IN ('pending','under review','returned','approved','rejected','released','completed','overdue','cancelled'));

CREATE TABLE IF NOT EXISTS public.document_replacement_requests(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  request_id uuid NOT NULL UNIQUE,
  application_id uuid NOT NULL REFERENCES public.loan_applications(id) ON DELETE CASCADE,
  document_id uuid NOT NULL REFERENCES public.loan_documents(id) ON DELETE CASCADE,
  version_id uuid NOT NULL,
  document_kind text NOT NULL,
  review_id uuid REFERENCES public.loan_document_reviews(id) ON DELETE SET NULL,
  assignment_id uuid REFERENCES public.review_assignments(id) ON DELETE SET NULL,
  stage text NOT NULL CHECK(stage IN ('CRECOM','BOD')),
  requested_by uuid NOT NULL REFERENCES auth.users(id),
  requested_by_name text NOT NULL CHECK(length(requested_by_name) BETWEEN 1 AND 160),
  reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 1000),
  requested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  deadline_at timestamptz NOT NULL,
  reminders_sent integer NOT NULL DEFAULT 0 CHECK(reminders_sent BETWEEN 0 AND 2),
  last_reminder_at timestamptz,
  status text NOT NULL DEFAULT 'open' CHECK(status IN ('open','replaced','cancelled','closed')),
  resolved_at timestamptz,
  replacement_version_id uuid,
  CHECK(deadline_at>requested_at),
  CHECK((status='open')=(resolved_at IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS document_replacement_requests_one_open
  ON public.document_replacement_requests(document_id) WHERE status='open';
CREATE INDEX IF NOT EXISTS document_replacement_requests_due
  ON public.document_replacement_requests(deadline_at) WHERE status='open';
CREATE INDEX IF NOT EXISTS document_replacement_requests_application
  ON public.document_replacement_requests(application_id,requested_at DESC);

ALTER TABLE public.document_replacement_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.document_replacement_requests FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.document_replacement_requests TO authenticated;
GRANT ALL ON public.document_replacement_requests TO service_role;
DROP POLICY IF EXISTS staff_read_document_replacement_requests ON public.document_replacement_requests;
CREATE POLICY staff_read_document_replacement_requests ON public.document_replacement_requests
  FOR SELECT TO authenticated USING(public.document_staff_access('applications.verify'));
DROP POLICY IF EXISTS member_read_document_replacement_requests ON public.document_replacement_requests;
CREATE POLICY member_read_document_replacement_requests ON public.document_replacement_requests
  FOR SELECT TO authenticated USING(EXISTS(
    SELECT 1 FROM public.loan_applications a JOIN public.members m ON m.id=a.member_id
    WHERE a.id=document_replacement_requests.application_id AND m.user_id=auth.uid()));

CREATE OR REPLACE FUNCTION public.document_kind_label(p_kind text)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path='' AS $$
  SELECT CASE p_kind WHEN 'validId' THEN 'Valid ID' WHEN 'payslip' THEN 'Pay Slip'
    WHEN 'collateral' THEN 'Collateral Document' WHEN 'employerCertification' THEN 'Employer Certification'
    WHEN 'coMakerId' THEN 'Co-maker Valid ID' ELSE 'Supporting Document' END;
$$;

CREATE OR REPLACE FUNCTION public.philippine_time_label(p_at timestamptz)
RETURNS text LANGUAGE sql STABLE SET search_path='' AS $$
  SELECT to_char(p_at AT TIME ZONE 'Asia/Manila','FMMonth FMDD, YYYY "at" FMHH12:MI AM');
$$;

-- Called by the assigned committee reviewer with their own session.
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
  IF p_request_id IS NULL OR p_document_id IS NULL OR p_version_id IS NULL OR length(clean) NOT BETWEEN 1 AND 1000 THEN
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

-- A newer version of the requested file resolves the request.
CREATE OR REPLACE FUNCTION public.resolve_document_replacement_request()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
BEGIN
  UPDATE public.document_replacement_requests SET status='replaced',resolved_at=clock_timestamp(),replacement_version_id=NEW.id
  WHERE document_id=NEW.document_id AND status='open' AND version_id<>NEW.id;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.resolve_document_replacement_request() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS resolve_document_replacement_request ON public.loan_document_versions;
CREATE TRIGGER resolve_document_replacement_request
AFTER INSERT ON public.loan_document_versions
FOR EACH ROW EXECUTE FUNCTION public.resolve_document_replacement_request();

-- Same rules as 20261112100000, plus: an application whose requested
-- replacement is past its deadline may be cancelled by the trusted worker.
CREATE OR REPLACE FUNCTION public.committee_transition_allowed(
  p_application uuid,p_old text,p_new text,p_caller name
)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE d public.application_final_decisions%ROWTYPE;
BEGIN
 IF auth.uid() IS NOT NULL AND NOT public.document_staff_access()
  AND NOT EXISTS(SELECT 1 FROM public.loan_applications a JOIN public.members m ON m.id=a.member_id WHERE a.id=p_application AND m.user_id=auth.uid()) THEN RETURN false; END IF;
 IF p_new IS NOT DISTINCT FROM p_old OR NOT EXISTS(SELECT 1 FROM public.application_verifications WHERE application_id=p_application) THEN RETURN true; END IF;
 -- Authenticated table updates must not bypass the trusted workflow procedure.
 IF p_caller NOT IN ('postgres','supabase_admin','service_role') THEN RETURN false; END IF;
 IF p_old IN ('pending','under review') AND p_new='returned'
  AND auth.uid() IS NOT NULL
  AND public.document_staff_access('applications.return')
  AND NOT EXISTS(SELECT 1 FROM public.application_final_decisions WHERE application_id=p_application)
  AND EXISTS(SELECT 1 FROM public.application_verifications WHERE application_id=p_application AND stage='returned_for_requirements')
 THEN RETURN true; END IF;
 IF p_old IN ('pending','under review') AND p_new='cancelled'
  AND NOT EXISTS(SELECT 1 FROM public.application_final_decisions WHERE application_id=p_application)
  AND EXISTS(SELECT 1 FROM public.document_replacement_requests r WHERE r.application_id=p_application
    AND r.status='open' AND r.deadline_at<=clock_timestamp())
 THEN RETURN true; END IF;
 SELECT * INTO d FROM public.application_final_decisions WHERE application_id=p_application;
 IF d.application_id IS NOT NULL AND (
  (p_new=CASE WHEN d.decision='approve' THEN 'approved' ELSE 'rejected' END AND p_old IN ('pending','under review'))
  OR (d.decision='approve' AND ((p_old='approved' AND p_new='released') OR (p_old IN ('released','overdue') AND p_new IN ('overdue','completed'))))
 ) THEN RETURN true; END IF;
 RETURN false;
END;
$$;

-- Run by the automated worker: send reminders after 1 and 2 days and cancel
-- applications whose requested file was not replaced within 3 days.
-- Notifications to members are emailed by portal_queue_borrower_email.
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
    IF EXISTS(SELECT 1 FROM public.loan_document_versions v JOIN public.loan_document_versions old ON old.id=r.version_id
      WHERE v.document_id=r.document_id AND v.version>old.version) THEN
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
REVOKE ALL ON FUNCTION public.document_kind_label(text),public.philippine_time_label(timestamptz) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.document_kind_label(text),public.philippine_time_label(timestamptz) TO authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

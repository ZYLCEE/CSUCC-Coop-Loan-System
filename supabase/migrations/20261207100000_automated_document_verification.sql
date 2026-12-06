-- Automated document verification and CRECOM forwarding.
--
-- The document verification worker (scripts/document-verification-worker.mjs)
-- reads each newly uploaded loan document with local OCR, records the result
-- under the "Automated Document Verification" system account, and forwards an
-- application to CRECOM once every requirement is verified and the borrower,
-- co-maker and witness evidence is complete. CRECOM, BOD and the Super Admin
-- final decision are unchanged.
--
-- The co-maker's valid ID is registered as a loan document (kind coMakerId)
-- when an application is submitted, so it is checked, shown to staff, and can
-- be replaced through the existing document replacement flow.
--
-- Only the service role can call the automation functions. They act through
-- the existing review and forwarding functions, so every permission, state
-- hash and committee seat check still applies.
BEGIN;

ALTER TABLE public.loan_documents DROP CONSTRAINT IF EXISTS loan_documents_kind_check;
ALTER TABLE public.loan_documents ADD CONSTRAINT loan_documents_kind_check
  CHECK (kind IN ('payslip','validId','collateral','employerCertification','supporting','coMakerId'));

CREATE TABLE IF NOT EXISTS public.automated_document_checks(
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  document_id uuid NOT NULL REFERENCES public.loan_documents(id) ON DELETE CASCADE,
  version_id uuid REFERENCES public.loan_document_versions(id) ON DELETE CASCADE,
  version_key uuid GENERATED ALWAYS AS (coalesce(version_id,'00000000-0000-0000-0000-000000000000'::uuid)) STORED,
  expected_kind text NOT NULL,
  outcome text NOT NULL CHECK (outcome IN ('verified','needs_replacement','error')),
  detected_kind text,
  ocr_confidence numeric,
  reason text CHECK (length(reason)<=2000),
  details jsonb NOT NULL DEFAULT '{}',
  review_id uuid REFERENCES public.loan_document_reviews(id) ON DELETE SET NULL,
  attempts integer NOT NULL DEFAULT 1,
  checked_at timestamptz NOT NULL DEFAULT clock_timestamp(),
  UNIQUE(document_id,version_key)
);
ALTER TABLE public.automated_document_checks ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.automated_document_checks FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.automated_document_checks TO authenticated;
GRANT ALL ON public.automated_document_checks TO service_role;
DROP POLICY IF EXISTS staff_read_automated_document_checks ON public.automated_document_checks;
CREATE POLICY staff_read_automated_document_checks ON public.automated_document_checks
  FOR SELECT TO authenticated USING (public.document_staff_access());

CREATE TABLE IF NOT EXISTS public.automated_forward_attempts(
  application_id uuid PRIMARY KEY REFERENCES public.loan_applications(id) ON DELETE CASCADE,
  attempts integer NOT NULL DEFAULT 0,
  last_attempt_at timestamptz,
  last_error text,
  forwarded_at timestamptz
);
ALTER TABLE public.automated_forward_attempts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.automated_forward_attempts FROM PUBLIC,anon,authenticated;
GRANT SELECT ON public.automated_forward_attempts TO authenticated;
GRANT ALL ON public.automated_forward_attempts TO service_role;
DROP POLICY IF EXISTS staff_read_automated_forward_attempts ON public.automated_forward_attempts;
CREATE POLICY staff_read_automated_forward_attempts ON public.automated_forward_attempts
  FOR SELECT TO authenticated USING (public.document_staff_access());

-- The worker creates this account through the Auth admin API on first start.
CREATE OR REPLACE FUNCTION public.automation_actor_id()
RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT u.id FROM auth.users u
  WHERE u.raw_app_meta_data->>'system_account'='document_automation'
    AND u.raw_app_meta_data->>'role'='admin'
    AND coalesce(u.raw_app_meta_data->>'account_status','active')='active'
    AND (u.banned_until IS NULL OR u.banned_until<=now())
  ORDER BY u.created_at LIMIT 1;
$$;

-- Register the co-maker valid ID uploaded with the invitation as a document of
-- the application. This runs inside the submission, before the packet hash
-- and the borrower's consent evidence are recorded, so the evidence covers it.
-- It never blocks a submission.
CREATE OR REPLACE FUNCTION public.register_co_maker_id_document()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE object_metadata jsonb; owner uuid; extension text; path text:=btrim(coalesce(NEW.co_maker_id_document_path,''));
BEGIN
  IF path='' THEN RETURN NEW; END IF;
  BEGIN
    IF EXISTS(SELECT 1 FROM public.loan_documents WHERE loan_application_id=NEW.id AND kind='coMakerId')
      OR EXISTS(SELECT 1 FROM public.loan_documents WHERE storage_path=path) THEN RETURN NEW; END IF;
    SELECT m.user_id INTO owner FROM public.members m WHERE m.id=NEW.member_id;
    IF owner IS NULL OR split_part(path,'/',1)<>owner::text THEN RETURN NEW; END IF;
    SELECT o.metadata INTO object_metadata FROM storage.objects o WHERE o.bucket_id='loan-documents' AND o.name=path;
    IF NOT FOUND THEN RETURN NEW; END IF;
    extension:=lower(substring(path FROM '\.([A-Za-z0-9]{1,5})$'));
    INSERT INTO public.loan_documents(loan_application_id,user_id,kind,storage_path,original_name,content_type,size_bytes)
    VALUES(NEW.id,owner,'coMakerId',path,'co-maker-valid-id.'||coalesce(extension,'jpg'),
      coalesce(object_metadata->>'mimetype','application/octet-stream'),
      greatest(1,least(coalesce((object_metadata->>'size')::bigint,1),10485760)));
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Co-maker ID document was not registered for %: %',NEW.application_id,SQLERRM;
  END;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.register_co_maker_id_document() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS register_co_maker_id_document ON public.loan_applications;
CREATE TRIGGER register_co_maker_id_document
AFTER INSERT ON public.loan_applications
FOR EACH ROW EXECUTE FUNCTION public.register_co_maker_id_document();

-- Latest file versions that have no review yet. Failed reads are retried a
-- few times before the file is left for staff.
CREATE OR REPLACE FUNCTION public.automation_document_queue(p_limit integer DEFAULT 5)
RETURNS TABLE(document_id uuid,version_id uuid,kind text,storage_path text,content_type text,application_id text,attempts integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
  SELECT d.id,v.id,d.kind,coalesce(v.storage_path,d.storage_path),coalesce(v.content_type,d.content_type),a.application_id,coalesce(c.attempts,0)
  FROM public.loan_documents d
  JOIN public.loan_applications a ON a.id=d.loan_application_id
  LEFT JOIN LATERAL(SELECT x.* FROM public.loan_document_versions x WHERE x.document_id=d.id ORDER BY x.version DESC LIMIT 1) v ON true
  LEFT JOIN public.automated_document_checks c ON c.document_id=d.id AND c.version_key=coalesce(v.id,'00000000-0000-0000-0000-000000000000'::uuid)
  WHERE a.status IN ('pending','under review')
    AND NOT EXISTS(SELECT 1 FROM public.application_final_decisions f WHERE f.application_id=a.id)
    AND NOT EXISTS(SELECT 1 FROM public.loan_document_reviews r WHERE r.document_id=d.id AND r.version_id IS NOT DISTINCT FROM v.id)
    AND (c.id IS NULL OR (c.outcome='error' AND c.attempts<3 AND c.checked_at<clock_timestamp()-interval '2 minutes'))
  ORDER BY coalesce(v.created_at,d.created_at),d.id
  LIMIT greatest(1,least(coalesce(p_limit,5),20));
$$;

CREATE OR REPLACE FUNCTION public.automation_record_document_check(
  p_document_id uuid,p_version_id uuid,p_outcome text,p_detected_kind text,p_reason text,p_confidence numeric,p_details jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actor uuid:=public.automation_actor_id(); previous_subject text:=current_setting('request.jwt.claim.sub',true);
  d public.loan_documents%ROWTYPE; latest uuid; review jsonb; review_id uuid;
BEGIN
  IF actor IS NULL THEN RAISE EXCEPTION 'The automated verification account is not configured.'; END IF;
  IF p_outcome IS NULL OR p_outcome NOT IN ('verified','needs_replacement','error') THEN RAISE EXCEPTION 'Choose a valid automated check outcome.'; END IF;
  IF p_outcome='needs_replacement' AND length(btrim(coalesce(p_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'A replacement reason is required.'; END IF;
  SELECT * INTO STRICT d FROM public.loan_documents WHERE id=p_document_id;
  SELECT v.id INTO latest FROM public.loan_document_versions v WHERE v.document_id=d.id ORDER BY v.version DESC LIMIT 1;
  IF latest IS DISTINCT FROM p_version_id THEN RAISE EXCEPTION 'This file has a newer version.' USING ERRCODE='40001'; END IF;
  IF p_outcome<>'error' THEN
    PERFORM set_config('request.jwt.claim.sub',actor::text,true);
    review:=public.record_document_review(p_document_id,p_version_id,NULL,p_outcome,CASE WHEN p_outcome='needs_replacement' THEN btrim(p_reason) END);
    PERFORM set_config('request.jwt.claim.sub',coalesce(previous_subject,''),true);
    review_id:=(review->>'id')::uuid;
  END IF;
  INSERT INTO public.automated_document_checks AS c(document_id,version_id,expected_kind,outcome,detected_kind,ocr_confidence,reason,details,review_id)
  VALUES(d.id,p_version_id,d.kind,p_outcome,p_detected_kind,p_confidence,nullif(btrim(coalesce(p_reason,'')),''),coalesce(p_details,'{}'),review_id)
  ON CONFLICT(document_id,version_key) DO UPDATE SET outcome=excluded.outcome,detected_kind=excluded.detected_kind,
    ocr_confidence=excluded.ocr_confidence,reason=excluded.reason,details=excluded.details,review_id=excluded.review_id,
    attempts=c.attempts+1,checked_at=clock_timestamp();
  RETURN jsonb_build_object('outcome',p_outcome,'reviewId',review_id);
EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('request.jwt.claim.sub',coalesce(previous_subject,''),true);
  RAISE;
END;
$$;

-- Forward applications whose only remaining blockers are the three staff
-- checklist items. The checks are recorded by the automated account through
-- the same protected action staff use, which assigns the three CRECOM seats.
CREATE OR REPLACE FUNCTION public.automation_forward_ready_applications(p_limit integer DEFAULT 10)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE actor uuid:=public.automation_actor_id(); previous_subject text:=current_setting('request.jwt.claim.sub',true);
  app record; state jsonb; remaining jsonb; outcome jsonb:='[]';
  checklist jsonb:=jsonb_build_array('Complete the identity and application details check.',
    'Complete the membership eligibility and affordability check.','Complete the loan terms and payment projection check.');
BEGIN
  IF actor IS NULL THEN RAISE EXCEPTION 'The automated verification account is not configured.'; END IF;
  FOR app IN
    SELECT a.id,a.application_id FROM public.loan_applications a
    LEFT JOIN public.automated_forward_attempts f ON f.application_id=a.id
    WHERE a.status IN ('pending','under review')
      AND NOT EXISTS(SELECT 1 FROM public.application_final_decisions x WHERE x.application_id=a.id)
      AND NOT EXISTS(SELECT 1 FROM public.application_review_cycles c WHERE c.application_id=a.id AND c.status<>'superseded')
      AND EXISTS(SELECT 1 FROM public.loan_documents d WHERE d.loan_application_id=a.id)
      AND NOT EXISTS(
        SELECT 1 FROM public.loan_documents d
        LEFT JOIN LATERAL(SELECT v.id FROM public.loan_document_versions v WHERE v.document_id=d.id ORDER BY v.version DESC LIMIT 1) v ON true
        LEFT JOIN LATERAL(SELECT r.status FROM public.loan_document_reviews r WHERE r.document_id=d.id AND r.version_id IS NOT DISTINCT FROM v.id
          ORDER BY r.created_at DESC,r.id DESC LIMIT 1) r ON true
        WHERE d.loan_application_id=a.id AND r.status IS DISTINCT FROM 'verified')
      AND (f.application_id IS NULL OR f.last_attempt_at IS NULL OR f.last_attempt_at<clock_timestamp()-interval '1 minute')
    ORDER BY a.created_at,a.id
    LIMIT greatest(1,least(coalesce(p_limit,10),50))
  LOOP
    BEGIN
      PERFORM set_config('request.jwt.claim.sub',actor::text,true);
      state:=public.get_application_verification(app.application_id);
      PERFORM set_config('request.jwt.claim.sub',coalesce(previous_subject,''),true);
      SELECT coalesce(jsonb_agg(value),'[]') INTO remaining FROM jsonb_array_elements(state->'blockers') WHERE NOT checklist @> jsonb_build_array(value);
      IF (state->>'canEnroll')::boolean IS DISTINCT FROM true OR state->>'stage' NOT IN ('not_started','needs_verification') THEN
        CONTINUE;
      ELSIF jsonb_array_length(remaining)>0 THEN
        INSERT INTO public.automated_forward_attempts AS f(application_id,attempts,last_attempt_at,last_error)
        VALUES(app.id,1,clock_timestamp(),left(remaining::text,2000))
        ON CONFLICT(application_id) DO UPDATE SET attempts=f.attempts+1,last_attempt_at=excluded.last_attempt_at,last_error=excluded.last_error;
        outcome:=outcome||jsonb_build_object('applicationId',app.application_id,'forwarded',false,'waitingFor',remaining);
      ELSE
        PERFORM public.portal_application_action(actor,'verify_and_forward',jsonb_build_object(
          'applicationId',app.application_id,'operation','verify_and_forward','revision',(state->>'revision')::integer,
          'stateHash',state->>'stateHash','requestId',gen_random_uuid(),
          'payload',jsonb_build_object('checks',jsonb_build_object('identity',true,'eligibility',true,'terms',true))));
        INSERT INTO public.automated_forward_attempts AS f(application_id,attempts,last_attempt_at,last_error,forwarded_at)
        VALUES(app.id,1,clock_timestamp(),NULL,clock_timestamp())
        ON CONFLICT(application_id) DO UPDATE SET attempts=f.attempts+1,last_attempt_at=excluded.last_attempt_at,last_error=NULL,forwarded_at=excluded.forwarded_at;
        outcome:=outcome||jsonb_build_object('applicationId',app.application_id,'forwarded',true);
      END IF;
    EXCEPTION WHEN OTHERS THEN
      PERFORM set_config('request.jwt.claim.sub',coalesce(previous_subject,''),true);
      INSERT INTO public.automated_forward_attempts AS f(application_id,attempts,last_attempt_at,last_error)
      VALUES(app.id,1,clock_timestamp(),left(SQLERRM,2000))
      ON CONFLICT(application_id) DO UPDATE SET attempts=f.attempts+1,last_attempt_at=excluded.last_attempt_at,last_error=excluded.last_error;
      outcome:=outcome||jsonb_build_object('applicationId',app.application_id,'forwarded',false,'error',SQLERRM);
    END;
  END LOOP;
  RETURN outcome;
END;
$$;

REVOKE ALL ON FUNCTION public.automation_actor_id(),public.automation_document_queue(integer),
  public.automation_record_document_check(uuid,uuid,text,text,text,numeric,jsonb),
  public.automation_forward_ready_applications(integer) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.automation_actor_id(),public.automation_document_queue(integer),
  public.automation_record_document_check(uuid,uuid,text,text,text,numeric,jsonb),
  public.automation_forward_ready_applications(integer) TO service_role;

-- Name every document kind in member replacement notices (Employer
-- Certification previously appeared as "Supporting Document"). Bodies are
-- otherwise unchanged from 20261115162145 and 20261116180000.
CREATE OR REPLACE FUNCTION public.portal_prepare_borrower_notice()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE app public.loan_applications%ROWTYPE;activity public.portal_activity_events%ROWTYPE;review_event public.committee_review_events%ROWTYPE;cycle public.application_review_cycles%ROWTYPE;
 action text;reason text;document_kind text;total integer;approved integer;title text;message text;legacy_return boolean:=false;
BEGIN
 IF NEW.user_id IS NULL OR EXISTS(SELECT 1 FROM auth.users WHERE id=NEW.user_id AND raw_app_meta_data->>'role' IN ('super_admin','admin','crecom_member','bod_member')) THEN RETURN NEW;END IF;
 IF NEW.data->>'activityEventId' IS NOT NULL THEN SELECT * INTO activity FROM public.portal_activity_events WHERE id::text=NEW.data->>'activityEventId';END IF;
 SELECT a.* INTO app FROM public.loan_applications a JOIN public.members m ON m.id=a.member_id
 WHERE m.user_id=NEW.user_id AND (a.application_id=NEW.data->>'entityKey' OR a.application_id=split_part(NEW.message,':',1)) LIMIT 1;
 IF app.id IS NULL THEN RETURN NEW;END IF;
 action:=coalesce(NEW.data->>'event',NEW.data->>'action');
 IF action IS NULL AND NEW.title ILIKE '%return%' THEN action:='verification_return';legacy_return:=true;END IF;
 IF action='loan_under_review' AND current_setting('coop.verifying_and_routing',true)='true' THEN RETURN NULL;END IF;
 IF action IN ('verification_save_draft','document_uploaded','document_version_uploaded') THEN RETURN NULL;END IF;
 IF action='loan_submitted' THEN title:='Application received';message:=format('Your %s application %s has been received and is awaiting requirements review.',app.loan_type,app.application_id);
 ELSIF action IN ('verification_start','loan_under_review') THEN title:='Requirements review started';message:=format('We are reviewing the requirements for application %s. We will notify you if any information or documents need attention.',app.application_id);
 ELSIF action='verification_resubmit' THEN title:='Updates received';message:=format('We received your updates for application %s. Your corrected requirements are awaiting review.',app.application_id);
 ELSIF action='verification_mark_verified' THEN title:='Requirements verified';message:=format('Your requirements for application %s have been verified. Your application is now awaiting CRECOM review. Final approval and release are still pending.',app.application_id);
 ELSIF action='verification_return' THEN
  IF legacy_return THEN reason:=substring(NEW.message from length(app.application_id)+3);ELSE SELECT details->>'reason' INTO reason FROM public.application_workflow_events WHERE application_id=app.id AND action='return' ORDER BY created_at DESC LIMIT 1;END IF;
  title:='Application returned for correction';message:=format('Application %s needs corrections before review can continue. Required changes: %s. Update and resubmit the same application through the app.',app.application_id,coalesce(reason,split_part(NEW.message,':',2)));
 ELSIF action IN ('document_reviewed','document_verified','document_needs_replacement') THEN
  SELECT r.reason,d.kind INTO reason,document_kind FROM public.loan_document_reviews r JOIN public.loan_documents d ON d.id=r.document_id WHERE r.id::text=split_part(activity.source_key,':',2) AND r.status='needs_replacement';
  -- This trigger may not be able to resolve activity metadata for older or
  -- alternate review paths. Preserve the original recipient notification.
  IF document_kind IS NULL THEN RETURN NEW;END IF;
  title:='Document replacement required';message:=format('Please replace your %s for application %s. Reason: %s. Open the app to upload a replacement.',CASE document_kind WHEN 'validId' THEN 'Valid ID' WHEN 'payslip' THEN 'Pay Slip' WHEN 'collateral' THEN 'Collateral Document' WHEN 'employerCertification' THEN 'Employer Certification' WHEN 'coMakerId' THEN 'Co-maker Valid ID' ELSE 'Supporting Document' END,app.application_id,reason);
 ELSIF action IN ('committee_approve','committee_reject') THEN
  SELECT * INTO review_event FROM public.committee_review_events WHERE id::text=split_part(activity.source_key,':',2);
  SELECT * INTO cycle FROM public.application_review_cycles WHERE id=review_event.cycle_id;
  IF cycle.id IS NULL THEN RETURN NEW;END IF;
  SELECT count(*) FILTER(WHERE d.decision='approve'),count(*) INTO approved,total FROM public.review_assignments x JOIN public.individual_review_decisions d ON d.assignment_id=x.id WHERE x.review_cycle_id=cycle.id AND x.state='decision_recorded';
  IF action='committee_reject' THEN
   SELECT d.member_reason INTO reason FROM public.individual_review_decisions d WHERE d.assignment_id=review_event.assignment_id;
   title:=cycle.stage||' review requires attention';message:=format('%s did not approve application %s. %s Your application cannot proceed to approval or release while this decision remains unresolved. We will notify you of the next step.',CASE WHEN cycle.stage='BOD' THEN 'BOD' ELSE 'A CRECOM reviewer' END,app.application_id,CASE WHEN reason IS NOT NULL THEN 'Reason: '||reason||'.' ELSE 'Open the app to review the available decision details.' END);
  ELSIF cycle.stage='BOD' THEN title:='BOD review complete';message:=format('BOD approved application %s. Your application is awaiting the Super Admin’s final decision.',app.application_id);
  ELSIF approved=3 THEN title:='CRECOM review complete';message:=format('All three CRECOM reviewers approved application %s. Your application is now awaiting BOD review.',app.application_id);
  ELSE title:=format('CRECOM review update: %s of 3 approved',approved);message:=format('A CRECOM reviewer approved application %s. %s of 3 required approvals are recorded.',app.application_id,approved);END IF;
 ELSIF action='loan_released' THEN title:='Loan released';message:=format('Your loan under application %s was released on %s. Net proceeds: ₱%s. View your release details and repayment schedule in the app.',app.application_id,app.date_released,to_char(app.amount-coalesce(app.processing_fee_amount_at_release,0)-coalesce(app.service_fee_amount_at_release,0),'FM999999999990.00'));
 END IF;
 IF title IS NOT NULL THEN NEW.title:=title;NEW.message:=message;END IF;
 NEW.data:=coalesce(NEW.data,'{}')||jsonb_build_object('category',coalesce(NEW.data->>'category','loans'),'entityType','application','entityKey',app.application_id,'applicationId',app.id,'event',coalesce(action,'application_update'),'emailHandledByReturn',legacy_return);
 RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.portal_notify_document_replacement()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE app_id uuid; application_reference text; owner uuid; activity_id uuid; kind text; message_text text;
BEGIN
  IF NEW.status IS DISTINCT FROM 'needs_replacement' THEN RETURN NEW; END IF;
  SELECT a.id,a.application_id,m.user_id,d.kind INTO app_id,application_reference,owner,kind
  FROM public.loan_documents d
  JOIN public.loan_applications a ON a.id=d.loan_application_id
  JOIN public.members m ON m.id=a.member_id
  JOIN auth.users u ON u.id=m.user_id
  WHERE d.id=NEW.document_id AND m.status='active'
    AND coalesce(u.raw_app_meta_data->>'account_status','active')='active'
    AND (u.banned_until IS NULL OR u.banned_until<=now());
  IF owner IS NULL THEN RETURN NEW; END IF;
  SELECT e.id INTO activity_id FROM public.portal_activity_events e
  WHERE e.source_key='loan_document_reviews:'||NEW.id::text;
  IF EXISTS(SELECT 1 FROM public.notifications n WHERE n.user_id=owner AND (
      n.data->>'documentReviewId'=NEW.id::text
      OR (activity_id IS NOT NULL AND n.data->>'activityEventId'=activity_id::text))) THEN RETURN NEW; END IF;
  message_text:=format('%s · %s · Document replacement requested. Reason: %s',application_reference,
    CASE kind WHEN 'validId' THEN 'Valid ID' WHEN 'payslip' THEN 'Pay Slip' WHEN 'collateral' THEN 'Collateral Document'
      WHEN 'employerCertification' THEN 'Employer Certification' WHEN 'coMakerId' THEN 'Co-maker Valid ID' ELSE 'Supporting Document' END,coalesce(NEW.reason,''));
  INSERT INTO public.notifications(user_id,title,message,type,read,data)
  VALUES(owner,'Document replacement required',message_text,'info',false,
    jsonb_strip_nulls(jsonb_build_object('activityEventId',activity_id,'documentReviewId',NEW.id,
      'category','documents','action','document_reviewed','event','document_reviewed','entityType','application',
      'entityKey',application_reference,'applicationId',app_id)))
  ON CONFLICT ((data->>'activityEventId'),user_id)
    WHERE data->>'activityEventId' IS NOT NULL DO NOTHING;
  RETURN NEW;
END;
$$;

NOTIFY pgrst,'reload schema';
COMMIT;

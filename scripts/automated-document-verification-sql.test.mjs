// Synthetic PostgreSQL execution only; never connects to a hosted database.
// Applies 20261207100000_automated_document_verification.sql to a stub schema
// with the real record_document_review and checks the automation functions.
import { PGlite } from "../node_modules/.committee-sql-qa/node_modules/@electric-sql/pglite/dist/index.js";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

process.on("uncaughtException", error => { console.error("FAIL", error.message, error.where ?? ""); process.exit(1); });
process.on("unhandledRejection", error => { console.error("FAIL", error?.message, error?.where ?? ""); process.exit(1); });
const db = new PGlite();
const id = n => `90000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const extract = (file, name) => {
  const source = readFileSync(file, "utf8"), match = source.match(new RegExp("CREATE(?: OR REPLACE)? FUNCTION public[.]" + name + "\\(", "i"));
  assert.ok(match, name);
  const tail = source.slice(match.index), tag = tail.match(/AS (\$\w*\$)/i)[1], end = tail.indexOf(tag + ";", tail.indexOf(tag) + tag.length);
  return tail.slice(0, end + tag.length + 1);
};
const M = "supabase/migrations/";
const ACTOR = id(1), MEMBER_USER = id(2), MEMBER = id(3), APP = id(10), APP2 = id(11);

await db.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;CREATE ROLE service_role;CREATE SCHEMA auth;CREATE SCHEMA storage;
 CREATE TABLE auth.users(id uuid PRIMARY KEY,email text,raw_app_meta_data jsonb DEFAULT '{}',raw_user_meta_data jsonb DEFAULT '{}',banned_until timestamptz,created_at timestamptz DEFAULT now());
 CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 CREATE TABLE storage.objects(bucket_id text,name text,metadata jsonb);
 CREATE TABLE public.members(id uuid PRIMARY KEY,user_id uuid,member_id text,status text DEFAULT 'active');
 CREATE TABLE public.loan_applications(id uuid PRIMARY KEY,application_id text UNIQUE,member_id uuid,status text DEFAULT 'pending',co_maker_id_document_path text,created_at timestamptz DEFAULT now());
 CREATE TABLE public.loan_documents(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),loan_application_id uuid REFERENCES public.loan_applications(id),user_id uuid NOT NULL,
   kind text NOT NULL CONSTRAINT loan_documents_kind_check CHECK(kind IN ('payslip','validId','collateral','employerCertification','supporting')),
   storage_path text NOT NULL UNIQUE,original_name text NOT NULL,content_type text NOT NULL,size_bytes bigint NOT NULL,created_at timestamptz DEFAULT clock_timestamp(),UNIQUE(loan_application_id,kind));
 CREATE TABLE public.loan_document_versions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),document_id uuid REFERENCES public.loan_documents(id),version integer,storage_path text,content_type text,created_at timestamptz DEFAULT clock_timestamp());
 CREATE TABLE public.loan_document_reviews(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),document_id uuid,version_id uuid,status text,reason text,reviewer_id uuid NOT NULL REFERENCES auth.users(id),reviewer_name text,created_at timestamptz DEFAULT clock_timestamp());
 CREATE TABLE public.admin_activity_logs(actor_id uuid,action_name text,target_id text,result text,details jsonb);
 CREATE TABLE public.application_final_decisions(application_id uuid PRIMARY KEY);
 CREATE TABLE public.application_review_cycles(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),application_id uuid,status text);
 CREATE TABLE public.notifications(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid,title text,message text,type text,read boolean,data jsonb);
 CREATE UNIQUE INDEX ON public.notifications((data->>'activityEventId'),user_id) WHERE data->>'activityEventId' IS NOT NULL;
 CREATE TABLE public.committee_review_events(id uuid PRIMARY KEY,cycle_id uuid,assignment_id uuid);
 CREATE TABLE public.portal_activity_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),source_key text);
 CREATE TABLE public.fixture_blockers(application_id uuid PRIMARY KEY,blockers jsonb);
 CREATE TABLE public.forward_calls(actor uuid,application_id text,checks jsonb,revision integer,state_hash text);
 ${extract(M + "20261110_document_workspace.sql", "document_staff_access")}
 ${extract(M + "20261110_document_workspace.sql", "document_actor_label")}
 ${extract(M + "20261116180000_block_reverify_and_notify_replacements.sql", "record_document_review")}
 -- Stubs for the workflow functions; both require an authorized actor like the real ones.
 CREATE FUNCTION public.get_application_verification(p text) RETURNS jsonb LANGUAGE plpgsql AS $$
 BEGIN
  IF NOT public.document_staff_access('applications.verify') THEN RAISE EXCEPTION 'Application verification permission is required.' USING ERRCODE='42501'; END IF;
  RETURN (SELECT jsonb_build_object('stage','not_started','canEnroll',true,'revision',0,'stateHash',repeat('a',64),
    'blockers',coalesce(f.blockers,'[]')) FROM public.loan_applications a LEFT JOIN public.fixture_blockers f ON f.application_id=a.id WHERE a.application_id=p);
 END $$;
 CREATE FUNCTION public.portal_application_action(p_actor_id uuid,p_operation text,p_args jsonb) RETURNS jsonb LANGUAGE plpgsql AS $$
 BEGIN
  PERFORM set_config('request.jwt.claim.sub',p_actor_id::text,true);
  IF NOT public.document_staff_access('applications.forward') THEN RAISE EXCEPTION 'Application forwarding permission is required.' USING ERRCODE='42501'; END IF;
  INSERT INTO public.forward_calls VALUES(p_actor_id,p_args->>'applicationId',p_args->'payload'->'checks',(p_args->>'revision')::int,p_args->>'stateHash');
  INSERT INTO public.application_review_cycles(application_id,status) SELECT id,'active' FROM public.loan_applications WHERE application_id=p_args->>'applicationId';
  RETURN '{}';
 END $$;
`);
await db.exec(readFileSync(M + "20261207100000_automated_document_verification.sql", "utf8"));
// Created by 20261116180000 in the real database; the migration replaces its function.
await db.exec(`CREATE TRIGGER portal_notify_document_replacement AFTER INSERT ON public.loan_document_reviews FOR EACH ROW EXECUTE FUNCTION public.portal_notify_document_replacement();`);

// Fixtures: borrower, an application with a co-maker ID, and its documents.
await db.exec(`
 INSERT INTO auth.users(id,email,raw_app_meta_data) VALUES('${MEMBER_USER}','m@example.test','{"role":"member"}');
 INSERT INTO public.members VALUES('${MEMBER}','${MEMBER_USER}','M-0001','active');
 INSERT INTO storage.objects VALUES('loan-documents','${MEMBER_USER}/LA-2026-0001/co_maker_id_abc.png','{"size":2048,"mimetype":"image/png"}');
 INSERT INTO public.loan_applications(id,application_id,member_id,co_maker_id_document_path) VALUES('${APP}','LA-2026-0001','${MEMBER}','${MEMBER_USER}/LA-2026-0001/co_maker_id_abc.png');
 INSERT INTO public.loan_applications(id,application_id,member_id,co_maker_id_document_path) VALUES('${APP2}','LA-2026-0002','${MEMBER}','someone-else/LA-2026-0002/co_maker_id_x.png');
 INSERT INTO public.loan_documents(loan_application_id,user_id,kind,storage_path,original_name,content_type,size_bytes) VALUES
  ('${APP}','${MEMBER_USER}','validId','${MEMBER_USER}/LA-2026-0001/validId.png','id.png','image/png',10),
  ('${APP}','${MEMBER_USER}','payslip','${MEMBER_USER}/LA-2026-0001/payslip.png','pay.png','image/png',10);
`);
const rows = async (sql, params) => (await db.query(sql, params)).rows;

// 1. The co-maker ID becomes a document only when it is in the borrower's folder and exists.
let docs = await rows(`SELECT kind,original_name,content_type,size_bytes,user_id FROM public.loan_documents WHERE kind='coMakerId'`);
assert.deepEqual(docs, [{ kind: "coMakerId", original_name: "co-maker-valid-id.png", content_type: "image/png", size_bytes: 2048, user_id: MEMBER_USER }]);
console.log("PASS co-maker ID registered as a document; foreign paths ignored");

// 2. Without the system account the automation refuses to act.
await assert.rejects(db.query(`SELECT public.automation_forward_ready_applications(10)`), /automated verification account is not configured/);
await db.exec(`INSERT INTO auth.users(id,email,raw_app_meta_data,raw_user_meta_data) VALUES('${ACTOR}','document-automation@csucc-coop.invalid',
  '{"role":"admin","system_account":"document_automation","admin_privileges":["documents.review","applications.verify","applications.forward"]}','{"full_name":"Automated Document Verification"}')`);
assert.equal((await rows(`SELECT public.automation_actor_id() AS id`))[0].id, ACTOR);
console.log("PASS system account required and resolved");

// 3. Queue lists the three unreviewed files.
let queue = await rows(`SELECT kind FROM public.automation_document_queue(10) ORDER BY kind`);
assert.deepEqual(queue.map(r => r.kind), ["coMakerId", "payslip", "validId"]);

// Nothing is forwarded while documents are unverified.
assert.deepEqual((await rows(`SELECT public.automation_forward_ready_applications(10) AS r`))[0].r, []);

// 4. Record results through the real review function, as the system account.
const doc = async kind => (await rows(`SELECT id FROM public.loan_documents WHERE loan_application_id=$1 AND kind=$2`, [APP, kind]))[0].id;
await db.query(`SELECT public.automation_record_document_check($1,NULL,'verified','validId',NULL,91,'{}')`, [await doc("validId")]);
await db.query(`SELECT public.automation_record_document_check($1,NULL,'needs_replacement',NULL,'Please upload the Pay Slip.',40,'{}')`, [await doc("payslip")]);
await db.query(`SELECT public.automation_record_document_check($1,NULL,'error',NULL,'Download failed',NULL,'{}')`, [await doc("coMakerId")]);
const reviews = await rows(`SELECT d.kind,r.status,r.reason,r.reviewer_id,r.reviewer_name FROM public.loan_document_reviews r JOIN public.loan_documents d ON d.id=r.document_id ORDER BY d.kind`);
assert.deepEqual(reviews.map(r => [r.kind, r.status, r.reviewer_id, r.reviewer_name]), [
  ["payslip", "needs_replacement", ACTOR, "Automated Document Verification"], ["validId", "verified", ACTOR, "Automated Document Verification"]]);
assert.equal((await rows(`SELECT current_setting('request.jwt.claim.sub',true) AS s`))[0].s ?? "", "");
const notice = await rows(`SELECT title,message FROM public.notifications WHERE user_id=$1`, [MEMBER_USER]);
assert.equal(notice.length, 1);
assert.match(notice[0].message, /Pay Slip · Document replacement requested. Reason: Please upload the Pay Slip\./);
console.log("PASS results recorded as the system account; member notified of replacement");

// 5. Errors retry later (not immediately); reviewed files leave the queue.
queue = await rows(`SELECT kind FROM public.automation_document_queue(10)`);
assert.deepEqual(queue, []);
await db.exec(`UPDATE public.automated_document_checks SET checked_at=now()-interval '3 minutes' WHERE outcome='error'`);
queue = await rows(`SELECT kind,attempts FROM public.automation_document_queue(10)`);
assert.deepEqual(queue, [{ kind: "coMakerId", attempts: 1 }]);
console.log("PASS failed reads retry after a delay");

// 6. A replacement upload is queued again, then verified.
await db.query(`INSERT INTO public.loan_document_versions(document_id,version,storage_path,content_type) VALUES($1,2,'${MEMBER_USER}/LA-2026-0001/replacement_1.png','image/png')`, [await doc("payslip")]);
queue = await rows(`SELECT kind,version_id IS NOT NULL AS versioned,storage_path FROM public.automation_document_queue(10) ORDER BY kind`);
assert.deepEqual(queue.map(r => [r.kind, r.versioned]), [["coMakerId", false], ["payslip", true]]);
const v2 = (await rows(`SELECT id FROM public.loan_document_versions`))[0].id;
await assert.rejects(db.query(`SELECT public.automation_record_document_check($1,NULL,'verified',NULL,NULL,NULL,'{}')`, [await doc("payslip")]), /newer version/);
await db.query(`SELECT public.automation_record_document_check($1,$2,'verified','payslip',NULL,88,'{}')`, [await doc("payslip"), v2]);
await db.query(`SELECT public.automation_record_document_check($1,NULL,'verified','validId',NULL,77,'{}')`, [await doc("coMakerId")]);
assert.equal((await rows(`SELECT attempts FROM public.automated_document_checks WHERE document_id=$1`, [await doc("coMakerId")]))[0].attempts, 2);
console.log("PASS replacement versions are re-checked");

// 7. Forwarding waits for non-checklist blockers, then forwards with all checks.
await db.query(`INSERT INTO public.fixture_blockers VALUES($1,$2)`, [APP, JSON.stringify(["Current borrower consent evidence has not been recorded.", "Complete the identity and application details check."])]);
let forwarded = (await rows(`SELECT public.automation_forward_ready_applications(10) AS r`))[0].r;
assert.equal(forwarded[0].forwarded, false);
assert.deepEqual(forwarded[0].waitingFor, ["Current borrower consent evidence has not been recorded."]);
assert.equal((await rows(`SELECT count(*)::int AS n FROM public.forward_calls`))[0].n, 0);
// Within the retry delay it is not attempted again.
assert.deepEqual((await rows(`SELECT public.automation_forward_ready_applications(10) AS r`))[0].r, []);
await db.query(`UPDATE public.fixture_blockers SET blockers=$2 WHERE application_id=$1`, [APP, JSON.stringify(["Complete the identity and application details check.",
  "Complete the membership eligibility and affordability check.", "Complete the loan terms and payment projection check."])]);
await db.exec(`UPDATE public.automated_forward_attempts SET last_attempt_at=now()-interval '2 minutes'`);
forwarded = (await rows(`SELECT public.automation_forward_ready_applications(10) AS r`))[0].r;
assert.deepEqual(forwarded, [{ applicationId: "LA-2026-0001", forwarded: true }]);
const call = (await rows(`SELECT * FROM public.forward_calls`))[0];
assert.equal(call.actor, ACTOR);
assert.deepEqual(call.checks, { identity: true, eligibility: true, terms: true });
// Once a review cycle exists it is never forwarded again.
await db.exec(`UPDATE public.automated_forward_attempts SET last_attempt_at=now()-interval '2 minutes'`);
assert.deepEqual((await rows(`SELECT public.automation_forward_ready_applications(10) AS r`))[0].r, []);
console.log("PASS forwards to CRECOM only when every non-checklist requirement is met");

// 8. A failed forward (e.g. a CRECOM seat is vacant) is recorded, not raised.
await db.exec(`UPDATE auth.users SET raw_app_meta_data=raw_app_meta_data||'{"admin_privileges":["documents.review","applications.verify"]}' WHERE id='${ACTOR}';
 DELETE FROM public.application_review_cycles; DELETE FROM public.automated_forward_attempts;`);
forwarded = (await rows(`SELECT public.automation_forward_ready_applications(10) AS r`))[0].r;
assert.match(forwarded[0].error, /forwarding permission is required/);
assert.match((await rows(`SELECT last_error FROM public.automated_forward_attempts`))[0].last_error, /forwarding permission/);
console.log("PASS forwarding failures are recorded for retry");

// 9. Only the service role may call the automation functions.
const grants = await rows(`SELECT p.proname,has_function_privilege('authenticated',p.oid,'EXECUTE') AS member,has_function_privilege('service_role',p.oid,'EXECUTE') AS service
 FROM pg_proc p WHERE p.proname LIKE 'automation_%' ORDER BY p.proname`);
assert.equal(grants.length, 4);
assert.ok(grants.every(g => g.member === false && g.service === true));
console.log("PASS automation functions are service-role only");

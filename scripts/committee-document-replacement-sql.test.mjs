// Synthetic PostgreSQL execution only; never connects to a hosted database.
// Applies 20261207120000_committee_document_replacement.sql to a stub schema
// that includes the real status, verification and replacement-notice triggers.
import { PGlite } from "../node_modules/.committee-sql-qa/node_modules/@electric-sql/pglite/dist/index.js";
import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

const fail = error => { console.error("FAIL", error?.message, error?.where ?? "", error?.stack?.split("\n").find(line => line.includes("test.mjs:")) ?? ""); process.exit(1); };
process.on("uncaughtException", fail);
process.on("unhandledRejection", fail);
const db = new PGlite();
const id = n => `91000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const extract = (file, name) => {
  const source = readFileSync(file, "utf8"), pattern = new RegExp("CREATE(?: OR REPLACE)? FUNCTION public[.]" + name + "\\s*\\(", "gi");
  let match, last; while ((match = pattern.exec(source))) last = match;
  assert.ok(last, name);
  const tail = source.slice(last.index), tag = tail.match(/AS (\$\w*\$)/i)[1], end = tail.indexOf(tag + ";", tail.indexOf(tag) + tag.length);
  return tail.slice(0, end + tag.length + 1).replace(/^CREATE FUNCTION/i, "CREATE OR REPLACE FUNCTION");
};
const M = "supabase/migrations/";
const AUTOMATION = id(1), MEMBER_USER = id(2), MEMBER = id(3), R1 = id(4), R2 = id(5), R3 = id(6), OUTSIDER = id(7);
const APP = id(10), APP2 = id(11), APP3 = id(12), CYCLE = id(20), CYCLE2 = id(21);
const A1 = id(30), A2 = id(31), A3 = id(32), B1 = id(33);

await db.exec(`
 CREATE ROLE anon;CREATE ROLE authenticated;CREATE ROLE service_role;CREATE SCHEMA auth;
 CREATE TABLE auth.users(id uuid PRIMARY KEY,email text,raw_app_meta_data jsonb DEFAULT '{}',raw_user_meta_data jsonb DEFAULT '{}',banned_until timestamptz,created_at timestamptz DEFAULT now());
 CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql AS $$SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid$$;
 CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql AS $$SELECT coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb$$;
 CREATE TABLE public.members(id uuid PRIMARY KEY,user_id uuid,member_id text,status text DEFAULT 'active');
 CREATE TABLE public.loan_applications(id uuid PRIMARY KEY,application_id text UNIQUE,member_id uuid,status text DEFAULT 'pending',created_at timestamptz DEFAULT now());
 CREATE TABLE public.loan_documents(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),loan_application_id uuid REFERENCES public.loan_applications(id),user_id uuid NOT NULL,kind text NOT NULL,storage_path text,UNIQUE(loan_application_id,kind));
 CREATE TABLE public.loan_document_versions(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),document_id uuid REFERENCES public.loan_documents(id),version integer,created_at timestamptz DEFAULT clock_timestamp());
 CREATE TABLE public.loan_document_reviews(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),document_id uuid,version_id uuid,status text,reason text CHECK(length(reason)<=2000),reviewer_id uuid NOT NULL REFERENCES auth.users(id),reviewer_name text,created_at timestamptz DEFAULT clock_timestamp());
 CREATE TABLE public.admin_activity_logs(actor_id uuid NOT NULL REFERENCES auth.users(id),action_name text,target_id text,result text,details jsonb);
 CREATE TABLE public.application_final_decisions(application_id uuid PRIMARY KEY,decision text);
 CREATE TABLE public.application_review_cycles(id uuid PRIMARY KEY,application_id uuid,stage text,status text,packet_snapshot jsonb,closed_at timestamptz);
 CREATE TABLE public.review_assignments(id uuid PRIMARY KEY,review_cycle_id uuid,reviewer_auth_id uuid,state text,revision integer DEFAULT 0);
 CREATE TABLE public.application_verifications(application_id uuid PRIMARY KEY,stage text,checks jsonb,notes text DEFAULT '',policy_id uuid,verified_state_hash text,verified_snapshot jsonb,verified_by uuid,verified_at timestamptz,revision integer DEFAULT 1,updated_by uuid,updated_at timestamptz);
 CREATE TABLE public.notifications(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),user_id uuid,title text,message text,type text,read boolean,data jsonb);
 CREATE UNIQUE INDEX ON public.notifications((data->>'activityEventId'),user_id) WHERE data->>'activityEventId' IS NOT NULL;
 CREATE TABLE public.portal_activity_events(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),source_key text);
 CREATE TABLE public.packet_state(cycle_id uuid PRIMARY KEY,current boolean);
 ${extract(M + "20261110_document_workspace.sql", "document_staff_access")}
 ${extract(M + "20261111140000_agreed_approval_workflow.sql", "pending_loan_workflow_status")}
 ${extract(M + "20261111_committee_review.sql", "guard_enrolled_application_decision")}
 ${extract(M + "20261111_committee_review.sql", "committee_guard_verification_edit")}
 ${extract(M + "20261207100000_automated_document_verification.sql", "automation_actor_id")}
 ${extract(M + "20261207100000_automated_document_verification.sql", "portal_notify_document_replacement")}
 -- Stand-ins for the committee access checks.
 CREATE FUNCTION public.committee_assignment_eligible(p uuid) RETURNS boolean LANGUAGE sql AS $$
  SELECT EXISTS(SELECT 1 FROM public.review_assignments WHERE id=p AND reviewer_auth_id=auth.uid())$$;
 CREATE FUNCTION public.committee_packet_is_current(p uuid) RETURNS boolean LANGUAGE sql AS $$
  SELECT coalesce((SELECT current FROM public.packet_state WHERE cycle_id=p),true)$$;
 CREATE TRIGGER a_pending_loan_workflow_status BEFORE INSERT OR UPDATE OF status ON public.loan_applications FOR EACH ROW EXECUTE FUNCTION public.pending_loan_workflow_status();
 CREATE TRIGGER guard_enrolled_application_decision BEFORE UPDATE OF status ON public.loan_applications FOR EACH ROW EXECUTE FUNCTION public.guard_enrolled_application_decision();
 CREATE TRIGGER committee_guard_verification_edit BEFORE UPDATE ON public.application_verifications FOR EACH ROW EXECUTE FUNCTION public.committee_guard_verification_edit();
 CREATE TRIGGER portal_notify_document_replacement AFTER INSERT ON public.loan_document_reviews FOR EACH ROW EXECUTE FUNCTION public.portal_notify_document_replacement();
`);
await db.exec(readFileSync(M + "20261207120000_committee_document_replacement.sql", "utf8"));
// Consent stubs for the carry-over trigger recreated by the follow-up migration.
await db.exec(`
 ALTER TABLE public.loan_document_versions ADD COLUMN uploaded_by uuid;
 CREATE TABLE public.loan_submission_agreements(id uuid PRIMARY KEY,application_id uuid,borrower_user_id uuid,terms_accepted boolean,information_certified boolean,packet_hash text);
 CREATE TABLE public.application_consent_evidence(id uuid PRIMARY KEY,application_id uuid,kind text,packet_hash text,invalidated_at timestamptz,evidence_reference text);
 CREATE FUNCTION public.private_application_verification_state(p_id uuid) RETURNS jsonb LANGUAGE sql AS $$
  SELECT jsonb_build_object('packetHash','hash-'||(SELECT count(*) FROM public.loan_document_versions v JOIN public.loan_documents d ON d.id=v.document_id WHERE d.loan_application_id=p_id)) $$;
`);
await db.exec(readFileSync(M + "20261207130000_replacement_original_uploads.sql", "utf8"));
await db.exec(readFileSync(M + "20261207140000_unlimited_replacement_reason.sql", "utf8"));
// Stand-ins used by the member resubmission rules restored in 20261208110000.
await db.exec(`
 CREATE FUNCTION public.document_member_active() RETURNS boolean LANGUAGE sql AS $$
  SELECT EXISTS(SELECT 1 FROM public.members WHERE user_id=auth.uid() AND status='active')$$;
 CREATE TABLE public.application_workflow_events(application_id uuid,actor_id uuid,action text);
`);
await db.exec(readFileSync(M + "20261208110000_restore_member_resubmission.sql", "utf8"));
await db.exec(`CREATE TRIGGER carry_consent_after_requested_replacement AFTER INSERT ON public.loan_document_versions FOR EACH ROW EXECUTE FUNCTION public.carry_consent_after_requested_replacement();`);

// Fixtures: a borrower, three CRECOM reviewers and two applications in CRECOM review.
await db.exec(`
 INSERT INTO auth.users(id,email,raw_app_meta_data,raw_user_meta_data) VALUES
  ('${AUTOMATION}','document-automation@csucc-coop.invalid','{"role":"admin","system_account":"document_automation"}','{}'),
  ('${MEMBER_USER}','m@example.test','{"role":"member"}','{}'),
  ('${R1}','r1@example.test','{"role":"crecom_member"}','{"full_name":"Reviewer One"}'),
  ('${R2}','r2@example.test','{"role":"crecom_member"}','{}'),
  ('${R3}','r3@example.test','{"role":"crecom_member"}','{}'),
  ('${OUTSIDER}','x@example.test','{"role":"crecom_member"}','{}');
 INSERT INTO public.members VALUES('${MEMBER}','${MEMBER_USER}','M-0001','active');
 INSERT INTO public.loan_applications(id,application_id,member_id) VALUES('${APP}','LA-2026-0001','${MEMBER}'),('${APP2}','LA-2026-0002','${MEMBER}'),('${APP3}','LA-2026-0003','${MEMBER}');
 INSERT INTO public.loan_documents(id,loan_application_id,user_id,kind) VALUES
  ('${id(40)}','${APP}','${MEMBER_USER}','validId'),('${id(41)}','${APP}','${MEMBER_USER}','payslip'),('${id(42)}','${APP2}','${MEMBER_USER}','coMakerId');
 INSERT INTO public.loan_document_versions(id,document_id,version) VALUES('${id(50)}','${id(40)}',1),('${id(51)}','${id(41)}',1),('${id(52)}','${id(42)}',1);
 INSERT INTO public.application_verifications(application_id,stage,checks,verified_state_hash) VALUES
  ('${APP}','ready_for_committee','{"identity":true,"eligibility":true,"terms":true}','hash'),
  ('${APP2}','ready_for_committee','{"identity":true,"eligibility":true,"terms":true}','hash'),
  ('${APP3}','needs_verification','{}',NULL);
 INSERT INTO public.application_review_cycles(id,application_id,stage,status,packet_snapshot) VALUES
  ('${CYCLE}','${APP}','CRECOM','open','{"documents":[{"documentId":"${id(40)}","versionId":"${id(50)}"},{"documentId":"${id(41)}","versionId":"${id(51)}"}]}'),
  ('${CYCLE2}','${APP2}','CRECOM','open','{"documents":[{"documentId":"${id(42)}","versionId":"${id(52)}"}]}');
 INSERT INTO public.review_assignments(id,review_cycle_id,reviewer_auth_id,state) VALUES
  ('${A1}','${CYCLE}','${R1}','assigned'),('${A2}','${CYCLE}','${R2}','decision_recorded'),('${A3}','${CYCLE}','${R3}','assigned'),
  ('${B1}','${CYCLE2}','${R1}','assigned');
`);
const rows = async (sql, params) => (await db.query(sql, params)).rows;
const as = async (user, claims = {}) => {
  await db.query(`SELECT set_config('request.jwt.claim.sub',$1,false),set_config('request.jwt.claims',$2,false)`, [user ?? "", JSON.stringify(claims)]);
};
const request = (assignment, doc, version, reason, requestId) =>
  db.query(`SELECT public.committee_request_document_replacement($1,$2,$3,$4,$5) AS r`, [assignment, doc, version, reason, requestId]);
const REQ = id(60);

// 1. Only the assigned reviewer can request, with a reason, for the current file.
await as(OUTSIDER);
await assert.rejects(request(A1, id(40), id(50), "Blurry", REQ), /no longer available/);
await as(R1, { user_metadata: { full_name: "Reviewer One" } });
await assert.rejects(request(A1, id(40), id(50), "   ", REQ), /Describe what is wrong/);
await assert.rejects(request(A1, id(40), id(51), "Blurry", REQ), /not part of your assigned packet/);
await assert.rejects(request(A2, id(40), id(50), "Blurry", REQ), /no longer available/);
console.log("PASS only the assigned reviewer can request a replacement for a file in their packet");

// 2. The request marks the file, closes the review and resets verification.
const before = Date.now();
const created = (await request(A1, id(40), id(50), "The name on the ID is blurry.", REQ)).rows[0].r;
assert.equal(created.documentLabel, "Valid ID");
const hours = (Date.parse(created.deadlineAt) - before) / 3_600_000;
assert.ok(hours > 71.9 && hours < 72.1, `deadline ${hours}h`);
const [review] = await rows(`SELECT status,reason,reviewer_id,reviewer_name FROM public.loan_document_reviews`);
assert.equal(review.status, "needs_replacement");
assert.equal(review.reviewer_id, R1);
assert.equal(review.reviewer_name, "CRECOM reviewer");
assert.match(review.reason, /^The name on the ID is blurry\. Please upload a replacement by \w+ \d+, \d{4} at \d+:\d\d [AP]M \(Philippine time\)\. If it is not replaced by then, this application will be cancelled\.$/);
assert.deepEqual((await rows(`SELECT status FROM public.application_review_cycles WHERE id=$1`, [CYCLE]))[0], { status: "superseded" });
assert.deepEqual(Object.fromEntries((await rows(`SELECT id,state FROM public.review_assignments WHERE review_cycle_id=$1`, [CYCLE])).map(r => [r.id, r.state])),
  { [A1]: "cancelled", [A2]: "decision_recorded", [A3]: "cancelled" });
const verification = (await rows(`SELECT stage,checks,verified_state_hash FROM public.application_verifications WHERE application_id=$1`, [APP]))[0];
assert.deepEqual(verification, { stage: "needs_verification", checks: { identity: false, eligibility: false, terms: false }, verified_state_hash: null });
const memberNotice = await rows(`SELECT title,message FROM public.notifications WHERE user_id=$1`, [MEMBER_USER]);
assert.equal(memberNotice.length, 1);
assert.match(memberNotice[0].message, /Valid ID · Document replacement requested\. Reason: The name on the ID is blurry\. Please upload a replacement by/);
const reviewerNotices = await rows(`SELECT user_id,title FROM public.notifications WHERE data->>'event'='committee_replacement_requested' ORDER BY user_id`);
assert.deepEqual(reviewerNotices.map(r => r.user_id), [R2, R3]);
const saved = (await rows(`SELECT status,requested_by_name,stage,reason FROM public.document_replacement_requests`))[0];
assert.deepEqual(saved, { status: "open", requested_by_name: "Reviewer One", stage: "CRECOM", reason: "The name on the ID is blurry." });
assert.equal((await rows(`SELECT count(*)::int AS n FROM public.admin_activity_logs WHERE action_name='committee-document-replacement-requested'`))[0].n, 1);
console.log("PASS request marks the file, notifies the member and reviewers, closes the review, resets verification");

// 3. A retried request returns the same result; a reused reference is refused.
assert.equal((await request(A1, id(40), id(50), "The name on the ID is blurry.", REQ)).rows[0].r.id, created.id);
await assert.rejects(request(A1, id(40), id(50), "Different reason", REQ), /already used/);
// The review is closed, so no further requests can be made on it.
await assert.rejects(request(A1, id(41), id(51), "Pay slip cut off", id(61)), /no longer available|current review/);
console.log("PASS retries are idempotent; closed reviews accept no further requests");

// 4. Reminders after 1 and 2 days, once each.
await as(null);
const runWorker = async () => (await rows(`SELECT public.automation_process_replacement_requests(50) AS r`))[0].r;
assert.deepEqual(await runWorker(), []);
await db.exec(`UPDATE public.document_replacement_requests SET requested_at=requested_at-interval '25 hours',deadline_at=deadline_at-interval '25 hours'`);
assert.deepEqual(await runWorker(), [{ applicationId: "LA-2026-0001", result: "reminder" }]);
assert.deepEqual(await runWorker(), []);
await db.exec(`UPDATE public.document_replacement_requests SET requested_at=requested_at-interval '24 hours',deadline_at=deadline_at-interval '24 hours'`);
assert.deepEqual(await runWorker(), [{ applicationId: "LA-2026-0001", result: "last_reminder" }]);
assert.deepEqual(await runWorker(), []);
const reminders = await rows(`SELECT title,message FROM public.notifications WHERE user_id=$1 AND data->>'event'='document_replacement_reminder' ORDER BY title DESC`, [MEMBER_USER]);
assert.deepEqual(reminders.map(r => r.title), ["Reminder: document replacement needed", "Last reminder: document replacement needed"]);
assert.match(reminders[1].message, /^LA-2026-0001: Please replace your Valid ID by .* \(Philippine time\)\. If it is not replaced by then, this application will be cancelled\. Reason: The name on the ID is blurry\.$/);
const data = (await rows(`SELECT data FROM public.notifications WHERE data->>'event'='document_replacement_reminder' LIMIT 1`))[0].data;
assert.equal(data.entityType, "application"); assert.equal(data.entityKey, "LA-2026-0001");
console.log("PASS reminders after 1 and 2 days, each sent once, addressed for email delivery");

// 5. Uploading a replacement resolves the request before the deadline.
await db.exec(`INSERT INTO public.loan_document_versions(id,document_id,version) VALUES('${id(53)}','${id(40)}',2)`);
assert.deepEqual((await rows(`SELECT status,replacement_version_id FROM public.document_replacement_requests WHERE application_id=$1`, [APP]))[0], { status: "replaced", replacement_version_id: id(53) });
assert.deepEqual(await runWorker(), []);
assert.equal((await rows(`SELECT status FROM public.loan_applications WHERE id=$1`, [APP]))[0].status, "pending");
console.log("PASS a replacement upload resolves the request and keeps the application");

// 6. A status cannot be set to cancelled without an overdue request.
await assert.rejects(db.exec(`UPDATE public.loan_applications SET status='cancelled' WHERE id='${APP3}'`), /authorized committee/);
// After the deadline the application is cancelled and the member is told why.
await as(R1, { email: "r1@example.test" });
const second = (await request(B1, id(42), id(52), "Co-maker ID photo is cut off.", id(62))).rows[0].r;
assert.equal(second.documentLabel, "Co-maker Valid ID");
assert.equal((await rows(`SELECT requested_by_name FROM public.document_replacement_requests WHERE id=$1`, [second.id]))[0].requested_by_name, "r1@example.test");
await as(null);
await assert.rejects(db.exec(`UPDATE public.loan_applications SET status='cancelled' WHERE id='${APP2}'`), /authorized committee/);
await db.query(`UPDATE public.document_replacement_requests SET requested_at=requested_at-interval '73 hours',deadline_at=deadline_at-interval '73 hours' WHERE id=$1`, [second.id]);
assert.deepEqual(await runWorker(), [{ applicationId: "LA-2026-0002", result: "cancelled" }]);
assert.equal((await rows(`SELECT status FROM public.loan_applications WHERE id=$1`, [APP2]))[0].status, "cancelled");
assert.equal((await rows(`SELECT status FROM public.document_replacement_requests WHERE id=$1`, [second.id]))[0].status, "cancelled");
const cancelled = (await rows(`SELECT title,message FROM public.notifications WHERE user_id=$1 AND data->>'event'='application_cancelled'`, [MEMBER_USER]));
assert.equal(cancelled.length, 1);
assert.equal(cancelled[0].title, "Loan application cancelled");
assert.match(cancelled[0].message, /^LA-2026-0002: Your application was cancelled because the Co-maker Valid ID was not replaced within 3 days\. The replacement was requested because: Co-maker ID photo is cut off\. You may submit a new application at any time\.$/);
assert.deepEqual((await rows(`SELECT actor_id,action_name FROM public.admin_activity_logs WHERE action_name='application-cancelled-replacement-overdue'`)),
  [{ actor_id: AUTOMATION, action_name: "application-cancelled-replacement-overdue" }]);
assert.deepEqual(await runWorker(), []);
console.log("PASS applications are cancelled only after the 3-day deadline, with the reason sent to the member");

// 7. Original uploads have no version row; their packet entry has versionId null.
const APP4 = id(70), CYCLE4 = id(71), C1 = id(72), C2 = id(73), DOC4 = id(74), DOC5 = id(75);
await db.exec(`
 INSERT INTO public.loan_applications(id,application_id,member_id) VALUES('${APP4}','LA-2026-0004','${MEMBER}');
 INSERT INTO public.loan_documents(id,loan_application_id,user_id,kind) VALUES('${DOC4}','${APP4}','${MEMBER_USER}','payslip'),('${DOC5}','${APP4}','${MEMBER_USER}','validId');
 INSERT INTO public.application_verifications(application_id,stage,checks,verified_state_hash) VALUES('${APP4}','ready_for_committee','{"identity":true,"eligibility":true,"terms":true}','hash');
 INSERT INTO public.application_review_cycles(id,application_id,stage,status,packet_snapshot) VALUES
  ('${CYCLE4}','${APP4}','CRECOM','open','{"documents":[{"documentId":"${DOC4}","versionId":null},{"documentId":"${DOC5}","versionId":null}]}');
 INSERT INTO public.review_assignments(id,review_cycle_id,reviewer_auth_id,state) VALUES('${C1}','${CYCLE4}','${R1}','assigned'),('${C2}','${CYCLE4}','${R2}','assigned');
`);
await as(R1, { user_metadata: { full_name: "Reviewer One" } });
await assert.rejects(request(C1, DOC4, id(50), "Blurry", id(76)), /not part of your assigned packet/);
const original = (await request(C1, DOC4, null, "The pay slip is blurry.", id(76))).rows[0].r;
assert.equal(original.documentLabel, "Pay Slip");
assert.deepEqual((await rows(`SELECT status,version_id FROM public.loan_document_reviews WHERE document_id=$1`, [DOC4])), [{ status: "needs_replacement", version_id: null }]);
assert.deepEqual((await rows(`SELECT status,version_id FROM public.document_replacement_requests WHERE id=$1`, [original.id])), [{ status: "open", version_id: null }]);
await as(null);
// The first uploaded replacement (version 1) resolves the request.
await db.exec(`INSERT INTO public.loan_submission_agreements VALUES('${id(82)}','${APP4}','${MEMBER_USER}',true,true,'old-hash');
 INSERT INTO public.application_consent_evidence VALUES('${id(82)}','${APP4}','borrower','old-hash',NULL,NULL);`);
await db.exec(`INSERT INTO public.loan_document_versions(id,document_id,version,uploaded_by) VALUES('${id(77)}','${DOC4}',2,'${MEMBER_USER}')`);
assert.deepEqual((await rows(`SELECT status,replacement_version_id FROM public.document_replacement_requests WHERE id=$1`, [original.id])), [{ status: "replaced", replacement_version_id: id(77) }]);
// The member's confirmed consent follows the requested replacement of an original upload.
assert.equal((await rows(`SELECT packet_hash FROM public.loan_submission_agreements WHERE id=$1`, [id(82)]))[0].packet_hash, "hash-1");
assert.equal((await rows(`SELECT packet_hash FROM public.application_consent_evidence WHERE id=$1`, [id(82)]))[0].packet_hash, "hash-1");
console.log("PASS original uploads without a version can be requested, resolved by the first replacement, and keep consent");

// 8. The worker also detects a replacement of an original upload.
await db.exec(`
 UPDATE public.application_verifications SET stage='ready_for_committee' WHERE application_id='${APP4}';
 INSERT INTO public.application_review_cycles(id,application_id,stage,status,packet_snapshot) VALUES
  ('${id(78)}','${APP4}','CRECOM','open','{"documents":[{"documentId":"${DOC5}","versionId":null}]}');
 INSERT INTO public.review_assignments(id,review_cycle_id,reviewer_auth_id,state) VALUES('${id(79)}','${id(78)}','${R1}','assigned');
`);
await as(R1, { user_metadata: { full_name: "Reviewer One" } });
const originalId = (await request(id(79), DOC5, null, "The ID is expired.", id(80))).rows[0].r.id;
await as(null);
await db.exec(`ALTER TABLE public.loan_document_versions DISABLE TRIGGER resolve_document_replacement_request;
 INSERT INTO public.loan_document_versions(id,document_id,version) VALUES('${id(81)}','${DOC5}',2);
 ALTER TABLE public.loan_document_versions ENABLE TRIGGER resolve_document_replacement_request;`);
assert.deepEqual(await runWorker(), [{ applicationId: "LA-2026-0004", result: "replaced" }]);
assert.deepEqual((await rows(`SELECT status,replacement_version_id FROM public.document_replacement_requests WHERE id=$1`, [originalId])), [{ status: "replaced", replacement_version_id: id(81) }]);
assert.equal((await rows(`SELECT status FROM public.loan_applications WHERE id=$1`, [APP4]))[0].status, "pending");
console.log("PASS the worker resolves replacements of original uploads");

// 9. Reviewers may write long reasons; only a 20,000-character safety ceiling applies.
const APP5 = id(90), CYCLE5 = id(91), E1 = id(92), DOC6 = id(93);
await db.exec(`
 INSERT INTO public.loan_applications(id,application_id,member_id) VALUES('${APP5}','LA-2026-0005','${MEMBER}');
 INSERT INTO public.loan_documents(id,loan_application_id,user_id,kind) VALUES('${DOC6}','${APP5}','${MEMBER_USER}','employerCertification');
 INSERT INTO public.application_verifications(application_id,stage,checks,verified_state_hash) VALUES('${APP5}','ready_for_committee','{"identity":true,"eligibility":true,"terms":true}','hash');
 INSERT INTO public.application_review_cycles(id,application_id,stage,status,packet_snapshot) VALUES
  ('${CYCLE5}','${APP5}','CRECOM','open','{"documents":[{"documentId":"${DOC6}","versionId":null}]}');
 INSERT INTO public.review_assignments(id,review_cycle_id,reviewer_auth_id,state) VALUES('${E1}','${CYCLE5}','${R1}','assigned');
`);
await as(R1, { user_metadata: { full_name: "Reviewer One" } });
await assert.rejects(request(E1, DOC6, null, "x".repeat(20001), id(94)), /Describe what is wrong/);
const longReason = "The certificate is missing the employer's signature and date. ".repeat(80).trim();
assert.ok(longReason.length > 4000);
const long = (await request(E1, DOC6, null, longReason, id(95))).rows[0].r;
assert.equal((await rows(`SELECT reason FROM public.document_replacement_requests WHERE id=$1`, [long.id]))[0].reason, longReason);
assert.ok((await rows(`SELECT reason FROM public.loan_document_reviews WHERE document_id=$1`, [DOC6]))[0].reason.startsWith(longReason));
await as(null);
console.log("PASS long replacement reasons are accepted and saved in full");

// 10. A member can resubmit their own returned loan (20261115110000 rules, restored in 20261208110000);
// nobody else can, and a returned loan still cannot be cancelled or approved directly.
const APP6 = id(96);
await db.exec(`
 INSERT INTO public.loan_applications(id,application_id,member_id) VALUES('${APP6}','LA-2026-0006','${MEMBER}');
 ALTER TABLE public.loan_applications DISABLE TRIGGER USER;
 UPDATE public.loan_applications SET status='returned' WHERE id='${APP6}';
 ALTER TABLE public.loan_applications ENABLE TRIGGER USER;
 INSERT INTO public.application_verifications(application_id,stage,checks) VALUES('${APP6}','returned_for_requirements','{"identity":false,"eligibility":false,"terms":false}');
`);
await as(OUTSIDER);
await assert.rejects(db.exec(`UPDATE public.loan_applications SET status='pending' WHERE id='${APP6}'`), /authorized committee/);
await as(MEMBER_USER);
await assert.rejects(db.exec(`UPDATE public.loan_applications SET status='cancelled' WHERE id='${APP6}'`), /authorized committee/);
await assert.rejects(db.exec(`UPDATE public.loan_applications SET status='approved' WHERE id='${APP6}'`), /authorized committee/);
await db.exec(`UPDATE public.loan_applications SET status='pending' WHERE id='${APP6}'`);
assert.equal((await rows(`SELECT status FROM public.loan_applications WHERE id=$1`, [APP6]))[0].status, "pending");
await as(null);
console.log("PASS members can resubmit their own returned loans again");

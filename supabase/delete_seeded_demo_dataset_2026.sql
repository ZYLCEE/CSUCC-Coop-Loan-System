-- Permanently remove only the exact 60 synthetic profiles and 60 loan
-- applications inserted by supabase/seed-demo-2026.sql.
-- This does NOT match the CSUCC-2025-xxxx Auth-linked demo rows visible in
-- the Supabase screenshot. Do not use it for those rows.
--
-- Run preview_seeded_demo_cleanup_2026.sql first. This script aborts and rolls
-- back if the expected dataset is incomplete, any demo profile has a linked
-- Auth identity, another borrower links to a demo profile as co-maker, loan
-- files need Storage deletion, or protected committee decisions exist.
-- It never deletes from auth.users and explicitly protects csuccermpc@gmail.com.
-- Immutable audit/activity history is retained.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TEMP TABLE cleanup_demo_members ON COMMIT DROP AS
WITH seeded AS (
  SELECT
    n,
    md5('csucc-fictional-demo-2026-v1/member/' || n)::uuid AS member_uuid,
    'DEMO-2026-' || lpad(n::text, 4, '0') AS member_code,
    'csucc.demo.' || lpad(n::text, 4, '0') || '@example.invalid' AS email
  FROM generate_series(1, 60) AS n
)
SELECT m.id, m.user_id, m.member_id, m.email
FROM seeded s
JOIN public.members m
  ON m.id = s.member_uuid
 AND m.member_id = s.member_code
 AND lower(m.email) = lower(s.email)
 AND m.first_name LIKE 'Demo %'
 AND m.role = 'member';

CREATE TEMP TABLE cleanup_demo_applications ON COMMIT DROP AS
WITH seeded AS (
  SELECT
    n,
    md5('csucc-fictional-demo-2026-v1/member/' || n)::uuid AS member_uuid,
    md5('csucc-fictional-demo-2026-v1/application/' || n)::uuid AS loan_uuid,
    'LA-DEMO-2026-' || lpad(n::text, 4, '0') AS application_code
  FROM generate_series(1, 60) AS n
)
SELECT a.id, a.member_id, a.application_id
FROM seeded s
JOIN public.loan_applications a
  ON a.id = s.loan_uuid
 AND a.application_id = s.application_code
 AND a.member_id = s.member_uuid;

CREATE TEMP TABLE cleanup_protected_super_admin ON COMMIT DROP AS
SELECT id, email
FROM auth.users
WHERE lower(email) = 'csuccermpc@gmail.com';

DO $guard$
BEGIN
  IF (SELECT count(*) FROM cleanup_demo_members) <> 60 THEN
    RAISE EXCEPTION 'Expected exactly 60 unchanged seeded demo profiles; found %. Nothing was deleted.',
      (SELECT count(*) FROM cleanup_demo_members);
  END IF;

  IF (SELECT count(*) FROM cleanup_demo_applications) <> 60 THEN
    RAISE EXCEPTION 'Expected exactly 60 seeded demo loan applications; found %. Nothing was deleted.',
      (SELECT count(*) FROM cleanup_demo_applications);
  END IF;

  IF (SELECT count(*) FROM cleanup_protected_super_admin) < 1 THEN
    RAISE EXCEPTION 'Could not find csuccermpc@gmail.com in Auth to protect it. Nothing was deleted.';
  END IF;

  IF EXISTS (SELECT 1 FROM cleanup_demo_members WHERE user_id IS NOT NULL)
     OR EXISTS (
       SELECT 1 FROM auth.users u
       JOIN cleanup_demo_members d ON lower(u.email) = lower(d.email)
     ) THEN
    RAISE EXCEPTION 'A seeded profile now has an Auth identity. Use the verified account deletion workflow; nothing was deleted.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM cleanup_demo_members d
    WHERE lower(d.email) = 'csuccermpc@gmail.com'
  ) OR EXISTS (
    SELECT 1 FROM auth.users u
    WHERE lower(u.email) = 'csuccermpc@gmail.com'
      AND EXISTS (SELECT 1 FROM cleanup_demo_members d WHERE d.user_id = u.id)
  ) THEN
    RAISE EXCEPTION 'The protected Super Admin identity is in the cleanup target. Nothing was deleted.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.loan_applications a
    JOIN cleanup_demo_members d ON d.id = a.member_id
    WHERE NOT EXISTS (SELECT 1 FROM cleanup_demo_applications x WHERE x.id = a.id)
  ) THEN
    RAISE EXCEPTION 'A seeded profile has a non-seed loan application. Nothing was deleted.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.loan_applications a
    JOIN cleanup_demo_members d ON d.id = a.co_maker_member_id
    WHERE NOT EXISTS (SELECT 1 FROM cleanup_demo_applications x WHERE x.id = a.id)
  ) OR EXISTS (
    SELECT 1 FROM public.co_maker_requests r
    JOIN cleanup_demo_members d ON d.id = r.co_maker_member_id
    WHERE NOT EXISTS (
      SELECT 1 FROM cleanup_demo_members borrower
      WHERE borrower.id = r.borrower_member_id
    )
  ) OR EXISTS (
    SELECT 1 FROM public.application_consent_evidence e
    JOIN cleanup_demo_members d
      ON e.subject_reference IN (d.member_id, d.id::text)
    WHERE NOT EXISTS (
      SELECT 1 FROM cleanup_demo_applications a WHERE a.id = e.application_id
    )
  ) THEN
    RAISE EXCEPTION 'A non-demo loan references a demo profile as co-maker. Resolve that link first; nothing was deleted.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.loan_documents d
    JOIN cleanup_demo_applications a ON a.id = d.loan_application_id
    WHERE nullif(btrim(d.storage_path), '') IS NOT NULL
  ) OR EXISTS (
    SELECT 1 FROM public.loan_document_versions v
    JOIN public.loan_documents d ON d.id = v.document_id
    JOIN cleanup_demo_applications a ON a.id = d.loan_application_id
    WHERE nullif(btrim(v.storage_path), '') IS NOT NULL
  ) OR EXISTS (
    SELECT 1 FROM public.loan_applications a
    JOIN cleanup_demo_applications x ON x.id = a.id
    WHERE nullif(btrim(a.co_maker_id_document_path), '') IS NOT NULL
  ) OR EXISTS (
    SELECT 1 FROM public.co_maker_requests r
    JOIN cleanup_demo_members d ON d.id = r.borrower_member_id
    WHERE nullif(btrim(r.co_maker_id_document_path), '') IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Seeded loans have Storage objects. Remove them through the trusted cleanup workflow; nothing was deleted.';
  END IF;

  -- Do not bypass the immutable decision/event triggers from the SQL Editor.
  IF EXISTS (
    SELECT 1 FROM public.individual_review_decisions d
    JOIN public.review_assignments ra ON ra.id = d.assignment_id
    JOIN public.application_review_cycles c ON c.id = ra.review_cycle_id
    JOIN cleanup_demo_applications a ON a.id = c.application_id
  ) OR EXISTS (
    SELECT 1 FROM public.committee_review_events e
    JOIN cleanup_demo_applications a ON a.id = e.application_id
  ) OR EXISTS (
    SELECT 1 FROM public.application_final_decisions f
    JOIN cleanup_demo_applications a ON a.id = f.application_id
  ) THEN
    RAISE EXCEPTION 'Seeded loans have protected committee history. Use the trusted cleanup workflow; nothing was deleted.';
  END IF;
END;
$guard$;

-- Delete member-to-document links before removing the target member rows.
DELETE FROM public.shared_document_recipients r
USING cleanup_demo_members d
WHERE r.member_id = d.id;

-- Remove application-scoped committee/workflow records in FK order.
DELETE FROM public.committee_notification_links l
USING public.review_assignments ra, public.application_review_cycles c,
      cleanup_demo_applications a
WHERE l.assignment_id = ra.id
  AND ra.review_cycle_id = c.id
  AND c.application_id = a.id;

DELETE FROM public.individual_review_decisions d
USING public.review_assignments ra, public.application_review_cycles c,
      cleanup_demo_applications a
WHERE d.assignment_id = ra.id
  AND ra.review_cycle_id = c.id
  AND c.application_id = a.id;

DELETE FROM public.committee_review_events e
USING cleanup_demo_applications a
WHERE e.application_id = a.id;

DELETE FROM public.application_final_decisions f
USING cleanup_demo_applications a
WHERE f.application_id = a.id;

DELETE FROM public.review_assignments ra
USING public.application_review_cycles c, cleanup_demo_applications a
WHERE ra.review_cycle_id = c.id
  AND c.application_id = a.id;

DELETE FROM public.application_review_cycles c
USING cleanup_demo_applications a
WHERE c.application_id = a.id;

DELETE FROM public.portal_action_requests r
USING cleanup_demo_applications a
WHERE r.application_id = a.id;

DELETE FROM public.portal_rejection_requests r
USING cleanup_demo_applications a
WHERE r.application_id = a.id;

DELETE FROM public.application_email_outbox e
USING cleanup_demo_applications a
WHERE e.application_id = a.id;

DELETE FROM public.application_workflow_events e
USING cleanup_demo_applications a
WHERE e.application_id = a.id;

DELETE FROM public.application_consent_evidence e
USING cleanup_demo_applications a
WHERE e.application_id = a.id;

DELETE FROM public.application_verifications v
USING cleanup_demo_applications a
WHERE v.application_id = a.id;

DELETE FROM public.loan_submission_agreements s
USING cleanup_demo_applications a
WHERE s.application_id = a.id;

DELETE FROM public.co_maker_requests r
USING cleanup_demo_members d
WHERE r.borrower_member_id = d.id;

-- Payments, savings, and document metadata use the schema's declared cascades.
DELETE FROM public.loan_applications a
USING cleanup_demo_applications d
WHERE a.id = d.id;

DELETE FROM public.members m
USING cleanup_demo_members d
WHERE m.id = d.id;

-- Last-minute verification inside the transaction; any mismatch rolls back.
DO $verify$
BEGIN
  IF EXISTS (
    SELECT 1 FROM cleanup_demo_members d
    JOIN public.members m ON m.id = d.id
  ) OR EXISTS (
    SELECT 1 FROM cleanup_demo_applications d
    JOIN public.loan_applications a ON a.id = d.id
  ) THEN
    RAISE EXCEPTION 'Seeded demo rows remain after cleanup. Transaction rolled back.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM cleanup_protected_super_admin p
    LEFT JOIN auth.users u ON u.id = p.id
    WHERE u.id IS NULL OR lower(u.email) <> 'csuccermpc@gmail.com'
  ) THEN
    RAISE EXCEPTION 'Protected Super Admin check failed. Transaction rolled back.';
  END IF;
END;
$verify$;

COMMIT;

-- The SQL Editor should report the transaction as successful. This is a final
-- read-only check for only the seeded demo marker pattern.
SELECT
  (SELECT count(*) FROM public.members
   WHERE member_id LIKE 'DEMO-2026-%'
     AND email ~* '^csucc\.demo\.[0-9]{4}@example\.invalid$') AS remaining_seeded_demo_profiles,
  (SELECT count(*) FROM public.loan_applications
   WHERE application_id LIKE 'LA-DEMO-2026-%') AS remaining_seeded_demo_loans,
  (SELECT count(*) FROM auth.users
   WHERE lower(email) = 'csuccermpc@gmail.com') AS protected_super_admin_auth_rows;

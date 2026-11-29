-- Permanently delete the synthetic CSUCC-2025 demo member accounts identified
-- by csucc.demo.NNNN@example.invalid (NNNN = 0001..0060).
--
-- Run preview_existing_demo_accounts.sql first. This transaction accepts 1..60
-- matching rows because the supplied inventory omitted demo email 0036. It
-- aborts if any matched account has loans, external co-maker links, stored loan
-- files, a missing/non-member Auth identity, or a mismatched member number.
-- It never targets or deletes csuccermpc@gmail.com. It uses the guarded account
-- purge RPC and rolls back completely if the Auth deletion is restricted.

BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '60s';

CREATE TEMP TABLE cleanup_demo_members ON COMMIT DROP AS
SELECT
  m.id AS member_row_id,
  m.user_id,
  m.member_id,
  lower(m.email) AS email
FROM public.members m
WHERE m.first_name ILIKE 'Demo %'
  AND lower(m.email) ~ '^csucc\.demo\.(00[0-5][0-9]|0060)@example\.invalid$'
  AND substring(lower(m.email) FROM 'csucc\.demo\.([0-9]{4})@')::integer BETWEEN 1 AND 60
  AND m.role = 'member';

DO $guard$
BEGIN
  IF (SELECT count(*) FROM cleanup_demo_members) NOT BETWEEN 1 AND 60 THEN
    RAISE EXCEPTION 'Expected 1..60 exact synthetic demo profiles; found %. Nothing was deleted.',
      (SELECT count(*) FROM cleanup_demo_members);
  END IF;

  IF EXISTS (
    SELECT 1 FROM cleanup_demo_members d
    WHERE d.user_id IS NULL
       OR d.email = 'csuccermpc@gmail.com'
       OR right(d.member_id, 4)::integer < 69
       OR right(d.member_id, 4)::integer > 128
       OR right(d.member_id, 4)::integer <>
          substring(d.email FROM 'csucc\.demo\.([0-9]{4})@')::integer + 68
       OR NOT EXISTS (
          SELECT 1 FROM auth.users u
          WHERE u.id = d.user_id
            AND lower(u.email) = d.email
            AND coalesce(u.raw_app_meta_data->>'role', 'member') = 'member'
       )
  ) THEN
    RAISE EXCEPTION 'A target profile has a missing/mismatched Auth member, unexpected ID, or protected email. Nothing was deleted.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.loan_applications a
    JOIN cleanup_demo_members d ON a.member_id = d.member_row_id
  ) OR EXISTS (
    SELECT 1 FROM public.savings_accounts s
    JOIN cleanup_demo_members d ON s.member_id = d.member_row_id
  ) THEN
    RAISE EXCEPTION 'A target account has loan or savings data. Review and clean it through the authorized account deletion flow; nothing was deleted.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.loan_applications a
    JOIN cleanup_demo_members d ON a.co_maker_member_id = d.member_row_id
    WHERE a.member_id <> d.member_row_id
  ) OR EXISTS (
    SELECT 1 FROM public.co_maker_requests r
    JOIN cleanup_demo_members d ON r.co_maker_member_id = d.member_row_id
    WHERE r.borrower_member_id <> d.member_row_id
  ) THEN
    RAISE EXCEPTION 'A target is linked as another member''s co-maker. Nothing was deleted.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.loan_documents ld
    JOIN public.loan_applications a ON a.id = ld.loan_application_id
    JOIN cleanup_demo_members d ON a.member_id = d.member_row_id
    WHERE nullif(btrim(ld.storage_path), '') IS NOT NULL
  ) OR EXISTS (
    SELECT 1 FROM public.loan_document_versions v
    JOIN public.loan_documents ld ON ld.id = v.document_id
    JOIN public.loan_applications a ON a.id = ld.loan_application_id
    JOIN cleanup_demo_members d ON a.member_id = d.member_row_id
    WHERE nullif(btrim(v.storage_path), '') IS NOT NULL
  ) OR EXISTS (
    SELECT 1 FROM public.loan_applications a
    JOIN cleanup_demo_members d ON a.member_id = d.member_row_id
    WHERE nullif(btrim(a.co_maker_id_document_path), '') IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'A target has loan files in Storage. Remove them through the authorized account deletion flow; nothing was deleted.';
  END IF;
END;
$guard$;

-- The purge RPC preserves the application's required deletion order and
-- protected workflow handling. The role claim is set only in this transaction
-- so its immutable-history exception can be used when applicable.
SELECT set_config('request.jwt.claim.role', 'service_role', true);

DO $purge$
DECLARE
  target record;
  purge_result jsonb;
BEGIN
  FOR target IN SELECT member_id FROM cleanup_demo_members ORDER BY member_id LOOP
    purge_result := public.purge_member_account_data(target.member_id);
    IF coalesce(jsonb_array_length(purge_result->'storage_paths'), 0) <> 0 THEN
      RAISE EXCEPTION 'Unexpected Storage paths found for %. Transaction rolled back.', target.member_id;
    END IF;
  END LOOP;

  DELETE FROM auth.users u
  USING cleanup_demo_members d
  WHERE u.id = d.user_id
    AND lower(u.email) = d.email
    AND lower(u.email) <> 'csuccermpc@gmail.com';

  IF EXISTS (
    SELECT 1 FROM auth.users u
    JOIN cleanup_demo_members d ON u.id = d.user_id
  ) OR EXISTS (
    SELECT 1 FROM public.members m
    JOIN cleanup_demo_members d ON m.id = d.member_row_id
  ) THEN
    RAISE EXCEPTION 'Some target records remain. Transaction rolled back.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM auth.users WHERE lower(email) = 'csuccermpc@gmail.com'
  ) THEN
    RAISE EXCEPTION 'Protected Super Admin was not found after cleanup. Transaction rolled back.';
  END IF;
END;
$purge$;

COMMIT;

-- Expected: transaction succeeds and the demo members/Auth users are deleted.
-- Verify afterward by rerunning preview_existing_demo_accounts.sql.

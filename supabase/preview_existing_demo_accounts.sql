-- READ ONLY inventory for the demo accounts shown in the Supabase screenshot.
-- It does not modify members, Auth users, loans, payments, or storage.
-- Matches only generated csucc.demo.NNNN@example.invalid member identities.
SELECT
  m.member_id,
  m.id AS member_row_id,
  m.user_id,
  m.first_name,
  m.last_name,
  m.email,
  coalesce(
    u.raw_app_meta_data ->> 'role',
    u.raw_user_meta_data ->> 'role',
    'no linked Auth account'
  ) AS account_role,
  m.status,
  m.membership_type,
  coalesce(loans.loan_count, 0) AS borrower_loan_count,
  coalesce(loans.payment_count, 0) AS payment_count,
  coalesce(loans.loan_document_count, 0) AS loan_document_count,
  coalesce(savings.savings_count, 0) AS savings_account_count,
  coalesce(external_links.external_comaker_loan_count, 0) AS external_comaker_loan_count,
  coalesce(external_links.external_comaker_request_count, 0) AS external_comaker_request_count
FROM public.members m
LEFT JOIN auth.users u ON u.id = m.user_id
LEFT JOIN LATERAL (
  SELECT
    count(DISTINCT a.id)::integer AS loan_count,
    count(DISTINCT p.id)::integer AS payment_count,
    count(DISTINCT d.id)::integer AS loan_document_count
  FROM public.loan_applications a
  LEFT JOIN public.loan_payments p ON p.loan_application_id = a.id
  LEFT JOIN public.loan_documents d ON d.loan_application_id = a.id
  WHERE a.member_id = m.id
) loans ON true
LEFT JOIN LATERAL (
  SELECT count(*)::integer AS savings_count
  FROM public.savings_accounts s
  WHERE s.member_id = m.id
) savings ON true
LEFT JOIN LATERAL (
  SELECT
    (SELECT count(*)::integer
     FROM public.loan_applications a
     WHERE a.co_maker_member_id = m.id AND a.member_id <> m.id)
      AS external_comaker_loan_count,
    (SELECT count(*)::integer
     FROM public.co_maker_requests r
     WHERE r.co_maker_member_id = m.id AND r.borrower_member_id <> m.id)
      AS external_comaker_request_count
) external_links ON true
WHERE m.first_name ILIKE 'Demo %'
  AND m.email ~* '^csucc\.demo\.[0-9]{4}@example\.invalid$'
ORDER BY m.member_id;

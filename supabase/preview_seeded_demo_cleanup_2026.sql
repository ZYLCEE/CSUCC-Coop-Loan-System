-- READ ONLY preview of the exact 60-row dataset inserted by seed-demo-2026.sql.
-- This excludes all other example.invalid users and every non-seed account,
-- including csuccermpc@gmail.com.
WITH seeded AS (
  SELECT
    n,
    md5('csucc-fictional-demo-2026-v1/member/' || n)::uuid AS member_uuid,
    md5('csucc-fictional-demo-2026-v1/application/' || n)::uuid AS loan_uuid,
    'DEMO-2026-' || lpad(n::text, 4, '0') AS member_code,
    'LA-DEMO-2026-' || lpad(n::text, 4, '0') AS application_code,
    'csucc.demo.' || lpad(n::text, 4, '0') || '@example.invalid' AS email
  FROM generate_series(1, 60) AS n
)
SELECT
  s.member_code,
  s.email,
  m.first_name,
  m.last_name,
  m.user_id,
  u.email AS linked_auth_email,
  s.application_code,
  (a.id IS NOT NULL) AS seeded_loan_exists,
  (SELECT count(*) FROM public.loan_applications other
   WHERE other.member_id = m.id) AS all_loans_for_profile
FROM seeded s
LEFT JOIN public.members m
  ON m.id = s.member_uuid
 AND m.member_id = s.member_code
 AND lower(m.email) = lower(s.email)
LEFT JOIN auth.users u ON u.id = m.user_id
LEFT JOIN public.loan_applications a
  ON a.id = s.loan_uuid
 AND a.application_id = s.application_code
 AND a.member_id = m.id
ORDER BY s.n;

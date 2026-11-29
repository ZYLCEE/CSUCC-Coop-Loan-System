-- The API's compatibility path calls this RPC with the signed-in staff JWT.
-- The function keeps its own loans.release authorization check, so restoring
-- EXECUTE for authenticated users does not bypass the release permission.
BEGIN;

GRANT EXECUTE ON FUNCTION public.release_approved_loan(text,uuid,date,text,numeric,text)
  TO authenticated;

NOTIFY pgrst,'reload schema';
COMMIT;

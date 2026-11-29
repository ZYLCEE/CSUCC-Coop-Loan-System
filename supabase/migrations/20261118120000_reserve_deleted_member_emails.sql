BEGIN;

CREATE TABLE IF NOT EXISTS public.deleted_member_email_reservations(
 email text PRIMARY KEY,
 deleted_member_id text NOT NULL,
 reserved_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE public.deleted_member_email_reservations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.deleted_member_email_reservations FROM PUBLIC,anon,authenticated;
GRANT ALL ON public.deleted_member_email_reservations TO service_role;

CREATE OR REPLACE FUNCTION public.admin_member_email_available(p_email text,p_actor_id uuid)
RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE normalized text:=lower(btrim(p_email));
BEGIN
 IF p_actor_id IS DISTINCT FROM auth.uid() OR NOT public.document_staff_access()
    OR (SELECT user_record.raw_app_meta_data->>'role' FROM auth.users user_record WHERE user_record.id=auth.uid()) IS DISTINCT FROM 'super_admin' THEN
  RAISE EXCEPTION 'Super Admin access is required to check member email availability.' USING ERRCODE='42501';
 END IF;
 IF normalized='' OR length(normalized)>100 OR normalized !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$' THEN
  RAISE EXCEPTION 'Enter a valid email address.' USING ERRCODE='22023';
 END IF;
 RETURN NOT EXISTS(SELECT 1 FROM auth.users user_record WHERE lower(user_record.email)=normalized)
  AND NOT EXISTS(SELECT 1 FROM public.members member_record WHERE lower(member_record.email)=normalized)
  AND NOT EXISTS(SELECT 1 FROM public.deleted_member_email_reservations reservation WHERE reservation.email=normalized);
END;
$$;
REVOKE ALL ON FUNCTION public.admin_member_email_available(text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_member_email_available(text,uuid) TO authenticated,service_role;

NOTIFY pgrst,'reload schema';
COMMIT;

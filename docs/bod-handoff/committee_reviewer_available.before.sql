CREATE OR REPLACE FUNCTION public.committee_reviewer_available(p_membership uuid, p_application uuid, p_stage text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM public.staff_memberships m JOIN auth.users u ON u.id=m.auth_user_id
  JOIN public.loan_applications a ON a.id=p_application JOIN public.members borrower ON borrower.id=a.member_id
  WHERE m.id=p_membership AND m.role=CASE WHEN p_stage='CRECOM' THEN 'crecom_member' ELSE 'bod_member' END
  AND m.active AND m.starts_at<=now() AND (m.ends_at IS NULL OR m.ends_at>now()) AND m.setup_completed_at IS NOT NULL
  AND u.raw_app_meta_data->>'role'=m.role AND coalesce(u.raw_app_meta_data->>'account_status','active')='active'
  AND u.email_confirmed_at IS NOT NULL AND (u.banned_until IS NULL OR u.banned_until<=now())
  AND (m.role='crecom_member' OR (m.committee_seat='chairperson' AND public.committee_bod_enabled()))
  AND m.auth_user_id IS DISTINCT FROM borrower.user_id
  AND NOT EXISTS(SELECT 1 FROM public.members b WHERE b.user_id=u.id)
  AND NOT EXISTS(SELECT 1 FROM public.members cm WHERE cm.id::text=to_jsonb(a)->>'co_maker_member_id' AND cm.user_id=u.id));
$function$

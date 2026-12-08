-- Restore Reset Password and Delete on Committee Accounts.
-- 20261116200000 replaced committee_accounts() with the ID-number listing and
-- dropped the account-actions layer from 20261112060000. That layer reports
-- accountActionsVersion (which enables Reset Password and Delete in the UI),
-- shows Blocked / Recovery Pending, and hides deleted committee accounts.
-- The ID-number listing becomes the base again; the layer is put back on top.
BEGIN;

CREATE OR REPLACE FUNCTION public.committee_accounts_before_account_actions()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE rows jsonb;
BEGIN
 IF NOT public.document_staff_access('committee.accounts.manage') THEN RAISE EXCEPTION 'Committee account management permission is required.' USING ERRCODE='42501'; END IF;
 SELECT coalesce(jsonb_agg(row ORDER BY row->>'email'),'[]') INTO rows FROM (
  SELECT jsonb_build_object('id',m.id,'requestId',m.invitation_request_id,'accountNumber',m.account_number,'userId',u.id,'name',coalesce(nullif(u.raw_user_meta_data->>'full_name',''),u.email),
   'email',u.email,'role',m.role,'committeeSeat',m.committee_seat,'committeeMemberNumber',m.member_number,'title',m.title,'startsAt',m.starts_at,'endsAt',m.ends_at,'active',m.active,'revision',m.revision,'setupCompletedAt',m.setup_completed_at,
   'status',CASE WHEN NOT m.active THEN 'inactive' WHEN m.ends_at<=now() THEN 'expired' WHEN m.role='bod_member' AND NOT public.committee_bod_enabled() THEN 'policy_disabled' WHEN m.setup_completed_at IS NULL THEN 'invited' WHEN m.starts_at>now() THEN 'scheduled' ELSE 'active' END,
   'lastSignInAt',u.last_sign_in_at,'assignedCount',(SELECT count(*) FROM public.review_assignments a JOIN public.application_review_cycles c ON c.id=a.review_cycle_id WHERE a.membership_id=m.id AND c.status='open' AND a.state IN ('assigned','awaiting_clarification')),
   'lastInviteAt',m.last_invite_at,'error',null) AS row FROM public.staff_memberships m JOIN auth.users u ON u.id=m.auth_user_id
  UNION ALL
  SELECT jsonb_build_object('id',r.id,'requestId',r.id,'accountNumber',r.account_number,'creationMode',coalesce(r.payload->>'provisioningMode','invite'),'userId',r.auth_user_id,'name',r.payload->>'name','email',r.email,'role',r.payload->>'role','committeeSeat',r.payload->>'committeeSeat','committeeMemberNumber',(r.payload->>'committeeMemberNumber')::smallint,'title',r.payload->>'title',
   'startsAt',r.payload->>'startsAt','endsAt',r.payload->>'endsAt','active',false,'revision',0,'setupCompletedAt',null,
   'status',CASE WHEN r.state='failed' THEN 'failed' ELSE 'provisioning' END,'lastSignInAt',null,'assignedCount',0,'lastInviteAt',r.created_at,'error',r.error)
   FROM public.committee_account_requests r WHERE r.kind='invite' AND r.state<>'complete'
 ) records;
 RETURN jsonb_build_object('accounts',rows,'bodEnabled',public.committee_bod_enabled());
END;
$function$;

REVOKE ALL ON FUNCTION public.committee_accounts_before_account_actions() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.committee_accounts() RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE output jsonb;rows jsonb;
BEGIN
 output:=public.committee_accounts_before_account_actions();
 SELECT coalesce(jsonb_agg(a.value||CASE WHEN m.account_action_id IS NOT NULL THEN jsonb_build_object('status','recovery_pending','name',c.account_name,'email',c.email) WHEN m.id IS NOT NULL AND NOT m.active THEN jsonb_build_object('status','blocked') ELSE '{}'::jsonb END ORDER BY a.value->>'email'),'[]')
 INTO rows FROM jsonb_array_elements(output->'accounts') a LEFT JOIN public.staff_memberships m ON m.id=(a.value->>'id')::uuid
 LEFT JOIN public.committee_credential_actions c ON c.id=m.account_action_id WHERE m.account_deleted_at IS NULL;
 RETURN output||jsonb_build_object('accounts',rows,'accountActionsVersion',1);
END;
$$;
REVOKE ALL ON FUNCTION public.committee_accounts() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.committee_accounts() TO authenticated;

-- 20261116235000 also replaced committee_account_action() and dropped the
-- Reset Password / Delete steps ("Unknown committee account operation.").
-- Its version becomes the base again, and the credential steps are put back
-- on top. Super Admin access stays required, as in 20261116235000.
CREATE OR REPLACE FUNCTION public.committee_account_action_before_credentials(p_actor_id uuid, p_operation text, p_args jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE previous_subject text := current_setting('request.jwt.claim.sub', true); result jsonb;
BEGIN
  IF p_actor_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM auth.users WHERE id = p_actor_id AND raw_app_meta_data->>'role' = 'super_admin'
  ) THEN RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE = '42501'; END IF;
  PERFORM set_config('request.jwt.claim.sub', p_actor_id::text, true);
  IF p_operation = 'committee_reserve_invite' THEN
    result := public.committee_reserve_invite((p_args->>'p_request_id')::uuid, (p_args->>'p_attempt_id')::uuid, p_args->'p_payload');
  ELSIF p_operation = 'committee_finish_invite' THEN
    result := public.committee_finish_invite((p_args->>'p_request_id')::uuid, (p_args->>'p_attempt_id')::uuid,
      (p_args->>'p_user_id')::uuid, p_args->>'p_expected_account_number');
  ELSIF p_operation = 'committee_request_failed' THEN
    PERFORM public.committee_request_failed((p_args->>'p_request_id')::uuid, (p_args->>'p_attempt_id')::uuid, p_args->>'p_message');
    result := '{}';
  ELSIF p_operation = 'committee_change_membership' THEN
    result := public.committee_change_membership((p_args->>'p_id')::uuid, (p_args->>'p_revision')::integer,
      p_args->>'p_action', p_args->'p_payload', (p_args->>'p_request_id')::uuid);
  ELSIF p_operation = 'committee_begin_link' THEN
    result := public.committee_begin_link((p_args->>'p_id')::uuid, (p_args->>'p_revision')::integer,
      (p_args->>'p_request_id')::uuid, (p_args->>'p_attempt_id')::uuid);
  ELSIF p_operation = 'committee_finish_link' THEN
    result := public.committee_finish_link((p_args->>'p_request_id')::uuid, (p_args->>'p_attempt_id')::uuid);
  ELSE RAISE EXCEPTION 'Unknown committee account operation.';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', coalesce(previous_subject, ''), true);
  RETURN result;
EXCEPTION WHEN OTHERS THEN
  PERFORM set_config('request.jwt.claim.sub', coalesce(previous_subject, ''), true);
  RAISE;
END;
$function$;

CREATE OR REPLACE FUNCTION public.committee_account_action(p_actor_id uuid,p_operation text,p_args jsonb)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE previous_subject text:=current_setting('request.jwt.claim.sub',true);output jsonb;
BEGIN
 IF p_operation NOT IN ('committee_begin_credential_action','committee_finish_credential_action','committee_fail_credential_action') THEN
  RETURN public.committee_account_action_before_credentials(p_actor_id,p_operation,p_args);
 END IF;
 IF p_actor_id IS NULL OR NOT EXISTS(SELECT 1 FROM auth.users WHERE id=p_actor_id AND raw_app_meta_data->>'role'='super_admin') THEN
  RAISE EXCEPTION 'Super Admin access is required.' USING ERRCODE='42501';
 END IF;
 PERFORM set_config('request.jwt.claim.sub',p_actor_id::text,true);
 IF p_operation='committee_begin_credential_action' THEN
  output:=public.committee_begin_credential_action((p_args->>'p_id')::uuid,(p_args->>'p_revision')::integer,p_args->>'p_operation',(p_args->>'p_request_id')::uuid,(p_args->>'p_attempt_id')::uuid,p_args->>'p_fingerprint',p_args->>'p_reason');
 ELSIF p_operation='committee_finish_credential_action' THEN output:=public.committee_finish_credential_action((p_args->>'p_request_id')::uuid,(p_args->>'p_attempt_id')::uuid);
 ELSE output:=public.committee_fail_credential_action((p_args->>'p_request_id')::uuid,(p_args->>'p_attempt_id')::uuid);
 END IF;
 PERFORM set_config('request.jwt.claim.sub',coalesce(previous_subject,''),true);RETURN output;
EXCEPTION WHEN OTHERS THEN
 PERFORM set_config('request.jwt.claim.sub',coalesce(previous_subject,''),true);RAISE;
END;
$$;
REVOKE ALL ON FUNCTION public.committee_account_action_before_credentials(uuid,text,jsonb) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.committee_account_action(uuid,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.committee_account_action(uuid,text,jsonb) TO service_role;

NOTIFY pgrst, 'reload schema';
COMMIT;

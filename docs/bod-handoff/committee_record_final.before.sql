CREATE OR REPLACE FUNCTION public.committee_record_final(p_application uuid, p_decision text, p_mode text, p_reason text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE a public.loan_applications%ROWTYPE; c public.application_review_cycles%ROWTYPE; b public.application_review_cycles%ROWTYPE;
 r public.committee_policy_rules%ROWTYPE; p public.approval_workflow_policies%ROWTYPE; recommendation text; recipient uuid; chosen_cycles uuid[];
BEGIN
 SELECT * INTO STRICT a FROM public.loan_applications WHERE id=p_application FOR UPDATE;
 IF a.status NOT IN ('pending','under review') OR EXISTS(SELECT 1 FROM public.application_final_decisions WHERE application_id=a.id) THEN RAISE EXCEPTION 'This application already has a final decision.' USING ERRCODE='40001'; END IF;
 SELECT * INTO STRICT c FROM public.application_review_cycles WHERE application_id=a.id AND stage='CRECOM' AND status<>'superseded' ORDER BY cycle_no DESC LIMIT 1;
 SELECT * INTO STRICT r FROM public.committee_policy_rules WHERE policy_id=c.policy_id;
 SELECT * INTO STRICT p FROM public.approval_workflow_policies WHERE id=c.policy_id AND status='approved';
 IF c.status<>'completed' OR c.outcome IS NULL OR NOT public.committee_packet_is_current(c.id) THEN RAISE EXCEPTION 'Complete a current CRECOM review before the final decision.'; END IF;
 IF NOT c.bod_required OR p.config->>'bodMode' IS DISTINCT FROM 'required' OR r.signatory_layout<>'manual_form_v1' OR NOT public.committee_signatories_complete(c.id) THEN RAISE EXCEPTION 'Complete the required two CRECOM member and one CRECOM chairperson confirmations first.'; END IF;
 recommendation:=c.outcome;chosen_cycles:=ARRAY[c.id];
 IF c.bod_required THEN
  SELECT * INTO b FROM public.application_review_cycles WHERE application_id=a.id AND cycle_no=c.cycle_no AND stage='BOD' AND status='completed';
  IF b.id IS NULL OR NOT public.committee_signatories_complete(b.id) OR b.outcome IS NULL OR NOT public.committee_packet_is_current(b.id) THEN RAISE EXCEPTION 'Complete the required current BOD review first.'; END IF;
  chosen_cycles:=array_append(chosen_cycles,b.id);
  IF b.outcome='reject' THEN recommendation:='reject'; END IF;
 END IF;
 IF p_mode IS DISTINCT FROM r.final_mode OR p_decision IS NULL OR p_decision NOT IN ('approve','reject') OR length(btrim(coalesce(p_reason,''))) NOT BETWEEN 1 AND 2000 THEN RAISE EXCEPTION 'Choose the authorized final decision and enter its reason.'; END IF;
 IF NOT public.document_staff_access() OR (SELECT raw_app_meta_data->>'role' FROM auth.users WHERE id=auth.uid())<>'super_admin' OR p_mode<>'super_admin' THEN RAISE EXCEPTION 'Super Admin final authority is required.' USING ERRCODE='42501'; END IF;
 IF p_decision='approve' AND recommendation='reject' THEN RAISE EXCEPTION 'A failed required panel approval cannot be overridden.'; END IF;
 INSERT INTO public.application_final_decisions(application_id,policy_id,decision,mode,reason,state_hash,cycle_ids,actor_id,actor_name)
 VALUES(a.id,c.policy_id,p_decision,p_mode,btrim(p_reason),c.packet_snapshot->>'stateHash',chosen_cycles,auth.uid(),public.document_actor_label());
 UPDATE public.loan_applications SET status=CASE WHEN p_decision='approve' THEN 'approved' ELSE 'rejected' END,
 date_approved=CASE WHEN p_decision='approve' THEN (clock_timestamp() AT TIME ZONE 'Asia/Manila')::date ELSE date_approved END WHERE id=a.id;
 SELECT user_id INTO recipient FROM public.members WHERE id=a.member_id;
 IF recipient IS NOT NULL THEN INSERT INTO public.notifications(user_id,title,message,type,read)
  VALUES(recipient,'Application decision recorded',a.application_id||': Your application was '||CASE WHEN p_decision='approve' THEN 'approved. Please contact the cooperative for release arrangements.' ELSE 'rejected after review. Please contact the cooperative for details.' END,'info',false); END IF;
 INSERT INTO public.admin_activity_logs(actor_id,action_name,target_id,result,details)
 VALUES(auth.uid(),'application-final-'||p_decision,a.application_id,'success',jsonb_build_object('policyId',c.policy_id,'cycles',chosen_cycles,'mode',p_mode,'reason',p_reason));
END;
$function$

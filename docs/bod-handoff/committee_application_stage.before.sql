CREATE OR REPLACE FUNCTION public.committee_application_stage(p_application uuid)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c public.application_review_cycles%ROWTYPE; d public.application_final_decisions%ROWTYPE;
BEGIN
 SELECT * INTO d FROM public.application_final_decisions WHERE application_id=p_application;
 IF FOUND THEN RETURN CASE WHEN d.decision='approve' THEN 'final_approved' ELSE 'final_rejected' END; END IF;
 SELECT * INTO c FROM public.application_review_cycles WHERE application_id=p_application AND status<>'superseded' ORDER BY cycle_no DESC,CASE WHEN stage='BOD' THEN 0 ELSE 1 END LIMIT 1;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF NOT public.committee_packet_is_current(c.id) THEN RETURN 'review_stale'; END IF;
 IF c.status='open' THEN
  IF EXISTS(SELECT 1 FROM public.review_assignments WHERE review_cycle_id=c.id AND state IN ('awaiting_clarification','recused')) THEN RETURN 'review_attention'; END IF;
  RETURN CASE WHEN c.stage='CRECOM' THEN 'crecom_review' ELSE 'bod_review' END;
 END IF;
 IF c.stage='CRECOM' AND c.bod_required THEN RETURN 'ready_for_bod'; END IF;
 RETURN 'ready_for_final';
END;
$function$

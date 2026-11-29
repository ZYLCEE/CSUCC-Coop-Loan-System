BEGIN;

CREATE TABLE IF NOT EXISTS public.committee_document_comments(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 assignment_id uuid NOT NULL REFERENCES public.review_assignments(id),
 request_id uuid NOT NULL,
 document_id uuid NOT NULL,
 version_id uuid,
 reviewer_auth_id uuid NOT NULL REFERENCES auth.users(id),
 reviewer_name text NOT NULL CHECK(length(reviewer_name) BETWEEN 1 AND 160),
 comment text NOT NULL CHECK(length(comment) BETWEEN 1 AND 2000),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(assignment_id,request_id)
);
ALTER TABLE public.committee_document_comments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.committee_document_comments FROM PUBLIC,anon,authenticated;
GRANT ALL ON public.committee_document_comments TO service_role;

CREATE OR REPLACE FUNCTION public.committee_document_comment_action(
 p_assignment_id uuid,p_document_id uuid DEFAULT NULL,p_version_id uuid DEFAULT NULL,
 p_comment text DEFAULT NULL,p_request_id uuid DEFAULT NULL
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE assignment public.review_assignments%ROWTYPE; cycle public.application_review_cycles%ROWTYPE;
 existing public.committee_document_comments%ROWTYPE; clean_comment text;
BEGIN
 IF NOT public.committee_assignment_eligible(p_assignment_id) THEN
  RAISE EXCEPTION 'Access is no longer available for this assigned case.' USING ERRCODE='42501';
 END IF;
 SELECT * INTO STRICT assignment FROM public.review_assignments WHERE id=p_assignment_id;
 SELECT * INTO STRICT cycle FROM public.application_review_cycles WHERE id=assignment.review_cycle_id;
 IF p_comment IS NOT NULL THEN
  clean_comment:=btrim(p_comment);
  IF p_document_id IS NULL OR p_request_id IS NULL OR clean_comment='' OR length(clean_comment)>2000 THEN
   RAISE EXCEPTION 'Enter a comment of up to 2,000 characters for an assigned document.' USING ERRCODE='22023';
  END IF;
  IF cycle.status<>'open' OR assignment.state NOT IN ('assigned','awaiting_clarification') OR NOT public.committee_packet_is_current(cycle.id) THEN
   RAISE EXCEPTION 'Comments can only be added to the current, open review packet.' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(cycle.packet_snapshot->'documents','[]'::jsonb)) item
    WHERE item->>'documentId'=p_document_id::text AND (item->>'versionId') IS NOT DISTINCT FROM p_version_id::text) THEN
   RAISE EXCEPTION 'This document version is not part of your assigned packet.' USING ERRCODE='42501';
  END IF;
  INSERT INTO public.committee_document_comments(assignment_id,request_id,document_id,version_id,reviewer_auth_id,reviewer_name,comment)
  VALUES(p_assignment_id,p_request_id,p_document_id,p_version_id,auth.uid(),
   left(coalesce(nullif(auth.jwt()->'user_metadata'->>'full_name',''),nullif(auth.jwt()->>'email',''),'Committee reviewer'),160),clean_comment)
  ON CONFLICT(assignment_id,request_id) DO NOTHING;
  SELECT * INTO STRICT existing FROM public.committee_document_comments WHERE assignment_id=p_assignment_id AND request_id=p_request_id;
  IF existing.document_id<>p_document_id OR existing.version_id IS DISTINCT FROM p_version_id OR existing.reviewer_auth_id<>auth.uid() OR existing.comment<>clean_comment THEN
   RAISE EXCEPTION 'This save request was already used for another comment. Refresh and retry.' USING ERRCODE='23505';
  END IF;
 END IF;
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',comment_row.id,'documentId',comment_row.document_id,
   'versionId',comment_row.version_id,'comment',comment_row.comment,'reviewer',comment_row.reviewer_name,'createdAt',comment_row.created_at) ORDER BY comment_row.created_at,comment_row.id)
  FROM public.committee_document_comments comment_row
  WHERE EXISTS(SELECT 1 FROM public.review_assignments other WHERE other.id=comment_row.assignment_id AND other.review_cycle_id=cycle.id AND other.state NOT IN ('cancelled','reassigned'))
   AND EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(cycle.packet_snapshot->'documents','[]'::jsonb)) item
    WHERE item->>'documentId'=comment_row.document_id::text AND (item->>'versionId') IS NOT DISTINCT FROM comment_row.version_id::text)),'[]'::jsonb);
END;
$$;
REVOKE ALL ON FUNCTION public.committee_document_comment_action(uuid,uuid,uuid,text,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.committee_document_comment_action(uuid,uuid,uuid,text,uuid) TO authenticated,service_role;

COMMIT;

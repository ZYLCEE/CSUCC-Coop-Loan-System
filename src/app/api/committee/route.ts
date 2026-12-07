import {createClient} from "@supabase/supabase-js";
import {committeeFailure,committeeReply,checkCommitteeError,committeeSession,CommitteeError,validCommitteeUuid,readCommitteeBody,committeeServiceClient} from "@/lib/committeeServer";
import {getCommitteeRole} from "@/lib/committee";
import {validatePasswordChange} from "@/lib/profileModel";
import {updateCommitteeAuthUser} from "@/lib/committeeAuthUpdate";
import {withCommitteeApprovalProgress} from "@/lib/committeeProgressServer";

export async function GET(request:Request){
 try{
  const {session,user}=await committeeSession(request),params=new URL(request.url).searchParams,operation=params.get("operation")??"workspace";
  if(operation==="access"){
   const result=await session.rpc("portal_session_access");checkCommitteeError(result.error);return committeeReply(result.data);
  }
  if(!getCommitteeRole(user))throw new CommitteeError("Active committee membership is required.",403);
  if(operation==="workspace"){
   const result=await session.rpc("committee_workspace");checkCommitteeError(result.error);
   return committeeReply({...result.data,assignments:await withCommitteeApprovalProgress(committeeServiceClient(request),result.data.assignments)});
  }
  if(operation==="inbox"){
   const result=await session.rpc("committee_inbox");checkCommitteeError(result.error);return committeeReply(result.data);
  }
  const id=params.get("assignmentId");if(!validCommitteeUuid(id))throw new CommitteeError("Choose an assigned application.");
  if(operation==="packet"){
   const result=await session.rpc("committee_review_packet",{p_assignment_id:id});checkCommitteeError(result.error);
   const comments=await session.rpc("committee_document_comment_action",{p_assignment_id:id,p_document_id:null,p_version_id:null,p_comment:null});checkCommitteeError(comments.error);
   const [assignment]=await withCommitteeApprovalProgress(committeeServiceClient(request),[result.data.assignment]);
   // Replacement reasons are shown under each document. Only the documents in
   // this reviewer's eligible packet are read; the table may not exist yet.
   const documentIds=((result.data.documents??[]) as {documentId:string}[]).map(item=>item.documentId).filter(validCommitteeUuid);
   const requests=documentIds.length?await committeeServiceClient(request).from("document_replacement_requests").select("id,document_id,reason,requested_by_name,stage,requested_at,deadline_at,status").in("document_id",documentIds).order("requested_at",{ascending:false}):{data:[],error:null};
   const replacementRequests=requests.error?[]:(requests.data??[]).map(item=>({id:item.id,documentId:item.document_id,reason:item.reason,requestedBy:item.requested_by_name,stage:item.stage,requestedAt:item.requested_at,deadlineAt:item.deadline_at,status:item.status}));
   // Regular Members need no co-maker, so reviewers must know the member type.
   const memberNumber=typeof result.data.summary?.memberNumber==="string"?result.data.summary.memberNumber:"";
   const member=memberNumber?await committeeServiceClient(request).from("members").select("membership_type").eq("member_id",memberNumber).maybeSingle():{data:null};
   const typeKey=String(member.data?.membership_type??"").trim().toLowerCase().replace(/\s+/g," ");
   const membershipType=["regular","regular member"].includes(typeKey)?"regular":["associate","associate member"].includes(typeKey)?"associate":null;
   const verification=await session.rpc("committee_review_staff_checks",{p_assignment_id:id});
   const missingVerificationRpc=["PGRST202","42883"].includes(verification.error?.code??"")&&/committee_review_staff_checks/i.test(verification.error?.message??"");
   if(verification.error&&!missingVerificationRpc)checkCommitteeError(verification.error);
   return committeeReply({...result.data,documentComments:comments.data,replacementRequests,membershipType,assignment,staffChecks:missingVerificationRpc?{verified:false,checks:null,updateRequired:true}:verification.data,...(assignment.stage==="BOD"?{crecomConfirmations:assignment.crecomConfirmations??[],canRespond:result.data.canRespond===true&&assignment.crecomConfirmations?.length===3}:{})});
  }
  if(operation==="evidence"){
   const kind=params.get("kind");if(!kind||!(["borrower","co_maker","witness"] as const).includes(kind as "borrower"|"co_maker"|"witness"))throw new CommitteeError("Choose a valid evidence type.");
   const result=await session.rpc("committee_review_evidence",{p_assignment_id:id,p_kind:kind});
   if(["PGRST202","42883"].includes(result.error?.code??"")&&/committee_review_evidence/i.test(result.error?.message??""))throw new CommitteeError("The database update for committee consent and witness evidence has not been applied. Apply supabase/migrations/20261117220000_committee_packet_evidence_and_checks.sql, then retry.",503);
   checkCommitteeError(result.error);return committeeReply(result.data);
  }
  if(operation==="file"){
   const documentId=params.get("documentId"),versionId=params.get("versionId");
   if(!validCommitteeUuid(documentId) || versionId!==null && !validCommitteeUuid(versionId))throw new CommitteeError("Choose a valid assigned file version.");
   const result=await session.rpc("committee_document_location",{p_assignment_id:id,p_document_id:documentId,p_version_id:versionId});checkCommitteeError(result.error);
   const link=await session.storage.from("loan-documents").createSignedUrl(result.data.path,300);
   if(link.error || !link.data?.signedUrl)throw new CommitteeError("The assigned file could not be opened. Refresh and retry.",503);
   return committeeReply({url:link.data.signedUrl,name:result.data.name,contentType:result.data.contentType,expiresAt:new Date(Date.now()+300000).toISOString()});
  }
  throw new CommitteeError("Unknown committee request.");
 }catch(error){return committeeFailure(error);}
}
export async function POST(request:Request){
 try{
  const body=await readCommitteeBody(request),context=await committeeSession(request),{session,user,url,key,options,token}=context;
  if(!getCommitteeRole(user))throw new CommitteeError("Committee membership is required.",403);
  const access=await session.rpc("portal_session_access");checkCommitteeError(access.error);
  if(body.operation==="setup"){
   if(access.data?.setupRequired!==true && access.data?.allowed!==true)throw new CommitteeError("This invitation or membership is no longer available.",403);
   if(typeof body.password!=="string" || typeof body.confirm!=="string" || body.password!==body.confirm || !/^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[^A-Za-z0-9]).{8,128}$/.test(body.password))throw new CommitteeError("Enter matching passwords of 8–128 characters with uppercase, lowercase, a number and a symbol.");
   if(access.data.setupRequired!==true){
    const claims=await session.auth.getClaims(token);
    const amr=claims.data?.claims.amr as {method?:string;timestamp?:number}[]|undefined;
    if(!amr?.some(item=>["otp","recovery","invite","magiclink"].includes(item.method??"") && Number(item.timestamp)>=Date.now()/1000-900))throw new CommitteeError("Open a recent setup/reset email link or use Change Password in your profile.",403);
   }
   await updateCommitteeAuthUser(context,{password:body.password});
   const result=await committeeServiceClient(request).rpc("committee_complete_setup",{p_user_id:user.id});checkCommitteeError(result.error);
   const current=await session.rpc("portal_session_access");checkCommitteeError(current.error);return committeeReply(current.data);
  }
  if(access.data?.allowed!==true)throw new CommitteeError("Active committee membership is no longer available.",403);
  if(body.operation==="read"){
   if(body.id!==null && body.id!==undefined && !validCommitteeUuid(body.id))throw new CommitteeError("Choose a valid notification.");
   const result=await session.rpc("committee_inbox",{p_read_id:body.id??null,p_all:body.all===true});checkCommitteeError(result.error);return committeeReply(result.data);
  }
  if(body.operation==="document_comment"){
   if(!validCommitteeUuid(body.assignmentId)||!validCommitteeUuid(body.documentId)||body.versionId!==null&&body.versionId!==undefined&&!validCommitteeUuid(body.versionId))throw new CommitteeError("Choose a valid document in this assigned packet.");
   const comment=typeof body.comment==="string"?body.comment.trim():"";
   if(!comment||comment.length>2000)throw new CommitteeError("Enter a comment of up to 2,000 characters.");
   if(!validCommitteeUuid(body.requestId))throw new CommitteeError("Refresh and retry saving this comment.");
   const result=await session.rpc("committee_document_comment_action",{p_assignment_id:body.assignmentId,p_document_id:body.documentId,p_version_id:body.versionId??null,p_comment:comment,p_request_id:body.requestId});checkCommitteeError(result.error);
   return committeeReply({comments:result.data});
  }
  if(body.operation==="request_replacement"){
   if(!validCommitteeUuid(body.assignmentId)||!validCommitteeUuid(body.documentId)||body.versionId!==null&&body.versionId!==undefined&&!validCommitteeUuid(body.versionId))throw new CommitteeError("Choose a valid document in this assigned packet.");
   const reason=typeof body.reason==="string"?body.reason.trim():"";
   // No visible limit for reviewers; 20,000 characters is only a safety ceiling.
   if(!reason)throw new CommitteeError("Describe what is wrong with the document.");
   if(reason.length>20000)throw new CommitteeError("This reason is too long to send. Please shorten it.");
   if(!validCommitteeUuid(body.requestId))throw new CommitteeError("Refresh and retry this request.");
   const result=await session.rpc("committee_request_document_replacement",{p_assignment_id:body.assignmentId,p_document_id:body.documentId,p_version_id:body.versionId??null,p_reason:reason,p_request_id:body.requestId});checkCommitteeError(result.error);
   return committeeReply(result.data);
  }
  if(body.operation==="profile"){
   const name=typeof body.name==="string"?body.name.trim():"",phone=typeof body.phone==="string"?body.phone.trim():"";
   if(!name || name.length>160 || /[\u0000-\u001f\u007f]/.test(name) || phone.length>30 || phone && (!/^[+\d\s().-]+$/.test(phone) || phone.replace(/\D/g,"").length<7 || phone.replace(/\D/g,"").length>15))throw new CommitteeError("Enter a valid full name and contact number.");
   await updateCommitteeAuthUser(context,{data:{full_name:name,phone}});
   const audit=await session.rpc("committee_self_activity",{p_action:"profile"});
   return committeeReply({success:true,warning:audit.error?"Profile updated, but its activity record is unavailable.":null});
  }
  if(body.operation==="password"){
   const passwords=validatePasswordChange(body.payload);
   if(!user.email)throw new CommitteeError("Your sign-in email is unavailable.");
   const verifier=createClient(url,key,options),verified=await verifier.auth.signInWithPassword({email:user.email,password:passwords.current});
   try{
    if(verified.error || verified.data.user?.id!==user.id)throw new CommitteeError("Your current password could not be verified.",401);
    const current=await session.rpc("portal_session_access");checkCommitteeError(current.error);
    if(current.data?.allowed!==true)throw new CommitteeError("Committee access is no longer available.",403);
    const changed=await verifier.auth.updateUser({password:passwords.next,current_password:passwords.current});
    if(changed.error)throw new CommitteeError("The new password could not be saved. Check its requirements and retry.");
   }finally{if(verified.data.session)await verifier.auth.signOut({scope:"local"}).catch(()=>{});}
   const audit=await session.rpc("committee_self_activity",{p_action:"password"});
   return committeeReply({success:true,warning:audit.error?"Password updated, but its activity record is unavailable.":null});
  }
  throw new CommitteeError("Unknown committee action.");
 }catch(error){return committeeFailure(error);}
}

"use client";
import {useRouter} from "next/navigation";
import {useCallback,useEffect,useId,useRef,useState,type ReactNode} from "react";
import {Building2,Check,ChevronDown,CircleCheck,Eye,FileText,FileWarning,House,IdCard,MessageSquareText,ReceiptText,UserRoundX,UsersRound,X,type LucideIcon} from "lucide-react";
import {useCommitteeAuth} from "./CommitteeAuthProvider";
import {useCommitteeServices} from "./CommitteeServices";
import {getPortalPrefix,signatoryPositionLabel} from "@/lib/committee";
import type {ReviewerPacket as Packet} from "@/lib/committeeReview";
import {getLoanTypeLabel} from "@/lib/loanTypeLabel";
import {committeeMoney,committeeDate} from "@/lib/committeePresentation";
import type {ConsentEvidenceRecord} from "@/lib/applicationWorkflow";
import {committeeDecisionLabel,committeeApprovalLabel,crecomConfirmationProgress} from "@/lib/committeeReviewPresentation";
import {watchAdminNotifications} from "@/lib/adminNotifications";
import {Button} from "@/components/ui/Button";
import {Card} from "@/components/ui/Card";
import {DataTable} from "@/components/ui/DataTable";
import {Badge} from "@/components/ui/StatusBadge";
import {EmptyState,LoadingState} from "@/components/ui/Feedback";
import {ActionDialog} from "@/components/ui/ActionDialog";
import {actionButtonStyles} from "@/components/shared/actionButtonStyles";
import ReviewerResponseDialog,{type ReviewerAction} from "./ReviewerResponseDialog";
import ReplacementRequestDialog,{type ReplacementResult} from "./ReplacementRequestDialog";

const tabs=[{id:"details",label:"Loan Details"},{id:"requirements",label:"Requirements"},{id:"approvals",label:"Committee Approvals"},{id:"decision",label:"My Decision"}] as const;
export type ReviewTab=typeof tabs[number]["id"];
// How each requirement is shown to reviewers, in the order they are listed.
const documentTypes:Record<string,{label:string;description:string;icon:LucideIcon;tone:string}>={
 validId:{label:"Valid ID",description:"Borrower's government-issued identification",icon:IdCard,tone:"bg-status-info-surface text-status-info"},
 payslip:{label:"Pay Slip",description:"Borrower's latest proof of salary",icon:ReceiptText,tone:"bg-status-success-surface text-status-success"},
 employerCertification:{label:"Employer Certification",description:"Certificate of employment from the borrower's employer",icon:Building2,tone:"bg-status-warning-surface text-status-warning"},
 collateral:{label:"Collateral Document",description:"Proof of the property offered as collateral",icon:House,tone:"bg-[#ccfbf1] text-[#115e59]"},
 coMakerId:{label:"Co-maker Valid ID",description:"Co-maker's government-issued identification",icon:UsersRound,tone:"bg-[#f3e8ff] text-[#6b21a8]"},
};
const documentAliases:Record<string,string>={valid_id:"validId",paySlip:"payslip",collateralDocument:"collateral",co_maker_id:"coMakerId"};
const documentOrder=Object.keys(documentTypes);
function documentType(kind:string){
 const known=documentTypes[documentAliases[kind]??kind];
 if(known)return known;
 const label=kind.replaceAll("_"," ").replace(/([a-z])([A-Z])/g,"$1 $2").replace(/^./,letter=>letter.toUpperCase());
 return {label,description:"Supporting document",icon:FileText,tone:"bg-status-neutral-surface text-status-neutral"};
}
const documentRank=(kind:string)=>{const index=documentOrder.indexOf(documentAliases[kind]??kind);return index<0?documentOrder.length:index;};
const fileType=(name:string)=>/.([a-z0-9]{2,5})$/i.exec(name)?.[1].toUpperCase();
const evidenceTypes=[{kind:"borrower",label:"Borrower consent",pattern:/Borrower consent:\s*(\d+)/i,status:"Accepted"},{kind:"co_maker",label:"Co-maker consent (Associate Members)",pattern:/co-maker consent:\s*(\d+)/i,status:"Approved"},{kind:"witness",label:"Witness names",pattern:/witness attestations:\s*(\d+)/i,status:"Names Recorded"}] as const;
function evidenceCount(summary:string,pattern:RegExp){const match=pattern.exec(summary);return match?Number(match[1]):0;}
export default function CommitteePacket({assignmentId,onClose,initialTab="details",onUpdated,readOnly=false}:{assignmentId:string;onClose?:()=>void;initialTab?:ReviewTab;onUpdated?:()=>Promise<void>;readOnly?:boolean}){
 const {committeeRequest}=useCommitteeServices(),{role,portalPrefix,user,prototype}=useCommitteeAuth(),router=useRouter(),id=useId();
 const [packet,setPacket]=useState<Packet|null>(null),[error,setError]=useState(""),[loading,setLoading]=useState(true),[file,setFile]=useState<Packet["documents"][number]|null>(null);
 const [action,setAction]=useState<ReviewerAction|null>(null),[notice,setNotice]=useState(""),[tab,setTab]=useState<ReviewTab>(initialTab),[more,setMore]=useState(false),[evidenceKind,setEvidenceKind]=useState<"borrower"|"co_maker"|"witness"|null>(null);
 const [replacing,setReplacing]=useState<Packet["documents"][number]|null>(null),[requested,setRequested]=useState<ReplacementResult|null>(null);
 const mounted=useRef(false),sequence=useRef(0);
 const load=useCallback(async()=>{const current=++sequence.current;try{const value=await committeeRequest<Packet>(new URLSearchParams({operation:"packet",assignmentId}).toString());if(mounted.current&&current===sequence.current){setPacket(value);setError("");}}catch(error){if(mounted.current&&current===sequence.current){setPacket(null);setError(error instanceof Error?error.message:"The assigned application could not be opened.");}}finally{if(mounted.current&&current===sequence.current)setLoading(false);}},[assignmentId,committeeRequest]);
 useEffect(()=>{mounted.current=true;const initial=window.setTimeout(()=>void load(),0);return()=>{mounted.current=false;window.clearTimeout(initial);};},[load]);
 useEffect(()=>{
  // Keep the review current without replacing the version being confirmed in a child dialog.
  if(file||action||replacing||requested)return;
  const refresh=()=>{if(document.visibilityState!=="hidden")void load();};
  const unwatch=prototype?()=>{}:watchAdminNotifications(user.id,refresh),timer=window.setInterval(refresh,30000);
  window.addEventListener("focus",refresh);document.addEventListener("visibilitychange",refresh);
  return()=>{unwatch();window.clearInterval(timer);window.removeEventListener("focus",refresh);document.removeEventListener("visibilitychange",refresh);};
 },[file,action,replacing,requested,load,prototype,user.id]);
 const close=()=>onClose?onClose():router.replace((portalPrefix??getPortalPrefix(role))+"/assignments");
 const ownDecision=packet?.myDecision;
 const crecomConfirmations=packet?.assignment.crecomConfirmations??packet?.crecomConfirmations;
 const crecom=crecomConfirmationProgress(crecomConfirmations),prerequisitesReady=packet?.assignment.stage!=="BOD"||crecom.complete;
 const reviewOpen=packet?.cycleStatus==="open"&&["assigned","awaiting_clarification"].includes(packet.assignment.state)&&!ownDecision;
 return <>
 <ActionDialog title={readOnly?"Loan Application Details":"Review Loan Application"} subtitle={packet?packet.assignment.applicant+" · "+packet.assignment.applicationId:undefined} onClose={close} busy={!!file||!!action} className={readOnly?"max-w-5xl max-h-[calc(100dvh-3rem)] [&_.ui-dialog-body]:!p-3":"max-w-5xl !max-h-[calc(100dvh-4rem)] [&_.ui-dialog-header]:!px-5 [&_.ui-dialog-header]:!py-3 [&_.ui-dialog-body]:!p-4 [&_.ui-dialog-footer]:!px-5 [&_.ui-dialog-footer]:!py-3"} overlayClassName="z-[120]" footer={<><Button disabled={!!file||!!action} onClick={async()=>{if(requested)await onUpdated?.();close();}}>Close</Button>{!readOnly&&packet&&!requested&&tab!=="decision"&&<Button variant="primary" disabled={loading} onClick={()=>setTab("decision")}>{ownDecision?"View My Decision":"Make a Decision"}</Button>}</>}>
  {requested?<div role="status" className="flex items-start gap-3 rounded-lg bg-status-success-surface p-4 text-support"><CircleCheck className="mt-0.5 size-5 shrink-0 text-status-success" aria-hidden="true"/><div className="space-y-1"><p className="font-semibold">Replacement requested: {requested.documentLabel}</p><p>The member was notified and has until {committeeDate(requested.deadlineAt)} (Philippine time) to upload a replacement. They will be reminded after 1 and 2 days.</p><p>This review is now closed. When the replacement passes the automatic check, the application will be assigned for a fresh review. If it is not replaced in time, the application is cancelled automatically.</p></div></div>:error?<div className="space-y-3"><p role="alert" className="text-support text-status-danger">{error}</p><Button onClick={()=>{setLoading(true);void load();}}>Retry</Button></div>:loading?<LoadingState label="Loading assigned application…"/>:packet&&<div className={readOnly?"space-y-2":"space-y-3"}>
   <div className={`flex flex-wrap items-center justify-between gap-2 rounded-lg bg-surface-muted text-support ${readOnly?"p-2":"px-3 py-2"}`}><span className="font-semibold">{packet.assignment.stage} Review · {committeeDecisionLabel({...packet.assignment,myDecision:ownDecision?.decision==="approve"||ownDecision?.decision==="reject"?ownDecision.decision:packet.assignment.myDecision})}</span><span>{committeeApprovalLabel(packet.assignment)}</span></div>
   {packet.stale&&<p role="alert" className="rounded-lg bg-status-warning-surface p-3 text-support text-status-warning">The application or requirements changed. Decisions are paused until staff verify the updated application and assign it for review.</p>}
   {notice&&<p role="status" className="text-support text-status-success">{notice}</p>}
   {!readOnly&&<div role="tablist" aria-label="Application review sections" className="flex gap-1 overflow-x-auto border-b border-portal-border" onKeyDown={event=>{const index=tabs.findIndex(item=>item.id===tab);let next=index;if(event.key==="ArrowRight")next=(index+1)%tabs.length;else if(event.key==="ArrowLeft")next=(index+tabs.length-1)%tabs.length;else if(event.key==="Home")next=0;else if(event.key==="End")next=tabs.length-1;else return;event.preventDefault();setTab(tabs[next].id);document.getElementById(id+"-tab-"+tabs[next].id)?.focus();}}>{tabs.map(item=><button key={item.id} type="button" role="tab" id={id+"-tab-"+item.id} aria-selected={tab===item.id} aria-controls={id+"-panel-"+item.id} tabIndex={tab===item.id?0:-1} className={"shrink-0 border-b-2 px-3 py-2 text-support font-semibold "+(tab===item.id?"border-coop-dashboard-green text-coop-dashboard-green":"border-transparent text-portal-secondary")} onClick={()=>setTab(item.id)}>{item.label}</button>)}</div>}
   <section role={readOnly?undefined:"tabpanel"} id={readOnly?undefined:id+"-panel-"+tab} aria-labelledby={readOnly?undefined:id+"-tab-"+tab} tabIndex={readOnly?undefined:0} className={`${readOnly?"min-h-0 space-y-2":"min-h-52 space-y-3"} outline-none`}>
    {(tab==="details"||readOnly)&&<>
     {!readOnly&&packet.assignment.stage==="BOD"&&<div className="flex flex-wrap items-center justify-between gap-2 rounded-lg bg-surface-muted p-3 text-support"><span>{crecom.complete?"CRECOM approved: 3 of 3":"CRECOM approvals must be confirmed before a BOD decision."}</span><Button size="compact" onClick={()=>setTab("approvals")}>View CRECOM Approvals</Button></div>}
     <dl className={`grid gap-x-6 text-support sm:grid-cols-2 lg:grid-cols-3 ${readOnly?"gap-y-2":"gap-y-4"}`}>{[
      ["Borrower",packet.assignment.applicant],["Member ID",packet.assignment.memberNumber],["Loan Type",getLoanTypeLabel(packet.assignment.loanType)],["Loan Amount",committeeMoney(packet.assignment.amount)],["Loan Term",packet.summary.tenureMonths?String(packet.summary.tenureMonths)+" months":"Not recorded"],["My Approval Position",signatoryPositionLabel(packet.assignment.signatoryRole,packet.assignment.committeeMemberNumber)],["Assigned On",committeeDate(packet.assignment.assignedAt)],...(packet.assignment.dueAt?[["Review Due",committeeDate(packet.assignment.dueAt)]]:[])
     ].map(([label,value])=><div key={label}><dt className="text-caption text-portal-secondary">{label}</dt><dd className="mt-1 break-words font-medium">{value||"Not recorded"}</dd></div>)}</dl>
     {typeof packet.summary.purpose==="string"&&<div className={`border-t border-portal-border ${readOnly?"pt-2":"pt-3"}`}><h3 className="text-support font-semibold">Loan Purpose</h3><p className="mt-1 whitespace-pre-wrap break-words text-support">{packet.summary.purpose}</p></div>}
    </>}
    {(tab==="requirements"||readOnly)&&<>
     <Card padded={false}><div className="flex items-center justify-between gap-2 border-b border-portal-border px-3 py-1.5"><h3 className="text-support font-semibold">Required Documents</h3>{packet.documents.length>0&&<span className="text-caption text-portal-secondary">{packet.documents.length} {packet.documents.length===1?"document":"documents"}</span>}</div>{packet.documents.length?<ul className="divide-y divide-portal-border">{[...packet.documents].sort((a,b)=>documentRank(a.kind)-documentRank(b.kind)).map(document=>{const type=documentType(document.kind),Icon=type.icon,extension=fileType(document.name);return <li key={document.documentId+":"+document.versionId} className="px-3 py-2">
      <DocumentRow comments={(packet.documentComments??[]).filter(item=>item.documentId===document.documentId&&item.versionId===document.versionId)} requests={(packet.replacementRequests??[]).filter(item=>item.documentId===document.documentId)}
       heading={<div className="flex min-w-0 flex-1 items-center gap-2.5">
        <span className={`grid size-8 shrink-0 place-items-center rounded-md ${type.tone}`}><Icon className="size-4" aria-hidden="true"/></span>
        <div className="min-w-0">
         <p className="flex flex-wrap items-baseline gap-x-2"><span className="text-support font-semibold text-portal-primary">{type.label}</span><span className="hidden text-caption text-portal-secondary md:inline">{type.description}</span>{readOnly&&<Badge tone="success">Verified</Badge>}</p>
         <p className="flex min-w-0 items-center gap-1 text-caption text-portal-muted"><span className="sr-only">File: </span><span className="truncate" title={document.name}>{document.name}</span>{extension&&<span className="shrink-0 rounded bg-surface-muted px-1 text-[10px] font-semibold leading-4">{extension}</span>}</p>
        </div>
       </div>}
       action={<>{reviewOpen&&!readOnly&&<Button size="compact" variant="ghost" className="!h-8 !px-2 !text-status-danger" aria-label={"Request replacement of "+type.label} onClick={()=>setReplacing(document)}><FileWarning className="size-4" aria-hidden="true"/>Replace</Button>}<Button size="compact" className="!h-8 !px-2.5" aria-label={"View "+type.label} onClick={()=>setFile(document)}><Eye className="size-4" aria-hidden="true"/>View</Button></>}/>
     </li>;})}</ul>:<EmptyState title="No assigned documents." description="Only documents assigned to your review can be opened."/>}</Card>
     <Card padded={false}><div className="flex flex-wrap items-center justify-between gap-2 border-b border-portal-border px-3 py-2 text-support font-semibold"><h3>Consent & witness evidence</h3><Badge tone={packet.stale||evidenceTypes.some(item=>!(item.kind==="co_maker"&&packet.membershipType==="regular")&&evidenceCount(packet.consentSummary,item.pattern)===0)?"warning":"success"}>{packet.stale?"Packet needs re-verification":evidenceTypes.some(item=>!(item.kind==="co_maker"&&packet.membershipType==="regular")&&evidenceCount(packet.consentSummary,item.pattern)===0)?"Evidence incomplete":"Complete"}</Badge></div><div className="overflow-x-auto"><table className="w-full min-w-[600px] text-left text-support"><thead className="bg-surface-muted text-caption text-portal-secondary"><tr><th className="px-2 py-1">Evidence</th><th className="px-2 py-1">Status</th><th className="px-2 py-1">Recorded</th><th className="px-2 py-1 text-right"><span className="sr-only">Action</span></th></tr></thead><tbody className="divide-y divide-portal-border">{evidenceTypes.map(item=>{const count=evidenceCount(packet.consentSummary,item.pattern),notNeeded=item.kind==="co_maker"&&packet.membershipType==="regular"&&count===0;return <tr key={item.kind}><td className="px-2 py-1.5 font-medium">{notNeeded?"Co-maker consent (not needed for Regular Members)":item.label}</td><td className="px-2 py-1.5"><Badge tone={notNeeded?"neutral":count>0?"success":"warning"}>{notNeeded?"Not required":count>0?item.status:"Not recorded"}</Badge></td><td className="px-2 py-1.5 text-portal-secondary">{count}</td><td className="px-2 py-1.5 text-right"><Button size="compact" variant="ghost" disabled={count===0} onClick={()=>setEvidenceKind(item.kind)}>View evidence</Button></td></tr>;})}</tbody></table></div></Card>
     {readOnly&&<div className="space-y-1"><div className="flex flex-wrap items-center gap-2"><h3 className="text-support font-semibold">Admin verification checklist</h3><Badge tone={packet.staffChecks?.verified?"success":"warning"}>{packet.staffChecks?.verified?"Verified by admin":packet.staffChecks?.updateRequired?"Database update required":"Verification unavailable"}</Badge></div><fieldset disabled className="grid grid-cols-1 gap-1 sm:grid-cols-3" aria-label="Admin verification checklist"><label className="flex items-center gap-2 rounded-lg bg-surface-muted px-2 py-1.5 text-support"><input type="checkbox" checked={packet.staffChecks?.verified===true&&packet.staffChecks.checks?.identity===true} readOnly/>Identity checked</label><label className="flex items-center gap-2 rounded-lg bg-surface-muted px-2 py-1.5 text-support"><input type="checkbox" checked={packet.staffChecks?.verified===true&&packet.staffChecks.checks?.eligibility===true} readOnly/>Eligibility & affordability checked</label><label className="flex items-center gap-2 rounded-lg bg-surface-muted px-2 py-1.5 text-support"><input type="checkbox" checked={packet.staffChecks?.verified===true&&packet.staffChecks.checks?.terms===true} readOnly/>Loan terms checked</label></fieldset>{!packet.staffChecks?.verified&&<p role="status" className="text-caption text-status-warning">{packet.staffChecks?.updateRequired?"Apply the committee evidence database migration to load the saved admin checklist and consent or witness records.":"Admin verification details are unavailable for this assigned packet. Ask staff to verify it before proceeding."}</p>}</div>}
     {readOnly&&<VerificationAudit staffChecks={packet.staffChecks}/>}
     {packet.findings&&<Card padded={false}><div className={readOnly?"p-3":"ui-card-padding"}><h3 className="mb-1 text-support font-semibold">Staff Verification Notes</h3><p className="whitespace-pre-wrap break-words text-support text-portal-secondary">{packet.findings}</p></div></Card>}
    </>}
    {!readOnly&&tab==="approvals"&&<>
     {role==="bod_member"&&crecomConfirmations?.length?<Card padded={false}><h3 className="border-b border-portal-border px-4 py-3 text-support font-semibold">CRECOM Approvals - {crecom.approved} of 3 approved</h3><DataTable density="compact" label="CRECOM approvals" className="min-w-[620px]"><thead><tr><th className="text-left">Reviewer / Position</th><th className="text-left">Decision</th><th className="text-left">Decision Date · Philippine Time</th></tr></thead><tbody>{crecomConfirmations.map((item,index)=><tr key={index}><td>{item.reviewer}<p className="mt-1 text-caption text-portal-secondary">{signatoryPositionLabel(item.signatoryRole,item.committeeMemberNumber)}</p></td><td>{item.decision==="approve"?"Approved":"Rejected"}</td><td>{committeeDate(item.createdAt)}</td></tr>)}</tbody></DataTable></Card>:null}
     <Card padded={false}><h3 className="border-b border-portal-border px-4 py-3 text-support font-semibold">{packet.assignment.stage} Approval Progress</h3>{packet.assignment.approvalProgress?<DataTable density="compact" label="Committee approval progress" className="min-w-[620px]"><thead><tr><th className="text-left">Reviewer / Position</th><th className="text-left">Decision</th><th className="text-left">Decision Date · Philippine Time</th></tr></thead><tbody>{packet.assignment.approvalProgress.reviewers.map(item=><tr key={item.id}><td>{item.reviewer||"Awaiting reviewer decision"}<p className="mt-1 text-caption text-portal-secondary">{signatoryPositionLabel(item.position,item.memberNumber)}</p></td><td>{committeeDecisionLabel({state:item.state,myDecision:item.decision})}</td><td>{item.decidedAt?committeeDate(item.decidedAt):"—"}</td></tr>)}</tbody></DataTable>:<p className="p-4 text-support text-portal-secondary">Approval progress is unavailable. Refresh to retry.</p>}</Card>
     <p className="text-caption text-portal-secondary">{packet.assignment.stage==="CRECOM"?"All three CRECOM reviewers must approve before BOD review.":"The BOD Chairperson must approve before the Super Admin makes the final decision."}</p>
    </>}
    {!readOnly&&tab==="decision"&&<>
     {!prerequisitesReady&&!ownDecision&&<p role="alert" className="rounded-lg bg-status-warning-surface p-3 text-support text-status-warning">BOD approval is paused until all three CRECOM approvals for this application are available. Refresh the application or ask staff to check its BOD assignment.</p>}
     {ownDecision?<Card><h3 className="mb-2 text-support font-semibold">My Recorded Decision</h3><p className="text-support font-semibold">{ownDecision.decision==="approve"?"Approved":"Rejected"} · {ownDecision.reviewer}</p><p className="mt-1 text-support">{committeeDate(ownDecision.createdAt)}</p>{ownDecision.signatoryRole&&<p className="mt-1 text-caption text-portal-secondary">{signatoryPositionLabel(ownDecision.signatoryRole,ownDecision.committeeMemberNumber)}</p>}{ownDecision.reason&&<div className="mt-3 rounded-lg bg-surface-muted p-3"><p className="text-caption font-semibold text-portal-secondary">{ownDecision.decision==="approve"?"Comment about documents or application":"Reason recorded"}</p><p className="mt-1 whitespace-pre-wrap break-words text-support">{ownDecision.reason}</p></div>}<p className="mt-3 break-all text-caption text-portal-secondary">Reference: {ownDecision.id}{ownDecision.method==="account_password"?" · Confirmed with account password":""}</p><p className="mt-2 text-caption text-portal-secondary">Your confirmed decision cannot be edited.</p></Card>:reviewOpen?<Card><h3 className="mb-2 text-support font-semibold">Submit My Decision</h3><p className="mb-4 text-support text-portal-secondary">Review the loan details and requirements before confirming your decision with your account password.</p><div className="flex flex-wrap gap-2"><Button variant="primary" className="shadow-sm" disabled={!packet.canRespond||!prerequisitesReady} onClick={()=>setAction("approve")}><Check className="h-4 w-4" aria-hidden="true"/>Approve Application</Button><Button variant="destructive" className="!bg-status-danger !text-white shadow-sm hover:!bg-[#7f1d1d]" disabled={!packet.canRespond||!prerequisitesReady} onClick={()=>setAction("reject")}><X className="h-4 w-4" aria-hidden="true"/>Reject Application</Button><Button variant="outline" className="!border-portal-border-control !text-portal-primary shadow-sm hover:!bg-surface-muted" aria-expanded={more} onClick={()=>setMore(value=>!value)}><ChevronDown className={`h-4 w-4 transition-transform ${more?"rotate-180":""}`} aria-hidden="true"/>More options</Button></div>{more&&<div className="mt-3 flex flex-wrap gap-2 border-t border-portal-border pt-3"><Button variant="outline" className="!border-status-info !bg-status-info !text-white shadow-sm hover:!bg-[#1e3a8a]" disabled={!packet.canRespond||!prerequisitesReady} onClick={()=>setAction("clarify")}><MessageSquareText className="h-4 w-4" aria-hidden="true"/>Request Clarification</Button><Button variant="outline" className="!border-status-neutral !bg-status-neutral !text-white shadow-sm hover:!bg-[#334155]" onClick={()=>setAction("recuse")}><UserRoundX className="h-4 w-4" aria-hidden="true"/>Unable to Review</Button></div>}</Card>:<p className="text-support text-portal-secondary">{committeeDecisionLabel(packet.assignment)}. No decision is available to submit.</p>}
     {packet.thread?.length>0&&<Card><h3 className="mb-3 text-support font-semibold">My Clarification History</h3><ol className="space-y-3">{packet.thread.map(item=><li key={item.id} className="text-support"><p className="font-medium">{item.action.replaceAll("_"," ")} · {item.actor} · {committeeDate(item.createdAt)}</p><p className="mt-1 whitespace-pre-wrap break-words text-portal-secondary">{item.reason}</p></li>)}</ol></Card>}
    </>}
   </section>
  </div>}
 </ActionDialog>
 {evidenceKind&&<CommitteeEvidenceDialog key={evidenceKind} assignmentId={assignmentId} kind={evidenceKind} staffChecks={packet?.staffChecks} onClose={()=>setEvidenceKind(null)}/>}
 {file&&<ActionDialog title={documentType(file.kind).label} subtitle={file.name} onClose={()=>setFile(null)} overlayClassName="z-[160]" className="max-w-4xl" footer={<Button onClick={()=>setFile(null)}>Close document</Button>}><CommitteeFile assignmentId={assignmentId} document={file}/></ActionDialog>}
 {replacing&&packet&&<ReplacementRequestDialog assignmentId={assignmentId} applicant={packet.assignment.applicant} applicationId={packet.assignment.applicationId} document={replacing} documentLabel={documentType(replacing.kind).label} onClose={()=>setReplacing(null)} onRequested={result=>{setReplacing(null);setRequested(result);}}/>}
 {action&&packet&&<ReviewerResponseDialog key={action} packet={packet} operation={action} onClose={()=>setAction(null)} onSaved={async()=>{setAction(null);setMore(false);setNotice("Your response was recorded.");await load();await onUpdated?.();}}/>}
 </>;
}

const replacementStatus:Record<NonNullable<Packet["replacementRequests"]>[number]["status"],{label:string;tone:"warning"|"success"|"danger"|"neutral"}>={
 open:{label:"Waiting for replacement",tone:"warning"},replaced:{label:"Replaced",tone:"success"},cancelled:{label:"Not replaced · application cancelled",tone:"danger"},closed:{label:"Closed",tone:"neutral"},
};

// One required document: its name and actions, with any replacement reasons
// (and notes saved before replacement requests existed) shown underneath.
function DocumentRow({comments,requests,heading,action}:{comments:NonNullable<Packet["documentComments"]>;requests:NonNullable<Packet["replacementRequests"]>;heading:ReactNode;action:ReactNode}){
 return <div>
  <div className="flex flex-wrap items-center justify-between gap-2">{heading}<div className="flex shrink-0 items-center gap-1">{action}</div></div>
  {(requests.length>0||comments.length>0)&&<ul className="ml-[2.625rem] mt-1.5 space-y-1.5 border-l-2 border-portal-border pl-3">
   {requests.map(item=>{const status=replacementStatus[item.status];return <li key={item.id} className="text-support"><p className="whitespace-pre-wrap break-words">{item.reason}</p><p className="flex flex-wrap items-center gap-x-2 gap-y-1 text-caption text-portal-secondary"><span>Replacement requested by {item.requestedBy} ({item.stage}) · {committeeDate(item.requestedAt)} (Philippine time)</span><Badge tone={status.tone}>{item.status==="open"?status.label+" · due "+committeeDate(item.deadlineAt):status.label}</Badge></p></li>;})}
   {comments.map(item=><li key={item.id} className="text-support"><p className="whitespace-pre-wrap break-words">{item.comment}</p><p className="text-caption text-portal-secondary">{item.reviewer} · {committeeDate(item.createdAt)} (Philippine time)</p></li>)}
  </ul>}
 </div>;
}

function CommitteeEvidenceDialog({assignmentId,kind,staffChecks,onClose}:{assignmentId:string;kind:"borrower"|"co_maker"|"witness";staffChecks:Packet["staffChecks"];onClose:()=>void}){
 const {committeeRequest}=useCommitteeServices();
 const [records,setRecords]=useState<ConsentEvidenceRecord[]|null>(null),[error,setError]=useState(""),[attempt,setAttempt]=useState(0);
 useEffect(()=>{let active=true;setRecords(null);setError("");void committeeRequest<{records:ConsentEvidenceRecord[]}>(new URLSearchParams({operation:"evidence",assignmentId,kind}).toString()).then(value=>{if(active)setRecords(value.records);}).catch(reason=>{if(active)setError(reason instanceof Error?reason.message:"Consent evidence could not be loaded.");});return()=>{active=false;};},[assignmentId,kind,attempt,committeeRequest]);
 const label=evidenceTypes.find(item=>item.kind===kind)?.label??"Consent evidence";
 const visibleRecords=kind==="witness"&&records?[...new Map(records.map(record=>[(record.subject_name||record.subject_reference).trim().toLocaleLowerCase(),record])).values()].slice(0,2):records;
 return <ActionDialog title={label} onClose={onClose} className="max-w-3xl" overlayClassName="z-[160]" footer={<Button onClick={onClose}>Close</Button>}>
  {error?<div className="space-y-3"><p role="alert" className="text-support text-status-danger">{error}</p><Button onClick={()=>setAttempt(value=>value+1)}>Try again</Button></div>:records===null?<LoadingState label="Loading recorded evidence…"/>:visibleRecords?.length?<div className="max-h-[65dvh] space-y-3 overflow-y-auto">{visibleRecords.map((record,index)=>{
   if(kind==="witness")return <Card key={record.id}><p className="text-caption text-portal-secondary">Witness {index+1}</p><p className="mt-1 text-support font-semibold">{record.subject_name||record.subject_reference}</p></Card>;
   const details:Array<[string,string|undefined]>=[
    ["Relationship to borrower",record.relationship],["Borrower",record.borrower_name],
    ["Loan amount",record.amount===undefined?undefined:committeeMoney(record.amount)],
    ["Loan term",record.tenure_months===undefined?undefined:record.tenure_months+" months"],
    ["Terms accepted",record.terms_accepted===undefined||record.terms_accepted===null?undefined:record.terms_accepted?"Yes":"No"],
    ["Application information certified",record.information_certified===undefined||record.information_certified===null?undefined:record.information_certified?"Yes":"No"],
    ["Terms version",record.terms_version??undefined],["Evidence reference",record.evidence_reference],
   ];
   return <Card key={record.id}><div className="flex flex-wrap items-start justify-between gap-2"><div><h3 className="text-support font-semibold">{record.subject_name||record.subject_reference}</h3><p className="mt-1 text-caption text-portal-secondary">{record.method.replaceAll("_"," ")} · {committeeDate(record.occurred_at)}</p></div><Badge tone={record.status==="approved"||record.status==="named"?"success":"neutral"}>{record.status??"Recorded"}</Badge></div><dl className="mt-3 grid gap-x-4 gap-y-2 text-support sm:grid-cols-2">{details.filter(([,value])=>value!==undefined).map(([name,value])=><div key={name}><dt className="text-caption text-portal-secondary">{name}</dt><dd className="break-words">{value}</dd></div>)}</dl>{record.terms_text&&<details className="mt-3 rounded-lg bg-surface-muted p-3"><summary className="cursor-pointer text-support font-semibold">View accepted terms</summary><p className="mt-2 max-h-56 overflow-y-auto whitespace-pre-wrap text-caption text-portal-secondary">{record.terms_text}</p></details>}</Card>;
  })}</div>:<EmptyState title="No evidence records found." description="The selected evidence category has no records in this assigned packet."/>}
  <VerificationAudit staffChecks={staffChecks}/>
 </ActionDialog>;
}

function VerificationAudit({staffChecks}:{staffChecks:Packet["staffChecks"]}){
 if(!staffChecks?.verified)return null;
 return <Card padded={false} className="border-coop-dashboard-green/20 bg-surface-muted"><div className="p-3"><h3 className="text-support font-semibold">Admin verification record</h3><dl className="mt-1 grid gap-x-3 gap-y-1 text-support sm:grid-cols-2"><div><dt className="text-caption text-portal-secondary">Verified by</dt><dd className="font-medium">{staffChecks.verifiedByName||"Administrator"}{staffChecks.verifiedByRole?` · ${staffChecks.verifiedByRole}`:""}</dd></div><div><dt className="text-caption text-portal-secondary">Date and time</dt><dd className="font-medium">{committeeDate(staffChecks.verifiedAt??null)} (Philippine time)</dd></div></dl></div></Card>;
}

type FileLink={url:string;name:string;contentType:string;expiresAt:string};
function CommitteeFile({assignmentId,document}:{assignmentId:string;document:Packet["documents"][number]}){
 const {committeeRequest}=useCommitteeServices();
 const [link,setLink]=useState<FileLink|null>(null),[error,setError]=useState(""),[expired,setExpired]=useState(false),[attempt,setAttempt]=useState(0);
 useEffect(()=>{let active=true;
  const query=new URLSearchParams({operation:"file",assignmentId,documentId:document.documentId});if(document.versionId)query.set("versionId",document.versionId);
  void committeeRequest<FileLink>(query.toString()).then(value=>{if(active)setLink(value);}).catch(error=>{if(active)setError(error instanceof Error?error.message:"The assigned file could not be opened.");});
  return()=>{active=false;};
 },[assignmentId,document.documentId,document.versionId,attempt,committeeRequest]);
 useEffect(()=>{if(!link)return;const timer=setTimeout(()=>setExpired(true),Math.max(0,Date.parse(link.expiresAt)-Date.now()));return()=>clearTimeout(timer);},[link]);
 const refresh=()=>{setLink(null);setError("");setExpired(false);setAttempt(value=>value+1);};
 if(error||expired)return <div className="space-y-3 text-support"><p role="alert" className="text-status-danger">{error||"This file link expired. Refresh it to continue."}</p><Button onClick={refresh}>Refresh assigned file</Button></div>;
 if(!link)return <LoadingState label="Opening assigned file…" />;
 const image=["image/jpeg","image/png","image/webp"].includes(link.contentType);
 return <div className="space-y-3"><div className="flex flex-wrap justify-end gap-2"><a className={actionButtonStyles()} href={link.url} target="_blank" rel="noopener noreferrer" referrerPolicy="no-referrer">Open original</a></div>
  {/* Private, expiring URLs must not pass through the public image optimizer. */}
  {/* eslint-disable-next-line @next/next/no-img-element */}
  {image?<img src={link.url} alt={"Assigned document: "+link.name} referrerPolicy="no-referrer" className="mx-auto max-h-[55dvh] max-w-full object-contain" />:link.contentType==="application/pdf"?<iframe src={link.url} title={"Assigned document: "+link.name} referrerPolicy="no-referrer" className="h-[55dvh] w-full rounded-lg border border-portal-border" />:<p className="py-8 text-center text-support text-portal-secondary">Use Open original to view or download this file.</p>}
 </div>;
}

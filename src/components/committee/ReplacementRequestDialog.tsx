"use client";
import {useRef,useState} from "react";
import {useCommitteeServices} from "./CommitteeServices";
import {ActionDialog} from "@/components/ui/ActionDialog";
import {Textarea} from "@/components/ui/Fields";
import {Button} from "@/components/ui/Button";
import {CommitteeField} from "./CommitteeFields";

export type ReplacementResult={id:string;documentLabel:string;deadlineAt:string};
type Document={documentId:string;versionId:string|null;name:string};

// Asks the member to replace one document. The member is notified right away,
// reminded after 1 and 2 days, and the application is cancelled if the file is
// not replaced within 3 days. The current review closes for every reviewer.
export default function ReplacementRequestDialog({assignmentId,applicant,applicationId,document,documentLabel,onClose,onRequested}:{assignmentId:string;applicant:string;applicationId:string;document:Document;documentLabel:string;onClose:()=>void;onRequested:(result:ReplacementResult)=>void|Promise<void>}){
 const {committeeRequest}=useCommitteeServices();
 const [reason,setReason]=useState(""),[busy,setBusy]=useState(false),[error,setError]=useState("");
 const pending=useRef(false),request=useRef<{key:string;id:string}|null>(null);
 const submit=async()=>{
  if(pending.current)return;setError("");
  const clean=reason.trim();
  if(!clean){setError("Describe what is wrong with the document.");return;}
  const key=document.documentId+":"+clean;if(request.current?.key!==key)request.current={key,id:crypto.randomUUID()};
  pending.current=true;setBusy(true);
  try{
   const result=await committeeRequest<ReplacementResult>("",{method:"POST",body:JSON.stringify({operation:"request_replacement",assignmentId,documentId:document.documentId,versionId:document.versionId??null,reason:clean,requestId:request.current.id})});
   await onRequested(result);
  }catch(reason){setError(reason instanceof Error?reason.message:"The replacement request could not be sent.");}
  finally{pending.current=false;setBusy(false);}
 };
 return <ActionDialog title={"Request replacement: "+documentLabel} subtitle={applicant+" · "+applicationId} onClose={onClose} busy={busy} overlayClassName="z-[180]"
  className="max-w-[520px] [&_.ui-dialog-header]:!px-5 [&_.ui-dialog-header]:!py-3 [&_.ui-dialog-body]:!p-5 [&_.ui-dialog-footer]:!px-5 [&_.ui-dialog-footer]:!py-3"
  footer={<><Button disabled={busy} onClick={onClose}>Cancel</Button><Button variant="primary" loading={busy} onClick={()=>void submit()}>Send to member</Button></>}>
  <div className="space-y-3 text-support">
   <p className="text-caption text-portal-secondary">File: <span className="break-all">{document.name}</span></p>
   <CommitteeField label="What is wrong with this document? (shown to the member)">
    <Textarea value={reason} rows={4} className="w-full resize-y" disabled={busy} autoFocus placeholder="Describe what the member needs to fix in this document." onChange={event=>setReason(event.target.value)}/>
   </CommitteeField>
   {error&&<p role="alert" className="text-status-danger">{error}</p>}
  </div>
 </ActionDialog>;
}

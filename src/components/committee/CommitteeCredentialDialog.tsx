"use client";
import {useState} from "react";
import {Trash2} from "lucide-react";
import {FormDialog} from "@/components/ui/FormDialog";
import {Button} from "@/components/ui/Button";
import {Textarea} from "@/components/ui/Fields";
import {ActionSummary} from "@/components/ui/ConfirmActionDialog";
import {validateCommitteeCredentials,type CommitteeAccount} from "@/lib/committee";
import CommitteeAccountConfirmation from "./CommitteeAccountConfirmation";
import CommitteePasswordField from "./CommitteePasswordField";
import {CommitteeField} from "./CommitteeFields";

const statusLabels:Partial<Record<CommitteeAccount["status"],string>>={invited:"Password setup pending",recovery_pending:"Recovery Pending",policy_disabled:"Policy disabled",failed:"Creation failed"};
const statusLabel=(status:CommitteeAccount["status"])=>statusLabels[status]??status.charAt(0).toUpperCase()+status.slice(1);

export default function CommitteeCredentialDialog({account,operation,onClose,onSaved}:{account:CommitteeAccount;operation:"reset"|"delete";onClose:()=>void;onSaved:(message:string)=>void}){
 const [temporary,setTemporary]=useState(""),[confirm,setConfirm]=useState(""),[reason,setReason]=useState(""),[review,setReview]=useState(false),[error,setError]=useState(""),[attempted,setAttempted]=useState(false),[requestId]=useState(()=>crypto.randomUUID());
 const reset=operation==="reset",title=reset?"Reset Password":"Delete Account";
 if(review)return <CommitteeAccountConfirmation title={title} account={account} operation={operation} payload={{reason:reason.trim()}} requestId={requestId} credentials={reset?{password:temporary,confirm}:undefined} onBack={()=>setReview(false)} onClose={onClose} onSaved={onSaved} onAttempt={()=>setAttempted(true)}/>;
 const submit=(event:React.FormEvent)=>{event.preventDefault();setError("");try{if(reset)validateCommitteeCredentials({password:temporary,confirm});if(!reason.trim()||reason.trim().length>2000)throw new Error("Enter a reason of up to 2000 characters.");setReview(true);}catch(error){setError(error instanceof Error?error.message:"Check the account action details.");}};
 const openReviews=account.assignedCount>0&&<p className="rounded-lg bg-status-warning-surface p-3 text-status-warning">{account.assignedCount} open review{account.assignedCount===1?"":"s"}. {reset?"Review access pauses until password setup is completed.":"Assign a replacement reviewer to finish these applications."}</p>;
 // Delete matches the All Accounts delete dialog; Reset Password keeps its original layout.
 if(!reset)return <FormDialog title={title} subtitle={(account.accountNumber?account.accountNumber+" · ":"")+account.name} icon={Trash2} onClose={onClose} dirty={!!reason} tone="destructive" className="max-w-[540px]" footer={<><Button data-dialog-close>Cancel</Button><Button type="submit" form="committee-credential-form" variant="destructive">Continue to Verify</Button></>}>
  <form id="committee-credential-form" className="space-y-4" onSubmit={submit}>
   <p className="text-sm leading-6 text-portal-secondary">This permanently deletes this reviewer’s sign-in account. They will no longer be able to sign in or review loan applications. Recorded committee decisions and assignment history will be retained. This cannot be undone. Review the account holder carefully before continuing.</p>
   <ActionSummary details={[{label:"Account",value:account.name},{label:"ID Number",value:account.accountNumber??"Not assigned"},{label:"Current Status",value:statusLabel(account.status)}]}/>
   {openReviews}
   <label htmlFor="committee-credential-reason" className="block space-y-2"><span className="text-label">Reason <span aria-hidden="true" className="text-status-danger">*</span></span>
    <Textarea id="committee-credential-reason" required value={reason} onChange={event=>setReason(event.target.value)} rows={3} maxLength={2000} disabled={attempted}
     placeholder="Enter the reason for deleting this account…" aria-invalid={!!error} aria-describedby={"committee-credential-reason-help"+(error?" committee-credential-reason-error":"")} className="block min-h-28 w-full resize-y"/>
   </label>
   <p id="committee-credential-reason-help" className="text-caption leading-5 text-portal-secondary">The reason and acting Super Admin will be recorded in the administrative audit log. Do not enter passwords here.</p>
   {error&&<p id="committee-credential-reason-error" role="alert" className="ui-action-feedback ui-action-feedback--error">{error}</p>}
   <p className="rounded-lg bg-surface-muted p-3 text-sm leading-6 text-portal-secondary">Your Super Admin password and final confirmation are required. Continuing does not delete the account.</p>
  </form>
 </FormDialog>;
 return <FormDialog title={title} subtitle={account.name+" · "+account.email} onClose={onClose} dirty={!!temporary||!!confirm||!!reason} tone="primary" className="max-w-xl" footer={<><Button data-dialog-close>Cancel</Button><Button type="submit" form="committee-credential-form" variant="primary">Continue to Verify</Button></>}>
  <form id="committee-credential-form" className="space-y-4 text-support" onSubmit={submit}>
   <p>Set a new temporary password for this reviewer. Share it privately; they must choose their own password on the next sign-in.</p>
   {openReviews}
   <CommitteeField label="Temporary Password" id="committee-reset-temporary"><CommitteePasswordField id="committee-reset-temporary" label="Temporary Password" autoComplete="new-password" maxLength={128} value={temporary} onChange={event=>setTemporary(event.target.value)} disabled={attempted}/></CommitteeField><CommitteeField label="Confirm Temporary Password" id="committee-reset-confirm"><CommitteePasswordField id="committee-reset-confirm" label="Confirm Temporary Password" autoComplete="new-password" maxLength={128} value={confirm} onChange={event=>setConfirm(event.target.value)} disabled={attempted}/></CommitteeField><p className="text-caption text-portal-secondary">Use 8–128 characters with uppercase, lowercase, a number and a symbol.</p>
   <CommitteeField label="Reason" id="committee-credential-reason"><Textarea id="committee-credential-reason" value={reason} onChange={event=>setReason(event.target.value)} rows={3} maxLength={2000} disabled={attempted}/></CommitteeField>
   {error&&<p role="alert" className="text-status-danger">{error}</p>}
  </form>
 </FormDialog>;
}

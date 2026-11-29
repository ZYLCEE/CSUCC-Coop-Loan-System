"use client";
import CommitteeAccountActionsMenu from "./CommitteeAccountActionsMenu";
import CommitteeCredentialDialog from "./CommitteeCredentialDialog";
import CommitteeAccountConfirmation from "./CommitteeAccountConfirmation";
import PortalPageHeading from "@/components/shared/PortalPageHeading";
import AccountRoleBadge from "@/components/shared/AccountRoleBadge";
import {useCallback,useEffect,useMemo,useRef,useState} from "react";
import CommitteePasswordField from "./CommitteePasswordField";
import {CommitteeField} from "./CommitteeFields";
import {useAdminAuth} from "@/components/auth/AdminAuthProvider";
import {committeeRequest} from "@/lib/committeeRequest";
import {committeePositionLabel,membershipDateInput,membershipDates,validateCommitteeInvite,validateCommitteeCredentials,type CommitteeAccount,type CommitteeAccountsData,type CommitteeInvite,type CommitteeRole,type CommitteeSeat} from "@/lib/committee";
import {Button} from "@/components/ui/Button";
import {Card} from "@/components/ui/Card";
import {DataTable} from "@/components/ui/DataTable";
import {ActionDialog} from "@/components/ui/ActionDialog";
import {Input,Select,Textarea} from "@/components/ui/Fields";
import {FilterToolbar,SearchInput} from "@/components/ui/FilterToolbar";
import {Pagination,PaginationControls} from "@/components/ui/Pagination";
import {EmptyState,LoadingState} from "@/components/ui/Feedback";
import {StatusBadge} from "@/components/ui/StatusBadge";
import {FileText,UserRoundPlus} from "lucide-react";
import type {DateSortOrder} from "@/lib/tablePagination";

const date=(value:string|null)=>value?new Date(value).toLocaleDateString("en-PH",{timeZone:"Asia/Manila",month:"short",day:"numeric",year:"numeric"}):"No end date";
const committeeFullNamePattern=new RegExp("^[\\p{L}\\p{M} .'-]+$","u");
const committeeNameLetterPattern=new RegExp("\\p{L}","gu");
const committeeCapitalNameStartPattern=new RegExp("^[\\p{Lu}\\p{Lt}]","u");
const committeeEmailPattern=/^[A-Za-z0-9.!#$%&'*+\/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$/;
type Mode="create"|"invite"|"edit"|"deactivate"|"reactivate"|"link";
type Selection={mode:Mode|"reset"|"delete";account?:CommitteeAccount};
const committeeStatusOptions:Array<[CommitteeAccount["status"],string]>=[["active","Active"],["invited","Password setup pending"],["blocked","Blocked"],["recovery_pending","Recovery Pending"],["scheduled","Scheduled"],["expired","Expired"],["inactive","Inactive"],["policy_disabled","Policy disabled"],["provisioning","Provisioning"],["failed","Creation failed"]];
export default function CommitteeAccounts(){
 const {role,can}=useAdminAuth(),permitted=role==="super_admin"||can("committee.accounts.manage"),[data,setData]=useState<CommitteeAccountsData|null>(null),[loading,setLoading]=useState(true),[error,setError]=useState(""),[notice,setNotice]=useState("");
 const [query,setQuery]=useState(""),[filter,setFilter]=useState("all"),[statusFilter,setStatusFilter]=useState("all"),[positionFilter,setPositionFilter]=useState("all"),[page,setPage]=useState(1),[size,setSize]=useState(10),[sort,setSort]=useState<DateSortOrder>("Newest");
 const [selection,setSelection]=useState<Selection|null>(null),[details,setDetails]=useState<CommitteeAccount|null>(null);
 const load=useCallback(async()=>{
  setLoading(true);setError("");
  try{setData(await committeeRequest<CommitteeAccountsData>("",{},true));}catch(error){setData(null);setError(error instanceof Error?error.message:"Committee accounts could not be loaded.");}
  finally{setLoading(false);}
 },[]);
 useEffect(()=>{
  if(!permitted)return;
  let active=true;
  void committeeRequest<CommitteeAccountsData>("",{},true).then(value=>{if(active)setData(value);}).catch(error=>{if(active)setError(error instanceof Error?error.message:"Committee accounts could not be loaded.");}).finally(()=>{if(active)setLoading(false);});
  return()=>{active=false;};
 },[permitted]);
 const rows=useMemo(()=>data?.accounts.filter(row=>(filter==="all"||row.role===filter)&&(statusFilter==="all"||row.status===statusFilter)&&(positionFilter==="all"||(positionFilter==="1"||positionFilter==="2"?row.committeeSeat==="member"&&row.committeeMemberNumber===Number(positionFilter):row.committeeSeat===positionFilter))&&(row.name+" "+row.email+" "+row.accountNumber+" "+row.title+" "+committeePositionLabel(row.role,row.committeeSeat,row.committeeMemberNumber)).toLowerCase().includes(query.toLowerCase())).sort((a,b)=>(sort==="Newest"?-1:1)*(Date.parse(a.startsAt)-Date.parse(b.startsAt)))??[],[data,filter,statusFilter,positionFilter,query,sort]);
 const availableStatuses=useMemo(()=>new Set(data?.accounts.map(account=>account.status)??[]),[data]);
 useEffect(()=>{if(data&&statusFilter!=="all"&&!availableStatuses.has(statusFilter as CommitteeAccount["status"])){setStatusFilter("all");setPage(1);}},[data,statusFilter,availableStatuses]);
 const pages=Math.max(1,Math.ceil(rows.length/size)),current=Math.min(page,pages),start=(current-1)*size;
 if(!permitted)return <Card><p role="alert">Committee account management permission is required. Ask your Super Admin to enable it for your Admin account.</p></Card>;
 return <>
  <Card padded={false}>
   <PortalPageHeading section="committee-accounts" />
   {data?.bodEnabled===false&&<p className="px-4 pt-2 text-caption text-portal-secondary sm:px-6">BOD accounts can be created and set up now. BOD loan reviews will be available after the workflow policy is approved and activated.</p>}
   <FilterToolbar><SearchInput aria-label="Search committee accounts" placeholder="Search reviewer name or email…" value={query} onChange={event=>{setQuery(event.target.value);setPage(1);}} />
    <Select aria-label="Committee role" value={filter} onChange={event=>{setFilter(event.target.value);setPage(1);}}><option value="all">All committees</option><option value="crecom_member">CRECOM Members</option><option value="bod_member">BOD</option></Select>
    <Select aria-label="Committee position" value={positionFilter} onChange={event=>{setPositionFilter(event.target.value);setPage(1);}}><option value="all">All positions</option><option value="1">CRECOM Member 1</option><option value="2">CRECOM Member 2</option><option value="member">All CRECOM members</option><option value="chairperson">Chairpersons</option></Select>
    <Select aria-label="Account status" value={statusFilter} onChange={event=>{setStatusFilter(event.target.value);setPage(1);}}><option value="all">All Status</option>{committeeStatusOptions.filter(([status])=>availableStatuses.has(status)).map(([status,label])=><option key={status} value={status}>{label}</option>)}</Select>
    <Button variant="primary" onClick={()=>setSelection({mode:"create"})} disabled={!data||loading}><UserRoundPlus className="h-4 w-4" />Create Committee Account</Button>
   </FilterToolbar>
   {notice&&<p role="status" className="px-4 pb-3 text-support text-status-success sm:px-6">{notice}</p>}
   {error?<div className="p-6"><p role="alert" className="mb-3 text-support text-status-danger">{error}</p><Button onClick={()=>void load()}>Retry</Button></div>:loading?<LoadingState label="Loading committee accounts…" />:<>
    <DataTable density="compact" label="Committee accounts" className="min-w-[900px]">
     <thead><tr><th className="text-left uppercase tracking-wide">ID Number</th><th className="text-left">Full name</th><th className="text-left">Email address</th><th className="text-left">Committee / role</th><th className="text-left">Membership</th><th className="text-left" style={{paddingLeft:36}}>Status</th><th className="text-center">Actions</th></tr></thead>
     <tbody>{rows.slice(start,start+size).map(account=><tr key={account.id}>
      <td className={account.accountNumber?"whitespace-nowrap font-semibold tabular-nums text-coop-dashboard-green":"text-caption text-portal-secondary"}>{account.accountNumber??"Assigned on creation"}</td><td className="font-semibold">{account.name}</td><td>{account.email}</td>
      <td><AccountRoleBadge role={account.role}/><p className="mt-1 text-caption">{committeePositionLabel(account.role,account.committeeSeat,account.committeeMemberNumber)}</p>{account.role==="crecom_member"&&account.committeeSeat==="member"&&!account.committeeMemberNumber&&<p className="mt-1 text-caption text-status-warning">Set Member 1 or Member 2 in membership details.</p>}{account.title&&<p className="mt-0.5 text-caption text-portal-secondary">{account.title}</p>}</td>
      <td className="whitespace-nowrap"><p>{date(account.startsAt)}</p><p className="mt-0.5 text-caption text-portal-secondary">{account.endsAt?"Through "+date(new Date(Date.parse(account.endsAt)-1).toISOString()):"No end date"}</p></td>
      <td style={{paddingLeft:36}}><StatusBadge status={account.status} label={account.status==="invited"?"Password setup pending":account.status==="recovery_pending"?"Recovery Pending":!account.active&&account.revision>0?"Blocked":undefined} className="capitalize" />{account.error&&<p className="mt-1 max-w-44 text-caption text-status-danger">{account.error}</p>}</td>
      <td className="text-center"><CommitteeAccountActionsMenu account={account} credentialsEnabled={data?.accountActionsVersion===1} onView={()=>setDetails(account)} onAction={mode=>setSelection({mode,account})}/></td>
     </tr>)}</tbody>
    </DataTable>
    {!rows.length&&<EmptyState title="No committee accounts." description="Create a separate account for each CRECOM member, CRECOM chairperson and BOD chairperson." />}
    <Pagination currentPage={current} totalPages={pages} totalItems={rows.length} showingFrom={start+1} showingTo={Math.min(start+size,rows.length)} itemLabel="reviewers" onPageChange={setPage}
     controls={<PaginationControls sortOption={sort} pageSize={size} onSortChange={value=>{setSort(value);setPage(1);}} onPageSizeChange={value=>{setSize(value);setPage(1);}} />} />
   </>}
  </Card>
  {details&&<CommitteeAccountDetails account={details} onClose={()=>setDetails(null)}/>}
  {selection?.account&&(selection.mode==="reset"||selection.mode==="delete")&&<CommitteeCredentialDialog account={selection.account} operation={selection.mode} onClose={()=>setSelection(null)} onSaved={message=>{setSelection(null);setNotice(message);void load();}}/>}
  {selection&&selection.mode!=="reset"&&selection.mode!=="delete"&&<CommitteeMembershipDialog mode={selection.mode} account={selection.account} accounts={data?.accounts??[]} onClose={()=>setSelection(null)} onSaved={message=>{setSelection(null);setNotice(message);void load();}} />}
 </>;
}
function CommitteeMembershipDialog({mode,account,accounts,onClose,onSaved}:{mode:Mode;account?:CommitteeAccount;accounts:CommitteeAccount[];onClose:()=>void;onSaved:(message:string)=>void}){
 const creating=mode==="create"||mode==="invite",retry=creating&&!!account;
 const [name,setName]=useState(account?.name??""),[email,setEmail]=useState(account?.email??""),[role,setRole]=useState<CommitteeRole>(account?.role??"crecom_member"),[title,setTitle]=useState(account?.title??"");
 const [committeeSeat,setCommitteeSeat]=useState<CommitteeSeat>(account?.committeeSeat??"member");
 const [memberNumber,setMemberNumber]=useState<1|2|null>(account?.committeeMemberNumber??null);
 const [start,setStart]=useState(membershipDateInput(account?.startsAt??new Date().toISOString())),[end,setEnd]=useState(membershipDateInput(account?.endsAt??null,true)),[reason,setReason]=useState(""),[password,setPassword]=useState("");
 const [review,setReview]=useState(false),[attempted,setAttempted]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState(""),[requestId]=useState(()=>retry?account!.requestId:crypto.randomUUID()),[payload,setPayload]=useState<CommitteeInvite|null>(null);
 const [accountNumber,setAccountNumber]=useState<string|null>(account?.accountNumber??null),[allocationError,setAllocationError]=useState("");
 const label=creating?(retry?"Retry creation":"Create Committee Account"):mode==="edit"?"Edit Committee Account":mode==="link"?"Send setup / reset link":mode==="deactivate"?"Block Account":"Unblock Account";
 const [temporary,setTemporary]=useState(""),[temporaryConfirm,setTemporaryConfirm]=useState(""),[identityVerified,setIdentityVerified]=useState(false);
 const pending=useRef(false),[checked,setChecked]=useState(false),[touched,setTouched]=useState<Record<string,boolean>>({});
 useEffect(()=>{
  if(!creating||account?.accountNumber)return;
  let active=true,loading=false;
  const refresh=async()=>{
   if(loading)return;loading=true;
   try{
    const result=await committeeRequest<{accountNumber:string}>("",{method:"POST",body:JSON.stringify({operation:"preview_account_number"})},true);
    if(!/^CSUCC-2026-\d{4,}$/.test(result.accountNumber))throw new Error("The ID service returned an invalid preview.");
    if(active){setAccountNumber(result.accountNumber);setAllocationError("");}
   }catch(error){if(active)setAllocationError(error instanceof Error?error.message:"The next committee ID could not be loaded.");}
   finally{loading=false;}
  };
  void refresh();
  const interval=window.setInterval(()=>void refresh(),5000);
  return()=>{active=false;window.clearInterval(interval);};
 },[creating,account?.accountNumber]);
 const idNumber=accountNumber??"Loading next ID…";
 const fieldErrors:Record<string,string>={};
 const normalizedName=name.trim(),normalizedEmail=email.trim();
 if(mode==="create"){
  if(!normalizedName)fieldErrors.name="Full Name is required.";
  else if(!committeeFullNamePattern.test(normalizedName))fieldErrors.name="Use letters, spaces, hyphens, apostrophes, or periods. Numbers and other symbols are not allowed.";
  else if((normalizedName.match(committeeNameLetterPattern)?.length??0)<2)fieldErrors.name="Enter a name with at least 2 letters.";
  else if(normalizedName.split(/\s+/).some(word=>!committeeCapitalNameStartPattern.test(word)))fieldErrors.name="Each word in Full Name must start with a capital letter (e.g. Juan Dela Cruz).";
  else if(normalizedName.length>160)fieldErrors.name="Full Name must be 160 characters or fewer.";
  if(!normalizedEmail)fieldErrors.email="Email Address is required.";
  else if(normalizedEmail.length>100)fieldErrors.email="Email Address must be 100 characters or fewer.";
  else if(!committeeEmailPattern.test(normalizedEmail))fieldErrors.email="Enter a valid email address, such as name@example.com.";
  else{
   const [localPart,domain]=normalizedEmail.split("@");
   if(localPart.startsWith(".")||localPart.endsWith(".")||localPart.includes("..")||localPart.length>64)fieldErrors.email="The part before @ cannot start or end with a dot, contain consecutive dots, or exceed 64 characters.";
   else if(domain.split(".").some(part=>part.length>63))fieldErrors.email="Enter a valid email domain.";
  }
 }else{
  if(!normalizedName||normalizedName.length>160||/[\u0000-\u001f\u007f]/.test(name))fieldErrors.name="Enter a full name of up to 160 characters.";
  if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(normalizedEmail)||email.length>254)fieldErrors.email="Enter a valid email address.";
 }
 const duplicate=creating&&!retry?accounts.find(row=>row.email.trim().toLowerCase()===email.trim().toLowerCase()):null;
 if(duplicate)fieldErrors.email=duplicate.revision>0?`This email already belongs to ${committeePositionLabel(duplicate.role,duplicate.committeeSeat,duplicate.committeeMemberNumber)}. Manage that account or choose a different email.`:"This email already has a saved committee creation request. Use Retry creation for that request.";
 if(role==="crecom_member"&&committeeSeat==="member"&&!memberNumber)fieldErrors.position="Choose CRECOM Member 1 or CRECOM Member 2.";
 if(!/^\d{4}-\d{2}-\d{2}$/.test(start))fieldErrors.start="Choose a start date.";
 if(end&&end<start)fieldErrors.end="End date must be on or after the start date.";
 if(mode==="create"){
  if(!temporary)fieldErrors.temporary="Temporary Password is required.";
  else if(temporary.length>128)fieldErrors.temporary="Temporary Password must be 128 characters or fewer.";
  else if(temporary.length<8)fieldErrors.temporary="Use at least 8 characters.";
  else if(!/[A-Z]/.test(temporary))fieldErrors.temporary="Add at least 1 uppercase letter.";
  else if(!/[a-z]/.test(temporary))fieldErrors.temporary="Add at least 1 lowercase letter.";
  else if(!/\d/.test(temporary))fieldErrors.temporary="Add at least 1 number.";
  else if(/[\r\n]/.test(temporary))fieldErrors.temporary="Password cannot contain line breaks.";
  else if(!/[^A-Za-z0-9]/.test(temporary))fieldErrors.temporary="Add at least 1 symbol.";
  if(!temporaryConfirm)fieldErrors.confirm="Please confirm the temporary password.";
  else if(temporaryConfirm!==temporary)fieldErrors.confirm="Temporary passwords do not match.";
  if(!identityVerified)fieldErrors.identity="Confirm the reviewer identity and committee appointment.";
 }
 const touchField=(key:string)=>setTouched(current=>({...current,[key]:true}));
 const inputProps=(key:string)=>({id:"committee-account-"+key,"aria-invalid":!!fieldErrors[key]&&(checked||touched[key]),"aria-describedby":fieldErrors[key]&&(checked||touched[key])?"committee-account-"+key+"-error":undefined,onBlur:()=>touchField(key)});
 const shownError=(key:string)=>(checked||touched[key])?fieldErrors[key]:undefined;
 const prepare=()=>{
  setError("");setChecked(true);
  try{
   if(creating&&(!accountNumber||allocationError))throw new Error(allocationError||"Wait for the shared ID preview to load, then retry.");
   if(creating||mode==="edit"){
    if(Object.keys(fieldErrors).length)throw new Error("Complete the highlighted fields before continuing.");
    const input=validateCommitteeInvite({name,email,role,committeeSeat,committeeMemberNumber:memberNumber,title,...membershipDates(start,end)});

    setPayload(input);
   }
   if(["edit","deactivate","reactivate"].includes(mode)&&!reason.trim())throw new Error("Enter a reason for this membership change.");
   if(mode==="create"){validateCommitteeCredentials({password:temporary,confirm:temporaryConfirm});if(!identityVerified)throw new Error("Confirm the reviewer identity and committee appointment.");}
   setReview(true);
  }catch(error){setError(error instanceof Error?error.message:"Check the membership details.");}
 };
 const save=async()=>{
  if(pending.current)return;setError("");if(!password){setError("Enter your account password.");return;}
  pending.current=true;setBusy(true);setAttempted(true);
  try{
   const result=await committeeRequest<{message?:string}>("",{method:"POST",body:JSON.stringify({operation:mode,id:account?.id,revision:account?.revision,requestId,password,...(creating?{expectedAccountNumber:accountNumber}:{}),...(mode==="create"?{credentials:{password:temporary,confirm:temporaryConfirm},identityVerified}:{}),payload:creating?payload:mode==="edit"?{...payload,reason:reason.trim()}:{reason:reason.trim()}})},true);
   onSaved(result.message??(mode==="invite"?"Invitation processed. The reviewer must open their email link and choose a password.":mode==="link"?"A setup/reset link was requested for this reviewer.":"Committee membership updated."));
  }catch(error){setError(error instanceof Error?error.message:"The committee action failed. Retry this request.");}
  finally{pending.current=false;setPassword("");setBusy(false);}
 };
 if(review&&!creating&&account)return <CommitteeAccountConfirmation title={mode==="edit"?"Save Changes":label} account={account} operation={mode} payload={mode==="edit"?{...payload,reason:reason.trim()}:{reason:reason.trim()}} requestId={requestId} onBack={()=>setReview(false)} onClose={onClose} onSaved={onSaved} onAttempt={()=>setAttempted(true)}/>;
 return <ActionDialog title={label} subtitle={account?.email} onClose={onClose} busy={busy} className={mode==="create"?"ui-account-form max-w-[760px]":"max-w-xl"} footer={<><Button disabled={busy} onClick={onClose}>Cancel</Button>{review?<Button variant="primary" loading={busy} onClick={()=>void save()}>{mode==="create"?"Create Account":mode==="invite"?"Send invitation":"Confirm"}</Button>:<Button variant="primary" disabled={creating&&(!accountNumber||!!allocationError)} onClick={prepare}>{mode==="create"?"Create Account":"Review"}</Button>}</>}>
  {review?<div className="space-y-4 text-support">
   <dl className="grid grid-cols-2 gap-3"><div><dt className="text-caption text-portal-secondary">ID Number</dt><dd className="break-all font-mono tabular-nums">{idNumber}</dd></div><div><dt className="text-caption text-portal-secondary">Reviewer</dt><dd className="break-words font-semibold">{name||account?.name}</dd></div><div><dt className="text-caption text-portal-secondary">Approval position</dt><dd>{committeePositionLabel(role,committeeSeat,memberNumber)}</dd></div>
    <div className="col-span-2"><dt className="text-caption text-portal-secondary">Email</dt><dd className="break-all">{email}</dd></div>
    {mode==="edit"&&<div className="col-span-2"><dt className="text-caption text-portal-secondary">Membership</dt><dd>{start} through {end||"no end date"}</dd></div>}
    {reason&&<div className="col-span-2"><dt className="text-caption text-portal-secondary">Reason</dt><dd className="whitespace-pre-wrap break-words">{reason}</dd></div>}
   </dl>
   {mode==="deactivate"&&<p>New access to assigned cases and files will stop. Existing decisions and assignment history stay recorded.</p>}
   {creating&&<p>The reviewer signs in through the main login page and sets their own password before opening assigned cases. Share initial credentials privately.</p>}
   {mode==="link"&&<p>A personal setup or password reset link will be sent to this account&apos;s registered email.</p>}
   <CommitteeField label="Your account password" id="committee-creator-password"><CommitteePasswordField id="committee-creator-password" label="Your account password" autoComplete="current-password" value={password} onChange={event=>setPassword(event.target.value)} disabled={busy} maxLength={1024}/></CommitteeField>
   {!busy&&<Button size="compact" onClick={()=>{setReview(false);setPassword("");setError("");}}>Back to details</Button>}
  </div>:<div className={mode==="create"?"grid min-w-0 grid-cols-1 content-start gap-x-3 gap-y-1.5 text-support sm:grid-cols-2 md:grid-cols-3":"grid gap-3 text-support sm:grid-cols-2"}>
   {mode==="create"&&<h3 className="col-span-full flex items-center gap-2 border-b border-portal-border pb-1 text-[13px] leading-[18px] font-bold text-coop-primary"><FileText className="h-4 w-4 text-coop-dashboard-green" aria-hidden="true"/><span>Account Information</span></h3>}
   {(creating||mode==="edit")?<>
   {creating&&<CommitteeField label="ID Number (Auto-generated)"><Input value={accountNumber??""} placeholder="Loading next ID…" readOnly aria-readonly="true" aria-label="Next shared committee ID preview, assigned on creation" aria-describedby={allocationError?"committee-account-id-error":undefined} aria-invalid={!!allocationError} className="font-mono tabular-nums cursor-not-allowed read-only:text-portal-muted" />{allocationError?<span id="committee-account-id-error" role="alert" className="text-caption text-status-danger">{allocationError}</span>:<span className="text-caption text-portal-secondary">Assigned when the account is created.</span>}</CommitteeField>}
    <CommitteeField label="Full name" id="committee-account-name" required={mode==="create"} error={shownError("name")}><Input {...inputProps("name")} required={mode==="create"} value={name} onChange={event=>{setName(event.target.value);if(mode==="create")touchField("name");}} maxLength={160} disabled={retry||attempted} autoComplete="name" autoCapitalize="words" /></CommitteeField>
    <CommitteeField label="Email address" id="committee-account-email" required={mode==="create"} error={shownError("email")}><Input {...inputProps("email")} required={mode==="create"} type="email" value={email} onChange={event=>{setEmail(event.target.value);if(mode==="create")touchField("email");}} disabled={mode==="edit"||retry||attempted} maxLength={mode==="create"?100:254} autoComplete="off" autoCapitalize="none" spellCheck={false} /></CommitteeField>
    <CommitteeField label="Approval position" id="committee-account-position" required={mode==="create"} error={shownError("position")} className={mode==="create"?"md:col-span-2":undefined}><Select {...inputProps("position")} required={mode==="create"} value={role==="crecom_member"&&committeeSeat==="member"?memberNumber?"crecom_member:member:"+memberNumber:"":role+":"+committeeSeat} onChange={event=>{const [nextRole,nextSeat,nextNumber]=event.target.value.split(":");setRole(nextRole as CommitteeRole);setCommitteeSeat(nextSeat as CommitteeSeat);setMemberNumber(nextNumber?Number(nextNumber) as 1|2:null);if(mode==="create")touchField("position");}} disabled={attempted||(retry&&!!account?.committeeMemberNumber)}><option value="" disabled>Choose approval position</option><option value="crecom_member:member:1">CRECOM Member 1</option><option value="crecom_member:member:2">CRECOM Member 2</option><option value="crecom_member:chairperson">CRECOM Chairperson</option><option value="bod_member:chairperson">BOD Chairperson</option></Select></CommitteeField>
    {mode==="edit"&&<>
     <CommitteeField label="Title (optional)"><Input value={title} onChange={event=>setTitle(event.target.value)} maxLength={100} disabled={retry||attempted} /></CommitteeField>
     <CommitteeField label="Start date" id="committee-account-start" error={shownError("start")}><Input {...inputProps("start")} type="date" value={start} onChange={event=>setStart(event.target.value)} disabled={retry||attempted} /></CommitteeField>
     <CommitteeField label="End date (optional)" id="committee-account-end" error={shownError("end")}><Input {...inputProps("end")} type="date" value={end} min={start} onChange={event=>setEnd(event.target.value)} disabled={retry||attempted} /></CommitteeField>
    </>}
   </>:<p className="sm:col-span-2">{mode==="link"?"Request a personal setup or reset link for this reviewer.":mode==="deactivate"?"Block this reviewer and remove access to assigned work.":"Unblock this reviewer using their current committee position and membership dates."}</p>}
   {mode==="create"&&<><div className="col-span-full grid min-w-0 grid-cols-1 items-start gap-x-3 gap-y-1.5 sm:grid-cols-2"><CommitteeField label="Temporary password" id="committee-account-temporary" required error={shownError("temporary")}><CommitteePasswordField {...inputProps("temporary")} required minLength={8} label="Temporary password" autoComplete="new-password" value={temporary} onChange={event=>{setTemporary(event.target.value);touchField("temporary");}} maxLength={128} /></CommitteeField><CommitteeField label="Confirm temporary password" id="committee-account-confirm" required error={shownError("confirm")}><CommitteePasswordField {...inputProps("confirm")} required minLength={8} label="Confirm temporary password" autoComplete="new-password" value={temporaryConfirm} onChange={event=>{setTemporaryConfirm(event.target.value);touchField("confirm");}} maxLength={128} /></CommitteeField><p className="text-caption text-portal-secondary sm:col-span-2">Use 8–128 characters with uppercase, lowercase, a number and a symbol. Both passwords must match.</p></div><div className="col-span-full"><label className="flex items-start gap-2"><input type="checkbox" required checked={identityVerified} aria-invalid={!!shownError("identity")} aria-describedby={shownError("identity")?"committee-account-identity-error":undefined} onChange={event=>{setIdentityVerified(event.target.checked);touchField("identity");}} /><span>I verified this person&apos;s identity, email and committee appointment.<span className="ml-1 text-status-danger" aria-hidden="true">*</span></span></label>{shownError("identity")&&<p id="committee-account-identity-error" className="mt-1 text-caption text-status-danger">{shownError("identity")}</p>}</div></>}
   {["edit","deactivate","reactivate"].includes(mode)&&<div className="sm:col-span-2"><CommitteeField label="Reason"><Textarea value={reason} onChange={event=>setReason(event.target.value)} maxLength={2000} rows={2} /></CommitteeField></div>}
   {retry&&<p className="text-caption text-portal-secondary sm:col-span-2">Retry keeps the original request details to prevent duplicate accounts.</p>}
   {mode==="edit"&&<p className="text-caption text-portal-secondary sm:col-span-2">Changing the approval position stops access to assignments for the previous position. Reassign outstanding work to someone holding that same position. Recorded confirmations retain their original position.</p>}
  </div>}
  {error&&(error!=="Complete the highlighted fields before continuing."||Object.keys(fieldErrors).length>0)&&<p role="alert" className="mt-3 text-support text-status-danger">{error}</p>}
 </ActionDialog>;
}
type MembershipAssignment={id:string;applicationId:string;stage:string;cycle:number;state:string;assignedAt:string;needsReassignment:boolean};
function CommitteeAccountDetails({account,onClose}:{account:CommitteeAccount;onClose:()=>void}){
 const [rows,setRows]=useState<MembershipAssignment[]|null>(null),[error,setError]=useState("");
 useEffect(()=>{let active=true;void committeeRequest<MembershipAssignment[]>("id="+encodeURIComponent(account.id),{},true).then(value=>{if(active)setRows(value);}).catch(error=>{if(active)setError(error instanceof Error?error.message:"Assignment history could not be loaded.");});return()=>{active=false;};},[account.id]);
 return <ActionDialog title="Committee Account Details" subtitle={account.name+" | "+account.email} onClose={onClose} className="max-w-3xl" footer={<Button onClick={onClose}>Close</Button>}>
  <div className="flex flex-wrap items-center gap-2 text-support"><StatusBadge status={account.status} label={account.status==="invited"?"Password setup pending":account.status==="recovery_pending"?"Recovery Pending":!account.active&&account.revision>0?"Blocked":undefined} className="capitalize" /><span>{committeePositionLabel(account.role,account.committeeSeat,account.committeeMemberNumber)}</span><span className="text-portal-secondary">{account.title}</span></div>
  <dl className="my-4 grid gap-3 text-support sm:grid-cols-2"><div><dt className="text-caption text-portal-secondary">ID Number</dt><dd className="font-mono tabular-nums">{account.accountNumber??"Assigned on creation"}</dd></div><div><dt className="text-caption text-portal-secondary">Membership</dt><dd>{date(account.startsAt)} · {account.endsAt?"Through "+date(new Date(Date.parse(account.endsAt)-1).toISOString()):"No end date"}</dd></div><div><dt className="text-caption text-portal-secondary">Account setup</dt><dd>{account.setupCompletedAt?date(account.setupCompletedAt):"Awaiting personal password setup"}</dd></div></dl>

  <h3 className="mb-2 text-support font-semibold">Assignment history</h3>
  {error?<p role="alert" className="text-support text-status-danger">{error}</p>:rows===null?<LoadingState label="Loading assignments…" />:rows.length?<DataTable density="compact" label="Reviewer assignments"><thead><tr><th className="text-left">Application</th><th className="text-left">Stage / cycle</th><th className="text-left">State</th><th className="text-left">Access follow-up</th></tr></thead><tbody>{rows.map(row=><tr key={row.id}><td>{row.applicationId}</td><td>{row.stage} · {row.cycle}</td><td>{row.state.replaceAll("_"," ")}</td><td>{row.needsReassignment?"Requires reassignment":"—"}</td></tr>)}</tbody></DataTable>:<p className="text-support text-portal-secondary">No assignments have been recorded for this membership.</p>}
 </ActionDialog>;
}

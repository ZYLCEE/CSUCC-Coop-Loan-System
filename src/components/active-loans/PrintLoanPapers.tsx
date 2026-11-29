"use client";

import { useEffect, useState, type CSSProperties } from "react";
import { createPortal } from "react-dom";
import { getSupabaseClient } from "@/lib/supabase";
import { reviewRequest } from "@/lib/committeeReviewRequest";
import { workflowRequest } from "@/lib/applicationWorkflowRequest";
import type { AdminReviewState } from "@/lib/committeeReview";
import type { ConsentEvidenceRecord } from "@/lib/applicationWorkflow";
import { getLoanTypeLabel } from "@/lib/loanTypeLabel";

type PrintEvidence = { records: ConsentEvidenceRecord[] };
type Props = { applicationId: string; onClose: () => void };
type RecordData = Record<string, unknown>;

const value = (input: unknown) => typeof input === "string" && input.trim() && input.trim().toLowerCase() !== "not recorded" ? input.trim() : "";
const money = (input: unknown) => {
  if (input === null || input === undefined || typeof input === "string" && (!input.trim() || input.trim().toLowerCase() === "not recorded")) return "";
  const amount = Number(input);
  return Number.isFinite(amount) ? `₱${amount.toLocaleString("en-PH", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` : "";
};
const date = (input: unknown) => {
  const raw = value(input);
  if (!raw) return "";
  const d = new Date(/^\d{4}-\d{2}-\d{2}$/.test(raw) ? `${raw}T00:00:00` : raw);
  return Number.isFinite(d.getTime()) ? d.toLocaleDateString("en-PH", { year: "numeric", month: "long", day: "numeric", timeZone: "Asia/Manila" }) : "";
};
const applicantName = (record: RecordData, member: RecordData) => {
  const full = [member.first_name, member.middle_name, member.last_name].filter(v => typeof v === "string" && v.trim()).join(" ");
  return full || value(record.member_name);
};

export default function PrintLoanPapers({ applicationId, onClose }: Props) {
  const [record, setRecord] = useState<RecordData | null>(null);
  const [evidence, setEvidence] = useState<ConsentEvidenceRecord[]>([]);
  const [review, setReview] = useState<AdminReviewState | null>(null);
  const [error, setError] = useState("");

  useEffect(() => {
    let active = true;
    void (async () => {
      const client = getSupabaseClient();
      const { data, error: queryError } = await client.from("loan_applications")
        .select("*, members:members!loan_applications_member_id_fkey(*)")
        .eq("application_id", applicationId).single();
      if (queryError) throw queryError;
      if (!data || !["released", "overdue", "completed"].includes(String(data.status).toLowerCase())) {
        throw new Error("Loan papers are available after the loan has been released.");
      }
      const [workflow, reviewData] = await Promise.all([
        workflowRequest<{ packetHash: string }>(new URLSearchParams({ applicationId }).toString()),
        reviewRequest<AdminReviewState>(new URLSearchParams({ applicationId }).toString()),
      ]);
      const proof = await workflowRequest<PrintEvidence>(new URLSearchParams({ operation: "evidence", applicationId, packetHash: workflow.packetHash }).toString());
      if (active) {
        setRecord(data as RecordData);
        setEvidence(proof.records ?? []);
        setReview(reviewData);
      }
    })().catch(reason => { if (active) setError(reason instanceof Error ? reason.message : "Loan papers could not be prepared."); });
    return () => { active = false; };
  }, [applicationId]);

  useEffect(() => {
    if (!record) return;
    const print = () => window.print();
    const timer = window.setTimeout(print, 300);
    window.addEventListener("afterprint", onClose, { once: true });
    return () => { window.clearTimeout(timer); window.removeEventListener("afterprint", onClose); };
  }, [record, onClose]);

  if (!record) return <div className="fixed inset-0 z-[200] grid place-items-center bg-black/50 p-4" role="dialog" aria-modal="true" aria-label="Prepare loan papers">
    <div className="w-full max-w-lg rounded-xl bg-white p-6 shadow-xl">
      <h2 className="text-lg font-semibold">{error ? "Unable to prepare loan papers" : "Preparing loan papers…"}</h2>
      {error ? <><p className="mt-3 text-sm text-status-danger">{error}</p><button type="button" className="ui-button ui-button--primary mt-5" onClick={onClose}>Close</button></> : <p className="mt-2 text-sm text-portal-secondary">Loading recorded loan details, online approvals, and agreement evidence.</p>}
    </div>
  </div>;

  const memberValue = Array.isArray(record.members) ? record.members[0] : record.members;
  const member = memberValue && typeof memberValue === "object" ? memberValue as RecordData : {};
  const borrower = applicantName(record, member);
  const comakerEvidence = evidence.find(item => item.kind === "co_maker" && item.status === "approved");
  const comaker = value(record.co_maker_name ?? record.comaker_name ?? comakerEvidence?.subject_name);
  const comakerRelationship = value(record.co_maker_relationship ?? record.relationship_to_co_maker ?? comakerEvidence?.relationship);
  // Evidence is fetched for this exact application packet, so the recorded approval
  // itself is authoritative even when the application stores a middle name differently.
  const isApproved = (kind: ConsentEvidenceRecord["kind"]) => evidence.some(item => item.kind === kind && item.status === "approved");
  const witnesses = evidence.filter(item => item.kind === "witness" && item.status === "named");
  const committee = (review?.cycles ?? []).filter(cycle => cycle.status !== "superseded").flatMap(cycle => cycle.assignments.filter(a => a.decision === "approve").map(a => ({ name: a.name, role: a.signatoryRole ? `${a.signatoryRole.replaceAll("_", " ")}, ${cycle.stage}` : `Reviewer, ${cycle.stage}` })));
  const finalApprover = review?.finalDecision?.decision === "approve" ? review.finalDecision.actor : "";
  // Evidence can contain more than one borrower row for the same packet. Prefer
  // the saved accepted agreement that actually includes its terms text instead
  // of letting a newer summary row with no text hide the historical agreement.
  const borrowerAgreement = evidence.find(item => item.kind === "borrower" && value(item.terms_text));
  const acceptedTerms = borrowerAgreement?.terms_text;
  const amount = money(record.amount);
  const salary = money(record.income ?? member.monthly_salary ?? member.salary);
  const middleName = value(member.middle_name ?? member.middle_initial);
  const applicationApproved = !!finalApprover;
  const loanLabel = record.loan_type ? getLoanTypeLabel(String(record.loan_type)) : "";
  const term = value(record.tenure_months);
  const appointment = value(member.appointment_type ?? member.appointment);
  const borrowerApproved = isApproved("borrower");
  const comakerApproved = !!comaker && isApproved("co_maker");

  return createPortal(<div id="loan-print-document" className="loan-print-document" aria-label="Printable loan papers">
    <article className="loan-paper loan-paper-first" style={{ height: "270mm", boxSizing: "border-box", breakAfter: "page", pageBreakAfter: "always", fontSize: "6.5pt", lineHeight: 1.15 }}>
      <header className="paper-header"><p>CSUCC EMPLOYEES AND RETIREES MULTI-PURPOSE COOPERATIVE (CSUCC ER MPC)</p><p>City of Cabadbaran</p><p>Tel. No. 818-3455</p><h1>LOAN APPLICATION FORM</h1></header>
      <section className="loan-type-line" style={{ display: "grid", gridTemplateColumns: "1.2fr 1fr", gap: "1mm 3mm", margin: "1mm 0" }}><div><b>TYPE OF LOAN APPLIED:</b><div className="loan-type-options" style={{ display: "grid", gridTemplateColumns: "repeat(2, max-content)", gap: ".5mm 2mm" }}>{["Production Loan", "Consumption/ Livelihood Loan", "Construction/Provident Loan", "Micro Finance Loan", "Real State Loan"].map(type => <span key={type}>{loanTypeChecked(loanLabel, type) ? "☒" : "☐"} {type}</span>)}</div><b>Selected loan type: {loanLabel}</b></div><div style={{ display: "grid", gridTemplateColumns: "1fr", alignContent: "start", gap: "1mm" }}><span>Date Filed: {date(record.date_submitted)}</span><span>Date Approved: {date(record.date_approved)}</span><span>Maturity Date: {date(record.maturity_date)}</span></div></section>
      <section className="applicant-table" style={{ border: "1px solid #222", margin: "1mm 0 2mm" }}><div style={{ display: "grid", gridTemplateColumns: "1.05fr 1.5fr .7fr", borderBottom: "1px solid #222" }}><b style={{ padding: "1mm", borderRight: "1px solid #222" }}>Applicant (pls. Print)</b><b style={{ padding: "1mm", borderRight: "1px solid #222" }}>Residence Address &amp; Tel. No.</b><b style={{ padding: "1mm" }}>Date of Birth</b></div><div style={{ display: "grid", gridTemplateColumns: "1.05fr 1.5fr .7fr", borderBottom: "1px solid #222" }}><span style={{ padding: "1mm", borderRight: "1px solid #222" }}>{value(member.last_name)}</span><span style={{ padding: "1mm", borderRight: "1px solid #222" }}>{value(record.address ?? member.address ?? member.residential_address)}</span><span style={{ padding: "1mm" }}>{date(member.date_of_birth ?? member.birth_date)}</span></div><div style={{ display: "grid", gridTemplateColumns: "1.3fr 1.3fr .6fr", borderBottom: "1px solid #222" }}><label style={fieldCell}>Last Name<strong>{value(member.last_name)}</strong></label><label style={fieldCell}>First Name<strong>{value(member.first_name)}</strong></label><label style={fieldCell}>M. I.<strong>{middleName}</strong></label></div><div style={{ display: "grid", gridTemplateColumns: "1.25fr 1fr 1fr 1fr .8fr" }}><label style={fieldCell}>POSITION / DESIGNATION<strong>{value(record.position ?? member.position ?? member.occupation)}</strong></label><label style={fieldCell}>LENGTH OF SERVICE<strong>{value(record.length_of_service ?? member.length_of_service)}</strong></label><label style={fieldCell}>MONTHLY SALARY<strong>{salary}</strong></label><label style={fieldCell}>NET TAKE HOME<strong>{money(record.net_take_home ?? member.net_take_home)}</strong></label><label style={{ ...fieldCell, borderRight: 0 }}>APPOINTMENT<strong>{appointment}</strong></label></div></section>
      <h2>APPLICATION/AGREEMENT</h2>
      <p className="form-copy">I hereby apply for a loan with CSUCC Employees &amp; Retirees Multi-Purpose Cooperative (CSUCC ER MPC) in the amount of <u>{amount}</u>{term && <> for a period of <u>{term}</u> months</>}{money(record.monthly_payment) && <> with monthly amortization of <u>{money(record.monthly_payment)}</u></>}.</p>
      <p className="form-copy">I hereby swear that (1) I am up-to-date in the payment of my existing loans; (2) I have no pending application for retirement within the term of the loan; (3) I am a regular / permanent / contractual employee of CARAGA STATE UNIVERSITY Cabadbaran City (CSUCC); (4) I am not a respondent to any pending administrative or criminal case. I certify that the information supplied with this application is true and correct and authorize the payment arrangement recorded for this loan.</p>
      <div className="form-signature-pair" style={{ display: "grid", gridTemplateColumns: "1fr 1fr", alignItems: "end", columnGap: "18mm", rowGap: "1mm", margin: "3mm 0 2mm" }}><Approval name={borrower} role="Signature over Printed Name of Applicant" approved={borrowerApproved} /><Approval name={comaker} role="Signature over Printed Name of Co-Maker" approved={comakerApproved} /><span>Relationship: {comakerRelationship}</span><WitnessLine witness={witnesses[0]} /></div>
      <p className="form-action"><b>ACTION TAKEN ON LOAN APPLICATION:</b> ( {applicationApproved ? "✓" : " "} ) Approved&nbsp;&nbsp; ( &nbsp; ) Disapproved{applicationApproved && <> · Final decision: {finalApprover} · <b>APPROVED</b></>}</p>
      <b className="crecom-label">The CRECOM:</b>
      <div className="committee-signatures" style={{ display: "grid", gridTemplateColumns: "repeat(4, minmax(0, 1fr))", gap: "1mm" }}>{committee.map((item, i) => <Approval key={`${item.name}-${i}`} name={item.name} role={item.role} approved />)}</div>
      <h2 className="promissory-title">PROMISSORY NOTE</h2>
      <p className="form-copy promissory-copy">I promise to pay to the order of CSUCC Employees and Retirees Multi-Purpose Cooperative (CSUCC ER MPC) the sum of <u>{amount}</u>{value(record.interest_rate_at_release) && <> plus monthly interest of <u>{value(record.interest_rate_at_release)}%</u></>}.</p>
      <p className="form-copy">I hereby authorize the Cashier of CARAGA STATE UNIVERSITY Cabadbaran City (CSUCC) to deduct the loan installment from my salary and further agree to pay any monthly amortization through postdated checks (PDC) in the event that my loan is granted based on my capacity to pay and not from my net take home pay.</p>
      <div className="form-signature-pair" style={{ display: "grid", gridTemplateColumns: "1fr 1fr", alignItems: "end", columnGap: "18mm", rowGap: "1mm", margin: "3mm 0 2mm" }}><Approval name={borrower} role="Signature over Printed Name of Borrower" approved={borrowerApproved} /><Approval name={comaker} role="Signature over Printed Name of Co-Maker" approved={comakerApproved} /><span>Relationship: {comakerRelationship}</span><WitnessLine witness={witnesses[1]} /></div>
      <h2 className="employer-title">EMPLOYER CERTIFICATION</h2>
      <p className="form-copy">This Office certifies that (1) the above information and signature of borrower / applicant and co-maker are authentic, (2) the above applicant and co-maker are permanent/contractual Teachers/Employees of CARAGA STATE UNIVERSITY Cabadbaran City (CSUCC), and have been in the service for at least six (6) months and not on leave of absence without pay, (3) have no pending administrative or criminal charges, (4) have no pending application for retirement or not due for retirement within the term of the loan, and (5) are up-to-date in the payment of their existing loan.</p>
      <p className="form-copy">This Office certifies that the NET TAKE HOME PAY of the applicant/borrower as of <u>{date(record.date_released)}</u> amounted to <u>{money(record.net_take_home ?? member.net_take_home)}</u>.</p>
      <div className="office-signatures" style={{ display: "grid", gridTemplateColumns: "1fr 1fr .65fr", gap: "5mm", marginTop: "3mm" }}><Approval name="" role="Signature over Printed Name" approved={false} /><Approval name="" role="Cashier / Disbursing Officer · Designation" approved={false} /><Approval name={date(record.date_released)} role="Date" approved={false} /></div>
      <footer className="paper-footer"><span>Application No. {value(record.application_id)} · Release reference {value(record.release_reference)}</span><span>{date(record.date_released)}</span></footer>
    </article>
    <article className="loan-paper loan-paper-second" style={{ height: "270mm", boxSizing: "border-box", breakAfter: "auto", pageBreakAfter: "auto", padding: "5mm 0 10mm", fontSize: "7pt" }}>
      <header className="paper-header"><h1>TERMS AND CONDITIONS</h1></header>
      {acceptedTerms && <div className="paper-terms">{acceptedTerms}</div>}
      <section className="paper-signoff" style={{ display: "grid", gridTemplateColumns: "repeat(2, minmax(0, 1fr))", gap: "12mm", marginTop: "9mm" }}><div><Approval name={borrower} role="SIGNATURE OVER PRINTED NAME OF BORROWER" approved={borrowerApproved} /><p>Signed in the Presence of</p><WitnessLine witness={witnesses[0]} /></div><div><Approval name={comaker} role="SIGNATURE OVER PRINTED NAME OF CO-MAKER" approved={comakerApproved} /><p>Relationship: {comakerRelationship}</p><p>Signed in the Presence of</p><WitnessLine witness={witnesses[1]} /></div></section>
      <section className="notary-block"><p>REPUBLIC OF THE PHILIPPINES&nbsp;&nbsp;&nbsp; ( &nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp; ) S.S.</p><p>At the above stated locality, on this ______ day of __________________, 20____, before me personally appeared:</p><div className="notary-head"><span>Name</span><span>Comm. Cert. Number</span><span>Date</span><span>Place Issued</span></div><div className="notary-lines"><span>{borrower}</span><span></span><span></span><span></span></div><div className="notary-lines"><span>{comaker}</span><span></span><span></span><span></span></div><p>Known to me to be the same person who executed the foregoing instrument, who subscribed under oath the matters set forth in the application for loan appearing on the reverse side hereof and acknowledged the same to their free and voluntary act and deed.</p></section>
      <footer className="paper-footer"><span>Application No. {value(record.application_id)}</span><span>Terms version {value(borrowerAgreement?.terms_version)}</span></footer>
    </article>
  </div>, document.body);
}

function Approval({ name, role, approved }: { name: string; role: string; approved: boolean }) {
  return <div className="paper-approval" style={{ minWidth: 0, display: "flex", flexDirection: "column", justifyContent: "flex-end", gap: ".3mm", padding: "1mm", border: 0, borderTop: "1px solid #333", textAlign: "center", overflowWrap: "anywhere" }}><strong style={{ minHeight: "2mm", fontSize: "6.6pt", fontWeight: 600 }}>{name}</strong>{approved && <b style={{ color: "#14532d", fontSize: "6.3pt", letterSpacing: ".05em" }}>APPROVED</b>}<span style={{ fontSize: "6pt" }}>{role}</span></div>;
}

function WitnessLine({ witness }: { witness?: ConsentEvidenceRecord }) {
  return <div className="paper-witness" style={{ display: "flex", flexDirection: "column", justifyContent: "flex-end", minHeight: "7mm", borderTop: 0, textAlign: "center" }}><span style={{ minHeight: "2mm", fontSize: "6.3pt" }}>{witness?.subject_name ?? witness?.subject_reference ?? ""}</span><div style={{ borderTop: "1px solid #333" }} /><small style={{ fontSize: "5.5pt" }}>Witness</small></div>;
}

function loanTypeChecked(loanLabel: string, category: string) {
  const product = loanLabel.toLowerCase();
  if (category.startsWith("Production")) return product.includes("production");
  if (category.startsWith("Consumption")) return product.includes("consumption") || product.includes("livelihood");
  if (category.startsWith("Construction")) return product.includes("construction") || product.includes("provident");
  if (category.startsWith("Micro")) return product.includes("micro");
  return product.includes("real estate") || product.includes("real state");
}

const fieldCell: CSSProperties = { minWidth: 0, display: "flex", flexDirection: "column", justifyContent: "space-between", minHeight: "11mm", padding: "1mm", borderRight: "1px solid #222", fontSize: "5.6pt" };

# CSUCC Cooperative Loan System — Project Workflow Specification v1.0

**Reference:** `docs/approval-workflow/PROJECT_WORKFLOW_POLICY.md`

This document records the workflow configuration used by this software project. It supports development and presentation using synthetic records; it is not a CSUCC board resolution or an institutional lending policy.

## Requirements review

- Required identity, payslip, Employer Certification, applicable collateral documents, and the co-maker's valid ID must be submitted and verified.
- Document verification is automated. Each uploaded file is read with OCR on the cooperative's server and checked that it is the required kind of document (it does not validate identity details or authenticity). A matching file is recorded as verified by the "Automated Document Verification" system account; an unreadable or mismatched file is returned to the member for replacement with a reason.
- When every document is verified and the borrower consent, co-maker consent and witness names are complete, the application is automatically forwarded to CRECOM. Eligibility limits (loan amount range, membership tenure, required documents) are enforced when the member submits. Staff may still review, request replacements, or return an application manually.
- Borrower consent is required for all applicants. When enabled in the
  approved workflow policy, co-maker consent is required for both Regular and
  Associate Members.
- The borrower submits the consent through the application's OTP-verified flow. Paper evidence is also enabled in the project configuration.
- Two witness names are recorded with the borrower's submission for this project workflow.

## Committee review

- CRECOM has three reviewers: two members and one chairperson. All three must approve.
- One BOD chairperson reviews every application after CRECOM.
- The Super Admin records the final decision after the required committee decisions, matching the activation function used by this project.
- All assigned reviewers must respond. A rejection blocks final approval.

## Use in this project

Use this file as the project workflow reference in the policy draft and activation settings. The workflow is implemented for synthetic project records and does not represent authority to issue or approve real loans.

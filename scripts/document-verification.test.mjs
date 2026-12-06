// Synthetic documents only. Renders sample files locally and checks that OCR
// and classification send each one to the right outcome.
// Run: node scripts/document-verification.test.mjs
import assert from "node:assert/strict";
import { createCanvas } from "@napi-rs/canvas";
import { classify } from "./document-verification/classifier.mjs";
import { closeReader, readDocument, UnreadableFileError } from "./document-verification/reader.mjs";

function picture(lines, { width = 1400, rotate = 0, size = 44 } = {}) {
  const height = 120 + lines.length * (size + 26);
  const page = createCanvas(width, height), g = page.getContext("2d");
  g.fillStyle = "#fff"; g.fillRect(0, 0, width, height); g.fillStyle = "#111"; g.font = `${size}px sans-serif`;
  lines.forEach((line, index) => g.fillText(line, 60, 100 + index * (size + 26)));
  if (!rotate) return page.toBuffer("image/png");
  const turned = createCanvas(height, width), t = turned.getContext("2d");
  t.translate(height / 2, width / 2); t.rotate((rotate * Math.PI) / 180); t.drawImage(page, -width / 2, -height / 2);
  return turned.toBuffer("image/jpeg");
}

// Minimal single-page PDF with real text, like an exported certificate.
function textPdf(lines) {
  const stream = `BT /F1 14 Tf 72 740 Td 18 TL ${lines.map(line => `(${line.replace(/[()\\]/g, "\\$&")}) Tj T*`).join(" ")} ET`;
  const objects = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
    "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
    `<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"];
  let body = "%PDF-1.4\n"; const offsets = [];
  objects.forEach((object, index) => { offsets.push(body.length); body += `${index + 1} 0 obj\n${object}\nendobj\n`; });
  const xref = body.length;
  body += `xref\n0 ${objects.length + 1}\n0000000000 65535 f \n${offsets.map(o => `${String(o).padStart(10, "0")} 00000 n \n`).join("")}`;
  body += `trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF`;
  return Buffer.from(body, "latin1");
}

const id = ["REPUBLIC OF THE PHILIPPINES", "LAND TRANSPORTATION OFFICE", "DRIVER'S LICENSE", "Last Name, First Name, Middle Name", "SAMPLE, JUAN DEMO", "Date of Birth 1990/01/01   Sex M", "License No. X00-00-000000"];
const schoolId = ["SAMPLE STATE UNIVERSITY", "STUDENT ID", "Name: Demo Sample", "ID No. 2026-0001", "Signature"];
const payslip = ["ACME DEMO CORPORATION", "PAYSLIP", "Pay Period: Nov 1 - Nov 15, 2026", "Basic Pay 15,000.00", "Gross Pay 16,200.00", "Total Deductions 2,100.00", "Net Pay 14,100.00"];
const coe = ["CERTIFICATE OF EMPLOYMENT", "This is to certify that Demo Sample is currently employed", "with Acme Demo Corporation as Office Clerk since March 2020.", "Employment status: Regular", "Issued upon the request of the employee for whatever legal purpose.", "Human Resources Department"];
const title = ["Republic of the Philippines", "TRANSFER CERTIFICATE OF TITLE", "TCT No. T-000000", "Registered Owner: Demo Sample", "Lot No. 5, Block 2, 240 square meters", "Registry of Deeds"];

const cases = [
  ["driver's license as Valid ID", picture(id), "image/png", "validId", "verified"],
  ["sideways ID photo", picture(id, { rotate: 90 }), "image/jpeg", "validId", "verified"],
  ["school ID as co-maker ID", picture(schoolId), "image/png", "coMakerId", "verified"],
  ["payslip", picture(payslip), "image/png", "payslip", "verified"],
  ["employer certification PDF", textPdf(coe), "application/pdf", "employerCertification", "verified"],
  ["land title as collateral", picture(title), "image/png", "collateral", "verified"],
  ["ID uploaded as payslip", picture(id), "image/png", "payslip", "needs_replacement"],
  ["blank image", picture([" "]), "image/png", "validId", "needs_replacement"],
];

let failed = 0;
for (const [name, bytes, type, kind, expected] of cases) {
  const started = Date.now();
  const read = await readDocument(bytes, type, kind);
  const ok = read.result.outcome === expected;
  if (!ok) failed++;
  console.log(`${ok ? "PASS" : "FAIL"} ${name}: ${read.result.outcome}${read.result.reason ? ` — ${read.result.reason}` : ""} (${Date.now() - started} ms, ${read.source})`);
}
await assert.rejects(readDocument(Buffer.from("not an image"), "image/png", "validId"), UnreadableFileError);
await assert.rejects(readDocument(Buffer.from("%PDF-broken"), "application/pdf", "validId"), UnreadableFileError);
console.log("PASS corrupt files are reported as unreadable");

// Classifier-only edge cases.
assert.equal(classify("PAYSLIP gross pay net pay deductions philhealth pag-ibig", "payslip").outcome, "verified");
assert.equal(classify("Certificate of Employment ... monthly salary 20,000 ... net pay", "employerCertification").outcome, "verified");
assert.match(classify("PAYSLIP gross pay net pay", "employerCertification").reason, /looks like a Pay Slip/);
assert.equal(classify("UMID Unified Multi-Purpose ID", "coMakerId").outcome, "verified");
console.log("PASS classifier edge cases");

await closeReader();
if (failed) { console.error(`${failed} case(s) failed`); process.exitCode = 1; }

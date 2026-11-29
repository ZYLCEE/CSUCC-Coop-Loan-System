"use client";

import { useEffect, useRef, useState } from "react";
import { documentsFileRequest, documentsRequest } from "@/lib/documentWorkspaceRequest";
import { Button } from "@/components/ui/Button";

type Props = { id: string; versionId: string | null; kind: string; reviewId: string | null; reviewStatus: string; canReview: boolean; onAutoVerified: () => Promise<void> };
type CheckResult = { message: string; detail: string; tone: "neutral" | "warning" | "success" };

const signals: Record<string, { label: string; patterns: RegExp[] }> = {
  validId: { label: "Valid ID", strong: [/\bpassport\b/i,/\bdriver'?s license\b/i,/\b(umid|philsys|national id)\b/i,/\b(valid id|identification card|identity card)\b/i,/\b(philippine identification|unified multi.?purpose id)\b/i,/\b(sss|gsis)\b/i,/\bprofessional regulation commission\b/i,/\b(prc|tin)\s*(id|card|identification)\b/i], patterns: [/republic of the philippines/i,/date of birth/i,/date of issue/i,/date of expiry/i] },
  payslip: { label: "Pay Slip", strong: [/\bpay\s*slip\b/i,/\bpayslip\b/i,/\bpayroll statement\b/i], patterns: [/gross pay/i,/net pay/i,/earnings/i,/deductions/i,/pay period/i,/salary/i] },
  employerCertification: { label: "Employer Certification", strong: [/certificate of employment/i,/employment certification/i], patterns: [/currently employed/i,/position/i,/date hired/i,/human resources/i,/employment status/i] },
  collateral: { label: "Collateral Document", strong: [/land title/i,/tax declaration/i,/certificate of title/i,/vehicle registration/i,/official receipt/i], patterns: [/collateral/i,/title number/i,/property description/i,/lot number/i,/registered owner/i] },
};

function classify(text: string, expected: string): CheckResult {
  const clean = text.replace(/\s+/g, " ").trim();
  const ranked = Object.entries(signals).map(([key, entry]) => ({ key, label: entry.label, strong: entry.strong.some(pattern => pattern.test(clean)), count: entry.patterns.filter(pattern => pattern.test(clean)).length })).sort((a, b) => Number(b.strong) - Number(a.strong) || b.count - a.count);
  const best = ranked[0];
  const expectedLabel = signals[expected]?.label;
  if (!best || (!best.strong && best.count < 1)) return { message: clean.length < 20 ? "Could not read enough text" : "Document type is unclear", detail: "No recognizable document type was detected. Please inspect the original.", tone: "warning" };
  if (best.key === expected && (best.strong || clean.length >= 20 && best.count >= 2)) return { message: `Looks consistent with ${expectedLabel}`, detail: "The document category matched the selected requirement.", tone: "success" };
  if (!best.strong && (clean.length < 20 || best.count < 2)) return { message: "Document type is uncertain", detail: `Some text resembles ${best.label}; inspect the original to confirm it meets the ${expectedLabel ?? "document"} requirement.`, tone: "warning" };
  return { message: `May be a ${best.label}`, detail: `This does not appear to match the ${expectedLabel ?? "expected"} requirement. Inspect the original; OCR can misread documents.`, tone: "warning" };
}

async function extractText(blob: Blob, mime: string, progress: (value: string) => void): Promise<{ text: string; confidence: number | null }> {
  progress("Loading local OCR engine…");
  const { createWorker } = await import("tesseract.js");
  const worker = await createWorker("eng", 1, {
    workerPath: "/document-check/worker.min.js",
    langPath: "/document-check/lang",
    corePath: "/document-check/core",
    logger: event => { if (event.status === "recognizing text") progress(`Reading document… ${Math.round((event.progress ?? 0) * 100)}%`); },
  });
  try {
    let pages: HTMLCanvasElement[] = [];
    if (mime === "application/pdf" || blob.type === "application/pdf") {
      const pdfjs = await import("pdfjs-dist");
      pdfjs.GlobalWorkerOptions.workerSrc = "/document-check/pdf.worker.min.mjs";
      const pdf = await pdfjs.getDocument({ data: await blob.arrayBuffer() }).promise;
      const count = Math.min(pdf.numPages, 3);
      const pageText: string[] = [];
      const pdfPages = [];
      for (let pageNumber = 1; pageNumber <= count; pageNumber++) {
        progress(`Preparing page ${pageNumber} of ${count}…`);
        const page = await pdf.getPage(pageNumber);
        pageText.push((await page.getTextContent()).items.map(item => "str" in item ? item.str : "").join(" "));
        pdfPages.push(page);
      }
      const embedded = pageText.join(" ").trim();
      if (embedded.length >= 40) return { text: embedded, confidence: null };
      for (let index = 0; index < pdfPages.length; index++) {
        const page = pdfPages[index];
        progress(`Preparing page ${index + 1} of ${count}…`);
        const viewport = page.getViewport({ scale: Math.min(2, 1600 / page.getViewport({ scale: 1 }).width) });
        const canvas = document.createElement("canvas");
        canvas.width = Math.ceil(viewport.width); canvas.height = Math.ceil(viewport.height);
        await page.render({ canvas, canvasContext: canvas.getContext("2d")!, viewport }).promise;
        pages.push(canvas);
      }
    } else {
      const image = await createImageBitmap(blob);
      const canvas = document.createElement("canvas");
      const scale = Math.min(1, 2200 / Math.max(image.width, image.height));
      canvas.width = Math.round(image.width * scale); canvas.height = Math.round(image.height * scale);
      canvas.getContext("2d")!.drawImage(image, 0, 0, canvas.width, canvas.height);
      image.close(); pages = [canvas];
    }
    const chunks: string[] = [];
    const confidences: number[] = [];
    for (const page of pages) {
      const result = await worker.recognize(page);
      chunks.push(result.data.text);
      confidences.push(result.data.confidence);
    }
    return { text: chunks.join(" "), confidence: confidences.length ? confidences.reduce((sum, value) => sum + value, 0) / confidences.length : null };
  } finally { await worker.terminate(); }
}

export default function DocumentTypeSuggestion({ id, versionId, kind, reviewId, reviewStatus, canReview, onAutoVerified }: Props) {
  const [result, setResult] = useState<CheckResult | null>(null);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState("");
  const [error, setError] = useState("");
  const attempted = useRef(false);
  const run = async (automatic = false) => {
    setBusy(true); setError(""); setResult(null); setProgress("Opening secure document link…");
    try {
      const params = new URLSearchParams({ kind: "member", id });
      if (versionId) params.set("versionId", versionId);
      setProgress("Loading document securely…");
      const file = await documentsFileRequest(params.toString(), AbortSignal.timeout(45000));
      const blob = file.blob;
      const mime = file.contentType || blob.type;
      if (!mime.startsWith("image/") && mime !== "application/pdf") throw new Error("Automatic checking supports image and PDF documents. Review this file manually.");
      const extracted = await extractText(blob, mime, setProgress);
      const suggestion = classify(extracted.text, kind);
      if (extracted.confidence !== null && extracted.confidence < 35 && suggestion.tone !== "success") {
        suggestion.message = "Text is difficult to read";
        suggestion.detail = "OCR confidence is low. Review the original manually; the automatic check cannot determine whether it is correct.";
        suggestion.tone = "warning";
      }
      if (automatic && suggestion.tone === "success" && canReview && reviewStatus !== "verified" && reviewStatus !== "needs_replacement") {
        await documentsRequest("", { method: "POST", body: JSON.stringify({ operation: "auto_review", documentId: id, versionId, expectedReviewId: reviewId, detectedKind: kind }) });
        suggestion.message = `${suggestion.message} · Verified automatically`;
        suggestion.detail = "The document type matched this requirement. The review event was recorded under your administrator account.";
        setResult(suggestion);
        await onAutoVerified();
      }
      setResult(suggestion);
    } catch (cause) {
      setError(cause instanceof Error ? cause.message : "Automatic checking is unavailable. Review the document manually.");
    } finally { setBusy(false); setProgress(""); }
  };
  useEffect(() => {
    if (!attempted.current) { attempted.current = true; void run(true); }
  // A document version is checked once when opened; parent refreshes do not re-run it.
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [id, versionId]);
  return <section aria-label="Automatic document type suggestion" className="mb-4 rounded-lg border border-portal-border p-4">
    <div className="flex flex-wrap items-center justify-between gap-3"><div><h3 className="text-label font-semibold">Automatic document check</h3><p className="mt-1 text-caption text-portal-secondary">Checks the document category when opened. A clear match is automatically recorded as verified; unclear results stay pending.</p></div><Button size="compact" variant="secondary" disabled={busy} loading={busy} onClick={() => void run()}>{busy ? "Checking…" : "Check again"}</Button></div>
    {progress && <p role="status" className="mt-3 text-support text-portal-secondary">{progress}</p>}
    {error && <p role="alert" className="mt-3 text-support text-status-warning">{error}</p>}
    {result && <div role="status" className="mt-3 space-y-1"><p className={result.tone === "success" ? "text-support font-medium text-status-success" : "text-support font-medium text-status-warning"}>{result.message}</p><p className="text-caption text-portal-secondary">{result.detail}</p></div>}
    <p className="mt-3 text-caption text-portal-secondary">Processing is in your browser. OCR text is not saved or sent to an AI service. This checks document type only; it does not validate identity details or authenticity. Inspect the original. Unclear or mismatched files remain pending.</p>
  </section>;
}

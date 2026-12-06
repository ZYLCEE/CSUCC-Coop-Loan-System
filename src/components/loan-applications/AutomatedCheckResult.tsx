"use client";

import { useEffect, useState } from "react";
import { documentsRequest } from "@/lib/documentWorkspaceRequest";
import { documentKindLabels, type DocumentKind } from "@/lib/documentWorkspace";
import { documentDate } from "@/components/documents/documentPresentation";

type Check = { outcome: "verified" | "needs_replacement" | "error"; detected_kind: string | null; reason: string | null; ocr_confidence: number | null; attempts: number; checked_at: string };

// Shows the server's automated verification result for one file version.
export default function AutomatedCheckResult({ id, versionId, reviewStatus }: { id: string; versionId: string | null; reviewStatus: string }) {
  const [check, setCheck] = useState<Check | null | undefined>(undefined);
  const [error, setError] = useState("");
  useEffect(() => {
    let active = true;
    const params = new URLSearchParams({ operation: "auto_check", id });
    if (versionId) params.set("versionId", versionId);
    void documentsRequest<{ check: Check | null }>(params.toString())
      .then(result => { if (active) setCheck(result.check); })
      .catch(cause => { if (active) { setCheck(null); setError(cause instanceof Error ? cause.message : "The automated check result is unavailable."); } });
    return () => { active = false; };
  }, [id, versionId, reviewStatus]);

  let tone = "text-portal-secondary", message = "Checking…", detail = "";
  if (error) { tone = "text-status-warning"; message = error; }
  else if (check === null) {
    message = reviewStatus === "to_review" ? "Waiting for automated check" : "Reviewed by staff";
    detail = reviewStatus === "to_review" ? "Uploaded files are usually checked within a minute." : "";
  } else if (check?.outcome === "verified") {
    tone = "text-status-success"; message = "Verified automatically";
    detail = "The document matched this requirement.";
  } else if (check?.outcome === "needs_replacement") {
    tone = "text-status-warning"; message = "Replacement requested automatically";
    detail = check.reason ?? "";
  } else if (check?.outcome === "error") {
    tone = "text-status-warning";
    message = check.attempts >= 3 ? "Automatic check failed; review manually" : "Automatic check will retry";
    detail = check.reason ?? "";
  }
  const detected = check?.detected_kind && check.outcome === "needs_replacement" ? documentKindLabels[check.detected_kind as DocumentKind] : null;
  return <section aria-label="Automated document check" className="mb-4 rounded-lg border border-portal-border p-4">
    <h3 className="text-label font-semibold">Automated document check</h3>
    <p role="status" className={`mt-2 text-support font-medium ${tone}`}>{message}</p>
    {detail && <p className="mt-1 text-caption text-portal-secondary">{detail}</p>}
    {detected && <p className="mt-1 text-caption text-portal-secondary">Detected: {detected}</p>}
    {check && <p className="mt-1 text-caption text-portal-secondary">Checked {documentDate(check.checked_at, true)}{check.ocr_confidence !== null ? ` · OCR confidence ${Math.round(check.ocr_confidence)}%` : ""}</p>}
    <p className="mt-3 text-caption text-portal-secondary">Every uploaded file is read on the cooperative&apos;s server and identified by type. This confirms the kind of document only, not identity details or authenticity.</p>
  </section>;
}

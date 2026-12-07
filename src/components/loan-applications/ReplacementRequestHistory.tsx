"use client";

import { useEffect, useState } from "react";
import { Badge } from "@/components/ui/StatusBadge";
import { documentsRequest } from "@/lib/documentWorkspaceRequest";
import { documentKindLabels, type DocumentKind } from "@/lib/documentWorkspace";
import { documentDate } from "@/components/documents/documentPresentation";

type ReplacementRequest = {
  id: string; document_kind: string; stage: string; requested_by_name: string; reason: string;
  requested_at: string; deadline_at: string; reminders_sent: number; last_reminder_at: string | null;
  status: "open" | "replaced" | "cancelled" | "closed"; resolved_at: string | null;
};

const statusLabels: Record<ReplacementRequest["status"], { label: string; tone: "warning" | "success" | "danger" | "neutral" }> = {
  open: { label: "Waiting for member", tone: "warning" },
  replaced: { label: "Replaced", tone: "success" },
  cancelled: { label: "Application cancelled", tone: "danger" },
  closed: { label: "Closed", tone: "neutral" },
};

// Committee requests for a member to replace a document. Handled
// automatically: reminders after 1 and 2 days, cancellation after 3 days.
export default function ReplacementRequestHistory({ applicationUuid, refreshKey }: { applicationUuid: string; refreshKey?: string }) {
  const [requests, setRequests] = useState<ReplacementRequest[] | null>(null);
  const [error, setError] = useState("");
  useEffect(() => {
    let active = true;
    void documentsRequest<{ requests: ReplacementRequest[] }>(new URLSearchParams({ operation: "replacement_requests", applicationId: applicationUuid }).toString())
      .then(result => { if (active) { setRequests(result.requests); setError(""); } })
      .catch(cause => { if (active) setError(cause instanceof Error ? cause.message : "Replacement requests are unavailable."); });
    return () => { active = false; };
  }, [applicationUuid, refreshKey]);

  if (error) return <p role="alert" className="text-caption text-status-warning">{error}</p>;
  if (!requests?.length) return null;
  return <section aria-label="Committee replacement requests" className="space-y-2">
    <h3 className="text-label font-semibold">Committee replacement requests</h3>
    <ul className="divide-y divide-portal-border rounded-lg border border-portal-border">
      {requests.map(item => {
        const status = statusLabels[item.status];
        const reminders = item.reminders_sent === 0 ? "No reminders sent yet" : item.reminders_sent === 1 ? "1 reminder sent" : "2 reminders sent";
        return <li key={item.id} className="space-y-1 px-3 py-2 text-support">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <p className="font-semibold">{documentKindLabels[item.document_kind as DocumentKind] ?? item.document_kind}</p>
            <Badge tone={status.tone}>{status.label}</Badge>
          </div>
          <p className="break-words">{item.reason}</p>
          <p className="text-caption text-portal-secondary">
            Requested by {item.requested_by_name} ({item.stage}) · {documentDate(item.requested_at, true)}
            {item.status === "open" ? ` · Deadline ${documentDate(item.deadline_at, true)} · ${reminders}` : item.resolved_at ? ` · ${status.label} ${documentDate(item.resolved_at, true)}` : ""}
          </p>
        </li>;
      })}
    </ul>
  </section>;
}

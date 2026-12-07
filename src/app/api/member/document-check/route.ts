// Checks a loan document a member has selected in the member app, before they
// can continue. The file is read with OCR on this server and is not stored.
// Submitted documents are still checked again by the automated worker.
import path from "node:path";
import { pathToFileURL } from "node:url";
import { createClient } from "@supabase/supabase-js";

export const runtime = "nodejs";
// OCR on a large scan can take a while, especially on a cold start when hosted.
export const maxDuration = 60;

type Reader = {
  readDocument(bytes: Buffer, contentType: string, kind: string): Promise<{ result: { outcome: "verified" | "needs_replacement"; detectedKind: string | null; reason: string | null } }>;
  supportedTypes: Set<string>;
  UnreadableFileError: new (...args: unknown[]) => Error;
};
// The OCR reader is shared with the verification worker. It is loaded by Node
// at runtime instead of being bundled, because it uses native and
// worker-thread code that the bundler cannot package.
let loaded: Promise<[Reader, { documentLabels: Record<string, string> }]> | null = null;
const loadReader = () => loaded ??= Promise.all([
  import(/* turbopackIgnore: true */ /* webpackIgnore: true */ pathToFileURL(path.join(process.cwd(), "scripts", "document-verification", "reader.mjs")).href),
  import(/* turbopackIgnore: true */ /* webpackIgnore: true */ pathToFileURL(path.join(process.cwd(), "scripts", "document-verification", "classifier.mjs")).href),
]);

const kinds = new Set(["validId", "payslip", "employerCertification", "collateral", "coMakerId"]);
const maxBytes = 10 * 1024 * 1024;
const recent = new Map<string, number[]>();

function allowedOrigin(origin: string | null) {
  if (!origin) return null;
  const configured = [process.env.COOP_MEMBER_APP_URL, ...(process.env.COOP_MEMBER_APP_ORIGINS ?? "").split(",")]
    .map(value => { try { return value ? new URL(value.trim()).origin : null; } catch { return null; } })
    .filter(Boolean);
  try {
    const url = new URL(origin);
    if (configured.includes(url.origin)) return url.origin;
    // Local development: the Flutter web server runs on its own localhost port.
    if (url.protocol === "http:" && ["localhost", "127.0.0.1"].includes(url.hostname)) return url.origin;
  } catch { /* invalid origin */ }
  return null;
}

function headers(request: Request) {
  const origin = allowedOrigin(request.headers.get("origin"));
  return {
    "Cache-Control": "no-store",
    ...(origin ? { "Access-Control-Allow-Origin": origin, Vary: "Origin", "Access-Control-Allow-Headers": "authorization, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS", "Access-Control-Max-Age": "600" } : {}),
  };
}
const reply = (request: Request, body: unknown, status = 200) => Response.json(body, { status, headers: headers(request) });

export async function OPTIONS(request: Request) {
  return new Response(null, { status: 204, headers: headers(request) });
}

export async function POST(request: Request) {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL, secret = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !secret) return reply(request, { error: "Document checking is unavailable." }, 503);
  const token = request.headers.get("authorization")?.match(/^Bearer (.+)$/)?.[1];
  if (!token) return reply(request, { error: "Sign in to continue." }, 401);
  const service = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: { user }, error } = await service.auth.getUser(token);
  if (error || !user) return reply(request, { error: "Your session expired. Sign in again." }, 401);
  const member = await service.from("members").select("status").eq("user_id", user.id).maybeSingle();
  if (member.error || member.data?.status !== "active") return reply(request, { error: "An active member account is required." }, 403);

  // At most 40 checks per member every 10 minutes.
  const now = Date.now(), window = (recent.get(user.id) ?? []).filter(time => now - time < 600_000);
  if (window.length >= 40) return reply(request, { error: "Too many document checks. Wait a few minutes and try again." }, 429);
  recent.set(user.id, [...window, now]);

  if (Number(request.headers.get("content-length") ?? 0) > maxBytes + 64 * 1024) return reply(request, { error: "Choose a file of up to 10 MB." }, 413);
  let form: FormData;
  try { form = await request.formData(); } catch { return reply(request, { error: "The document could not be received. Try again." }, 400); }
  const kind = String(form.get("kind") ?? ""), file = form.get("file");
  if (!kinds.has(kind)) return reply(request, { error: "Choose a supported document requirement." }, 400);
  if (!(file instanceof Blob) || file.size < 1 || file.size > maxBytes) return reply(request, { error: "Choose a file of up to 10 MB." }, 400);
  const [{ readDocument, supportedTypes, UnreadableFileError }, { documentLabels }] = await loadReader();
  const label = documentLabels[kind];
  const contentType = file.type.toLowerCase().replace("image/jpg", "image/jpeg");
  if (!supportedTypes.has(contentType)) {
    return reply(request, { outcome: "needs_replacement", detectedKind: null, reason: `This file type cannot be checked. Please choose the ${label} as a JPG, PNG or PDF.` });
  }
  try {
    const read = await readDocument(Buffer.from(await file.arrayBuffer()), contentType, kind);
    const { outcome, detectedKind, reason } = read.result;
    return reply(request, { outcome, detectedKind, reason, label });
  } catch (cause) {
    if (cause instanceof UnreadableFileError) {
      return reply(request, { outcome: "needs_replacement", detectedKind: null, reason: `We could not open this file. Please choose a clear JPG, PNG or PDF of the ${label}.` });
    }
    console.error("[document-check]", cause);
    return reply(request, { error: "The document could not be checked right now. Try again." }, 503);
  }
}

// Runs the automated document verification on demand, for hosts that cannot
// keep the background worker running (such as Vercel). One call:
//  - reads newly submitted or replaced documents with OCR,
//  - forwards applications whose documents are all verified to CRECOM,
//  - sends replacement reminders and cancels overdue applications.
// The member app calls this right after a submission or upload. A daily Vercel
// cron job (vercel.json) also calls it so reminders run without new uploads.
// Every step is the same database-guarded work the worker does, so a call
// that finds nothing to do changes nothing.
import path from "node:path";
import { pathToFileURL } from "node:url";
import { createClient, type SupabaseClient } from "@supabase/supabase-js";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";
// Reading several scans with OCR, including a cold start, can take minutes.
export const maxDuration = 300;

type Worker = {
  ensureActor(client: SupabaseClient): Promise<string>;
  runOnce(client: SupabaseClient): Promise<void>;
};
// Loaded by Node at runtime, like the document check, because the OCR reader
// uses native and worker-thread code that the bundler cannot package.
let loaded: Promise<Worker> | null = null;
const loadWorker = () => loaded ??= import(/* turbopackIgnore: true */ /* webpackIgnore: true */
  pathToFileURL(path.join(process.cwd(), "scripts", "document-verification-worker.mjs")).href) as Promise<Worker>;

// Stop starting new passes after this long so the call ends before the limit.
const BUDGET_MS = 240_000;

function allowedOrigin(origin: string | null) {
  if (!origin) return null;
  const configured = [process.env.COOP_MEMBER_APP_URL, ...(process.env.COOP_MEMBER_APP_ORIGINS ?? "").split(",")]
    .map(value => { try { return value ? new URL(value.trim()).origin : null; } catch { return null; } })
    .filter(Boolean);
  try {
    const url = new URL(origin);
    if (configured.includes(url.origin)) return url.origin;
    if (url.protocol === "http:" && ["localhost", "127.0.0.1"].includes(url.hostname)) return url.origin;
  } catch { /* invalid origin */ }
  return null;
}
function headers(request: Request) {
  const origin = allowedOrigin(request.headers.get("origin"));
  return {
    "Cache-Control": "no-store",
    ...(origin ? { "Access-Control-Allow-Origin": origin, Vary: "Origin", "Access-Control-Allow-Headers": "authorization, content-type", "Access-Control-Allow-Methods": "GET, POST, OPTIONS", "Access-Control-Max-Age": "600" } : {}),
  };
}
const reply = (request: Request, body: unknown, status = 200) => Response.json(body, { status, headers: headers(request) });

export async function OPTIONS(request: Request) {
  return new Response(null, { status: 204, headers: headers(request) });
}

async function run(request: Request) {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL, secret = process.env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !secret) return reply(request, { error: "Automated verification is unavailable." }, 503);
  if (process.env.DOCUMENT_VERIFICATION_ON_DEMAND === "off") return reply(request, { skipped: true });
  const token = request.headers.get("authorization")?.match(/^Bearer (.+)$/)?.[1];
  if (!token) return reply(request, { error: "Sign in to continue." }, 401);
  const client = createClient(url, secret, { auth: { persistSession: false, autoRefreshToken: false } });
  // Vercel cron sends the CRON_SECRET; anyone else must be a signed-in user.
  const cron = !!process.env.CRON_SECRET && token === process.env.CRON_SECRET;
  if (!cron) {
    const { data, error } = await client.auth.getUser(token);
    if (error || !data.user) return reply(request, { error: "Sign in to continue." }, 401);
  }
  const worker = await loadWorker();
  await worker.ensureActor(client);
  const started = Date.now();
  let passes = 0;
  // Each pass takes up to five documents; keep going while there is work.
  while (Date.now() - started < BUDGET_MS) {
    const queue = await client.rpc("automation_document_queue", { p_limit: 1 });
    await worker.runOnce(client);
    passes++;
    if (queue.error || !queue.data?.length) break;
  }
  return reply(request, { ok: true, passes });
}

export async function POST(request: Request) {
  try { return await run(request); }
  catch (error) {
    console.error("[document-verification] on-demand run failed:", error);
    return reply(request, { error: "Automated verification could not run. It will retry on the next upload." }, 500);
  }
}
// Vercel cron jobs use GET.
export const GET = POST;

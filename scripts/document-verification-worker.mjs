// Automated loan document verification.
//
// Every few seconds this worker:
//  1. reads each newly uploaded loan document (Valid ID, Pay Slip, Employer
//     Certification, Collateral Document, co-maker Valid ID) with local OCR,
//  2. records it as verified when it matches its requirement, or asks the
//     member for a replacement with a reason when it does not,
//  3. forwards applications whose documents and consent evidence are complete
//     to the three CRECOM reviewers.
//
// Results are recorded under the "Automated Document Verification" system
// account, created on first start. OCR runs on this server; files and text are
// not sent anywhere else, and the extracted text is not stored.
//
// Started automatically by the admin server (src/instrumentation.ts).
// Standalone: node scripts/document-verification-worker.mjs [--once]
import { existsSync } from "node:fs";
import { randomBytes } from "node:crypto";
import path from "node:path";
import { pathToFileURL, fileURLToPath } from "node:url";
import { createClient } from "@supabase/supabase-js";
import { checkedKinds, documentLabels } from "./document-verification/classifier.mjs";
import { closeReader, readDocument, supportedTypes, UnreadableFileError } from "./document-verification/reader.mjs";

const ACTOR_EMAIL = "document-automation@csucc-coop.invalid";
const ACTOR_PRIVILEGES = ["documents.review", "applications.verify", "applications.forward"];
const READ_TIMEOUT_MS = 120_000;
const log = (...parts) => console.log("[document-verification]", ...parts);
const warn = (...parts) => console.warn("[document-verification]", ...parts);

export async function ensureActor(client) {
  const found = await client.rpc("automation_actor_id");
  if (found.error) {
    throw new Error(found.error.code === "PGRST202"
      ? "Apply supabase/migrations/20261207100000_automated_document_verification.sql first."
      : `The automation account could not be checked: ${found.error.message}`);
  }
  if (found.data) return found.data;
  const settings = {
    app_metadata: { role: "admin", account_status: "active", system_account: "document_automation", admin_privileges: ACTOR_PRIVILEGES },
    user_metadata: { full_name: "Automated Document Verification" },
  };
  const created = await client.auth.admin.createUser({
    email: ACTOR_EMAIL, email_confirm: true,
    // Nobody signs in as this account; the password is never stored.
    password: randomBytes(48).toString("base64url"), ...settings,
  });
  if (created.data?.user) { log("Created the Automated Document Verification account."); return created.data.user.id; }
  // The account exists but was disabled or edited: restore its settings.
  for (let page = 1; page <= 20; page++) {
    const { data, error } = await client.auth.admin.listUsers({ page, perPage: 1000 });
    if (error) break;
    const user = data.users.find(item => item.email === ACTOR_EMAIL);
    if (user) {
      const updated = await client.auth.admin.updateUserById(user.id, { ...settings, ban_duration: "none" });
      if (updated.error) throw new Error(`The automation account could not be restored: ${updated.error.message}`);
      return user.id;
    }
    if (data.users.length < 1000) break;
  }
  throw new Error(`The automation account could not be created: ${created.error?.message ?? "unknown error"}`);
}

async function record(client, document, outcome, { detectedKind = null, reason = null, confidence = null, details = {} } = {}) {
  const saved = await client.rpc("automation_record_document_check", {
    p_document_id: document.document_id, p_version_id: document.version_id, p_outcome: outcome,
    p_detected_kind: detectedKind, p_reason: reason, p_confidence: confidence, p_details: details,
  });
  if (saved.error) {
    // A newer upload or a staff review got there first; the queue moves on.
    if (saved.error.code === "40001") return false;
    throw new Error(saved.error.message);
  }
  return true;
}

function withTimeout(promise, ms) {
  let timer;
  return Promise.race([promise, new Promise((_, reject) => { timer = setTimeout(() => reject(new Error("Reading the document timed out.")), ms); })])
    .finally(() => clearTimeout(timer));
}

export async function checkDocument(client, document) {
  const label = documentLabels[document.kind] ?? "document";
  const name = `${document.application_id} · ${label}`;
  if (!checkedKinds.has(document.kind)) {
    // Optional supporting files have no required form.
    await record(client, document, "verified", { details: { note: "Optional supporting document accepted without a type check." } });
    log(`${name}: optional file accepted.`);
    return;
  }
  const contentType = String(document.content_type ?? "").toLowerCase().replace("image/jpg", "image/jpeg");
  if (!supportedTypes.has(contentType)) {
    await record(client, document, "needs_replacement", {
      reason: `This file type cannot be checked. Please upload the ${label} as a JPG, PNG or PDF.`,
      details: { contentType },
    });
    log(`${name}: unsupported file type ${contentType}; replacement requested.`);
    return;
  }
  const download = await client.storage.from("loan-documents").download(document.storage_path);
  if (download.error || !download.data) {
    await record(client, document, "error", { reason: "The file could not be downloaded for checking.", details: { stage: "download" } });
    warn(`${name}: download failed (attempt ${document.attempts + 1}).`);
    return;
  }
  const bytes = Buffer.from(await download.data.arrayBuffer());
  let read;
  try {
    read = await withTimeout(readDocument(bytes, contentType, document.kind), READ_TIMEOUT_MS);
  } catch (error) {
    if (error instanceof UnreadableFileError) {
      await record(client, document, "needs_replacement", {
        reason: `We could not open this file. Please upload a clear JPG, PNG or PDF of the ${label}.`,
        details: { stage: "open" },
      });
      log(`${name}: file could not be opened; replacement requested.`);
      return;
    }
    await closeReader(); // Reset OCR after a timeout or crash.
    await record(client, document, "error", { reason: "The document could not be read automatically.", details: { stage: "ocr", message: String(error?.message ?? error).slice(0, 300) } });
    warn(`${name}: OCR failed (attempt ${document.attempts + 1}): ${error?.message ?? error}`);
    return;
  }
  const { outcome, detectedKind, reason, scores } = read.result;
  await record(client, document, outcome, {
    detectedKind, reason, confidence: read.confidence === null ? null : Math.round(read.confidence),
    details: { source: read.source, scores },
  });
  log(`${name}: ${outcome === "verified" ? "verified" : `replacement requested (${reason})`}`);
}

// Committee replacement requests: remind the member after 1 and 2 days, and
// cancel the application if the file is not replaced within 3 days.
const replacementMessages = {
  reminder: "reminder sent to the member",
  last_reminder: "last reminder sent to the member",
  cancelled: "cancelled — the requested document was not replaced within 3 days",
  replaced: "requested document replaced",
};
let replacementSetupWarned = false;
async function processReplacementRequests(client) {
  const result = await client.rpc("automation_process_replacement_requests", { p_limit: 50 });
  if (result.error) {
    // Not installed until 20261207120000_committee_document_replacement.sql is applied.
    if (result.error.code === "PGRST202" || /could not find the function/i.test(result.error.message)) {
      if (!replacementSetupWarned) warn("Replacement reminders are off until the committee document replacement migration is applied.");
      replacementSetupWarned = true;
      return;
    }
    throw new Error(`Replacement reminders are unavailable: ${result.error.message}`);
  }
  for (const item of result.data ?? []) {
    if (replacementMessages[item.result]) log(`${item.applicationId}: ${replacementMessages[item.result]}.`);
  }
}

let running = false;
export async function runOnce(client) {
  if (running) return;
  running = true;
  try {
    const queue = await client.rpc("automation_document_queue", { p_limit: 5 });
    if (queue.error) throw new Error(`The document queue is unavailable: ${queue.error.message}`);
    for (const document of queue.data ?? []) {
      try { await checkDocument(client, document); }
      catch (error) { warn(`${document.application_id}: ${error?.message ?? error}`); }
    }
    const forwarded = await client.rpc("automation_forward_ready_applications", { p_limit: 10 });
    if (forwarded.error) throw new Error(`Forwarding is unavailable: ${forwarded.error.message}`);
    for (const item of forwarded.data ?? []) {
      if (item.forwarded) log(`${item.applicationId}: all requirements verified; forwarded to CRECOM.`);
      else if (item.error) warn(`${item.applicationId}: could not be forwarded: ${item.error}`);
    }
    await processReplacementRequests(client);
  } finally {
    running = false;
  }
}

export async function startWorker({ intervalMs = 15_000, once = false, env = process.env } = {}) {
  const url = env.NEXT_PUBLIC_SUPABASE_URL ?? env.SUPABASE_URL, key = env.SUPABASE_SERVICE_ROLE_KEY;
  if (!url || !key) throw new Error("Set NEXT_PUBLIC_SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY to run automated document verification.");
  const client = createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });
  await ensureActor(client);
  if (once) { await runOnce(client); await closeReader(); return; }
  log(`Watching for uploaded loan documents every ${Math.round(intervalMs / 1000)} seconds.`);
  const tick = () => runOnce(client).catch(error => warn(error?.message ?? error));
  await tick();
  const timer = setInterval(tick, intervalMs);
  const stop = async () => { clearInterval(timer); await closeReader(); process.exit(0); };
  process.once("SIGINT", stop);
  process.once("SIGTERM", stop);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
  for (const file of [".env.local", ".env"]) {
    if (existsSync(path.join(root, file))) { try { process.loadEnvFile(path.join(root, file)); } catch { /* optional */ } }
  }
  startWorker({ once: process.argv.includes("--once") }).catch(error => {
    console.error("[document-verification]", error?.message ?? error);
    process.exitCode = 1;
  });
}

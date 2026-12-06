// Runs automated loan document verification alongside the admin server as a
// separate Node process (scripts/document-verification-worker.mjs), so OCR
// work never blocks page requests. Set DOCUMENT_VERIFICATION_WORKER=off to
// disable it, for example when the worker runs as its own service.
import { spawn, type ChildProcess } from "node:child_process";
import path from "node:path";

const state = globalThis as typeof globalThis & { documentVerificationWorker?: ChildProcess };

if (process.env.DOCUMENT_VERIFICATION_WORKER !== "off" && !state.documentVerificationWorker) {
  const start = () => {
    const child = spawn(process.execPath, [path.join(process.cwd(), "scripts", "document-verification-worker.mjs")], {
      env: process.env, stdio: "inherit", windowsHide: true,
    });
    state.documentVerificationWorker = child;
    child.on("exit", code => {
      if (state.documentVerificationWorker !== child) return;
      state.documentVerificationWorker = undefined;
      // Restart after an unexpected stop, e.g. a missing migration fixed later.
      if (code !== 0) setTimeout(start, 60_000).unref();
    });
  };
  start();
  const stop = () => state.documentVerificationWorker?.kill();
  process.once("exit", stop);
}

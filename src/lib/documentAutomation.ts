import { getSupabaseClient } from "./supabase";

let pending: Promise<boolean> | null = null;

/** Starts the automated document check and CRECOM forwarding on this server.
 * Used where the background worker cannot run (for example on Vercel).
 * Resolves true when a run finished, false when it could not run. */
export function runDocumentAutomation(): Promise<boolean> {
  return pending ??= (async () => {
    try {
      const { data } = await getSupabaseClient().auth.getSession();
      if (!data.session) return false;
      const response = await fetch("/api/automation/run", {
        method: "POST", headers: { Authorization: `Bearer ${data.session.access_token}` }, cache: "no-store",
      });
      return response.ok;
    } catch { return false; }
    finally { pending = null; }
  })();
}

// Non-mutating checks only. No passwords, grants, user tokens or service keys.
import { readFileSync, writeFileSync } from "node:fs";
const environment = Object.fromEntries(readFileSync(".env.local", "utf8").split(/\r?\n/).map(line => line.match(/^([A-Z_][A-Z_0-9]*)\s*=\s*(.*)$/)).filter(Boolean).map(([, key, value]) => [key, value.trim().replace(/^(['"])(.*)\1$/, "$2")]));
const project = "jhgsqvxlvwhrwpcekvpq";
const base = `https://${project}.supabase.co`;
if (environment.NEXT_PUBLIC_SUPABASE_URL !== base) throw new Error("Frontend project does not match the approved deployment target.");
const publicKey = environment.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? environment.NEXT_PUBLIC_SUPABASE_ANON_KEY;
if (!publicKey) throw new Error("The existing public client key is unavailable.");
const results = [];
for (const [name, options] of [
  ["missing-user-denied", { method:"POST", headers:{ apikey:publicKey, "Content-Type":"application/json" }, body:JSON.stringify({mode:"account-action-reason-capability"}) }],
  ["invalid-user-denied", { method:"POST", headers:{ apikey:publicKey, Authorization:"Bearer invalid-verification-token", "Content-Type":"application/json" }, body:JSON.stringify({mode:"account-action-reason-capability"}) }],
  ["localhost-cors", { method:"OPTIONS", headers:{ Origin:"http://localhost:3000", "Access-Control-Request-Method":"POST", "Access-Control-Request-Headers":"authorization,apikey,content-type,x-client-info" } }],
]) {
  const response = await fetch(`${base}/functions/v1/secure-admin-action`, { ...options, redirect:"error", signal:AbortSignal.timeout(20000) });
  results.push({ name, status:response.status, allowOrigin:response.headers.get("access-control-allow-origin") });
}
try {
  const response = await fetch("http://localhost:3000/super-admin/all-accounts", { redirect:"manual", signal:AbortSignal.timeout(20000) });
  results.push({name:"local-route-http-only",status:response.status});
} catch { results.push({name:"local-route-http-only",status:"unreachable-from-tool"}); }
const passed = results[0].status===401 && results[1].status===401 && results[2].status===200 && results[2].allowOrigin==="http://localhost:3000";
writeFileSync("docs/member-account-flow/post-deployment-http.json", JSON.stringify({ project, checkedAt:new Date().toISOString(), passed, authenticatedSuperAdminCapability:"requires existing Chrome session check", realOperationsPerformed:false, results }, null, 2));
console.log(JSON.stringify({passed,results,realOperationsPerformed:false}));
if (!passed) process.exitCode=1;

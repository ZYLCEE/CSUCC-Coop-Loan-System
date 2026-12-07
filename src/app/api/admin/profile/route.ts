import {portalActivityHeaders} from "@/lib/portalActivityServer";
import { createClient, type User } from "@supabase/supabase-js";
import { isActiveAdministrator } from "@/lib/adminPrivileges";
import { emailChangeFailure, validateEmailAddress, validateEmailChange, validatePasswordChange, validatePasswordUpdate, validateProfile } from "@/lib/profileModel";

const reply = (body: object, status = 200) => Response.json(body, { status, headers: { "Cache-Control": "no-store" } });
const fail = (error: string, status = 400) => reply({ error }, status);
const text = (value: unknown) => typeof value === "string" ? value : "";

export async function GET(request: Request) { return handle(request); }
export async function PUT(request: Request) { return handle(request); }
export async function POST(request: Request) { return handle(request); }
export async function PATCH(request: Request) { return handle(request); }

async function handle(request: Request) {
  try {
    const url = process.env.NEXT_PUBLIC_SUPABASE_URL, key = process.env.SUPABASE_SERVICE_ROLE_KEY;
    if (!url || !key) return fail("Server-side profile configuration is missing.", 503);
    const client = createClient(url,key,{auth:{persistSession:false,autoRefreshToken:false},global:{headers:portalActivityHeaders(request)}});
    const token = request.headers.get("authorization")?.match(/^Bearer (.+)$/)?.[1];
    if (!token) return fail("Sign in to manage your profile.", 401);
    const { data: { user }, error } = await client.auth.getUser(token);
    if (error || !user) return fail("Your session expired. Sign in again.", 401);
    if (!isActiveAdministrator(user)) return fail("An active administrator account is required.", 403);
    const audit = async (action: string, details: object) => {
      try {
        const result = await client.from("admin_activity_logs").insert({ actor_id: user.id, action_name: action, target_id: user.id, result: "success", details });
        return result.error ? "Your changes were saved, but the activity log is unavailable." : null;
      } catch { return "Your changes were saved, but the activity log is unavailable."; }
    };

    if (request.method === "POST" || request.method === "PATCH") {
      const changingEmail = request.method === "PATCH";
      if (changingEmail && user.app_metadata.role !== "super_admin") return fail("Only Super Admin can change their sign-in email here.", 403);
      const raw = await request.text();
      if (raw.length > 6000) return fail("Account update request is too large.");
      const body = JSON.parse(raw);
      const legacyVerification = !!body && typeof body === "object" && !Array.isArray(body) && "current" in body;
      const emailChange = changingEmail ? legacyVerification ? validateEmailChange(body) : validateEmailAddress(body) : null;
      const passwords = changingEmail ? null : legacyVerification ? validatePasswordChange(body) : validatePasswordUpdate(body);
      if (emailChange && emailChange.email === user.email?.toLowerCase()) return fail("Enter an email address different from your current sign-in email.");
      const publicKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ?? process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY;
      if (!publicKey) return fail("Account updates are not configured.", 503);
      // Older clients that still submit a current password retain the isolated verification path.
      const verifier = legacyVerification && user.email ? createClient(url, publicKey, { auth: { persistSession: false, autoRefreshToken: false } }) : null;
      if (legacyVerification) {
        if (!verifier || !user.email) return fail("This account cannot use password verification.", 403);
        const current = String(emailChange && "current" in emailChange ? emailChange.current : passwords && "current" in passwords ? passwords.current : "");
        const verified = await verifier.auth.signInWithPassword({ email: user.email, password: current });
        if (verified.error || verified.data.user?.id !== user.id) {
          if (verified.data.session) await verifier.auth.signOut({ scope: "local" });
          return fail(verified.error?.status === 429 ? "Too many attempts. Wait before retrying." : "Current password could not be verified.", verified.error?.status === 429 ? 429 : 401);
        }
      }
      try {
        const latest = await client.auth.getUser(token);
        if (latest.error || !isActiveAdministrator(latest.data.user)) return fail("Your account is no longer authorized.", 403);
        if (emailChange) {
          if (latest.data.user?.app_metadata.role !== "super_admin") return fail("Super Admin access is no longer available.", 403);
          if (latest.data.user.email !== user.email) return fail("Your sign-in email changed. Reload your profile and try again.", 409);
          // Update through the user's authenticated Auth endpoint so email confirmation remains enforced.
          const changed = legacyVerification
            ? await verifier!.auth.updateUser({ email: emailChange.email })
            : await updateAuthenticatedUser(url, publicKey, token, { email: emailChange.email });
          if (changed.error || !changed.data.user) {
            const failure = emailChangeFailure(changed.error as { code?: string; status?: number; message?: string } | null);
            return reply({ error: failure.error, code: failure.code }, failure.status);
          }
          const changedUser = changed.data.user as { email?: string; new_email?: string };
          const applied = changedUser.email?.toLowerCase() === emailChange.email;
          return reply({ success: true, email: changedUser.email ?? user.email,
            pendingEmail: applied ? null : emailChange.email, confirmationRequired: !applied,
            warning: await audit(applied ? "change-own-email" : "request-own-email-change", {}) });
        }
        const updated = legacyVerification
          ? await verifier!.auth.updateUser({ password: passwords!.next, current_password: "current" in passwords! ? String(passwords!.current) : "" })
          : await updateAuthenticatedUser(url, publicKey, token, { password: passwords!.next });
        if (updated.error) return fail((updated.error as { code?: string }).code === "same_password" ? "Choose a password different from the current password." : "Password could not be updated. Check the password requirements and retry.");
      } finally { if (verifier) await verifier.auth.signOut({ scope: "local" }).catch(() => {}); }
      return reply({ success: true, warning: await audit("change-own-password", {}) });
    }

    const linked = await client.from("members").select("id,first_name,last_name,phone,department").eq("user_id", user.id).maybeSingle();
    if (linked.error) return fail("Unable to load your linked profile. Retry or contact your system administrator.", 503);
    if (request.method === "GET") {
      const member = linked.data;
      const metadata = user.user_metadata;
      return reply({ profile: {
        first_name: text(member?.first_name ?? metadata.first_name), last_name: text(member?.last_name ?? metadata.last_name),
        phone: text(member?.phone ?? metadata.phone), department: text(member?.department ?? metadata.department), position: text(metadata.position),
      }, account: accountInfo(user), memberLinked: !!member });
    }

    const raw = await request.text();
    if (raw.length > 6000) return fail("Profile request is too large.");
    const profile = validateProfile(JSON.parse(raw));
    if (linked.data) {
      const memberFields = { first_name: profile.first_name, last_name: profile.last_name, phone: profile.phone, department: profile.department };
      const result = await client.from("members").update(memberFields).eq("id", linked.data.id).eq("user_id", user.id).select("id").single();
      if (result.error || !result.data) return fail("Your profile could not be saved. Retry.", 503);
    }
    const updated = await client.auth.admin.updateUserById(user.id, { user_metadata: {
      ...user.user_metadata, ...profile, full_name: `${profile.first_name} ${profile.last_name}`,
    } });
    if (updated.error) return fail(linked.data ? "Your linked profile was saved, but account details could not be synchronized. Retry Save Changes to finish." : "Your profile could not be saved. Retry.", 503);
    return reply({ success: true, profile, warning: await audit("update-own-profile", { fields: Object.keys(profile) }) });
  } catch (error) {
    if (error instanceof SyntaxError) return fail("Invalid request. Reload the page and retry.");
    return fail(error instanceof Error ? error.message : "Unable to process this profile request.");
  }
}

async function updateAuthenticatedUser(url: string, apiKey: string, token: string, attributes: { email?: string; password?: string }) {
  const response = await fetch(`${url.replace(/\/$/, "")}/auth/v1/user`, {
    method: "PUT",
    headers: { apikey: apiKey, Authorization: `Bearer ${token}`, "Content-Type": "application/json" },
    body: JSON.stringify(attributes),
    cache: "no-store",
  });
  const body = await response.json().catch(() => null) as (User & { new_email?: string; code?: string; error_code?: string; msg?: string; message?: string }) | null;
  if (!response.ok) return { data: { user: null }, error: {
    status: response.status, code: body?.code ?? body?.error_code,
    message: body?.msg ?? body?.message,
  } };
  return { data: { user: body as User | null }, error: null };
}

function accountInfo(user: User) {
  return { id: user.id, email: user.email ?? "", role: user.app_metadata.role === "super_admin" ? "Super Administrator" : "Administrator",
    pendingEmail: user.new_email || null, status: "Active", createdAt: user.created_at, lastSignInAt: user.last_sign_in_at ?? null, emailConfirmed: !!user.email_confirmed_at };
}

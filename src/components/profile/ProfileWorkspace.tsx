"use client";

import { ActionFeedback } from "@/components/ui/Feedback";

import { Input } from "@/components/ui/Fields";
import { LoadingState } from "@/components/ui/Feedback";

import { useEffect, useRef, useState, type FormEvent } from "react";
import { Building2, CheckCircle2, Clock, Mail, Save, ShieldCheck, UserRound } from "lucide-react";
import { useAdminAuth } from "@/components/auth/AdminAuthProvider";
import { profileRequest } from "@/lib/profileRequest";
import { validateEmailAddress, validatePasswordUpdate, validateProfile, type EditableProfile, type ProfileResponse } from "@/lib/profileModel";
import { actionButtonStyles } from "@/components/shared/actionButtonStyles";
import PasswordInput from "@/components/ui/PasswordInput";

const fields: Array<{ key: keyof EditableProfile; label: string; placeholder: string }> = [
  { key: "first_name", label: "First name", placeholder: "Enter first name" },
  { key: "last_name", label: "Last name", placeholder: "Enter last name" },
  { key: "phone", label: "Contact number", placeholder: "e.g. +63 912 345 6789" },
  { key: "department", label: "Department", placeholder: "Enter department" },
  { key: "position", label: "Position / job title", placeholder: "Enter position" },
];
const formatDate = (date: string | null) => date && Number.isFinite(Date.parse(date)) ? new Date(date).toLocaleString("en-PH", { dateStyle: "medium", timeStyle: "short", timeZone: "Asia/Manila" }) : "Not recorded";

export default function ProfileWorkspace() {
  const { user, role, refreshUser } = useAdminAuth();
  const [data, setData] = useState<ProfileResponse | null>(null);
  const [draft, setDraft] = useState<EditableProfile | null>(null);
  const [emailDraft, setEmailDraft] = useState("");
  const [newPassword, setNewPassword] = useState("");
  const [confirmNewPassword, setConfirmNewPassword] = useState("");
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [attempt, setAttempt] = useState(0);
  const [error, setError] = useState("");
  const [notice, setNotice] = useState("");
  const submitting = useRef(false);

  useEffect(() => {
    let active = true;
    void profileRequest().then((result: ProfileResponse) => {
      if (active) { setData(result); setDraft(result.profile); setEmailDraft(result.account.email); setError(""); }
    }).catch(error => { if (active) setError(error instanceof Error ? error.message : "Unable to load your profile."); })
      .finally(() => { if (active) setLoading(false); });
    return () => { active = false; };
  }, [user?.id, attempt]);

  const reload = () => {
    setLoading(true); setError(""); setNotice(""); setAttempt(current => current + 1);
  };
  const dirty = !!data && !!draft && JSON.stringify(data.profile) !== JSON.stringify(draft);
  const emailDirty = !!data && role === "super_admin" && emailDraft.trim().toLowerCase() !== data.account.email.toLowerCase();
  const passwordDirty = !!(newPassword || confirmNewPassword);
  const hasChanges = dirty || emailDirty || passwordDirty;
  const save = async (event: FormEvent) => {
    event.preventDefault();
    if (!data || !draft || saving || submitting.current || !hasChanges) return;
    setError(""); setNotice("");
    let profile: EditableProfile | null = null;
    let emailPayload: { email: string } | null = null;
    let passwordPayload: { next: string; confirm: string } | null = null;
    try {
      if (dirty) profile = validateProfile(draft);
      if (emailDirty) {
        emailPayload = validateEmailAddress({ email: emailDraft });
        if (emailPayload.email === data.account.email.toLowerCase()) throw new Error("Enter a different email address.");
      }
      if (passwordDirty) passwordPayload = validatePasswordUpdate({ next: newPassword, confirm: confirmNewPassword });
    }
    catch (error) { setError(error instanceof Error ? error.message : "Check your profile details."); return; }
    submitting.current = true; setSaving(true);
    const completed: string[] = [];
    try {
      if (profile) {
        const result = await profileRequest({ method: "PUT", body: JSON.stringify(profile) });
        setDraft(result.profile); setData(current => current ? { ...current, profile: result.profile } : current);
        completed.push(result.warning ?? "Personal information saved");
        try { await refreshUser(); } catch { completed.push("Reload if the header still shows your previous name"); }
      }
      if (emailPayload) {
        const result = await profileRequest({ method: "PATCH", body: JSON.stringify(emailPayload) });
        setData(current => current ? { ...current, account: { ...current.account, email: result.email, pendingEmail: result.pendingEmail } } : current);
        setEmailDraft(result.email);
        completed.push(result.confirmationRequired ? "Check your inbox to confirm the email change" : "Email updated");
        if (!result.confirmationRequired) await refreshUser().catch(() => {});
      }
      if (passwordPayload) {
        const result = await profileRequest({ method: "POST", body: JSON.stringify(passwordPayload) });
        setCurrentPassword(""); setNewPassword(""); setConfirmNewPassword("");
        completed.push(result.warning ?? "Password updated");
      }
      setNotice(completed.join(". ") + (completed.length ? "." : "Changes saved."));
    } catch (error) {
      const message = error instanceof Error ? error.message : "Changes could not be saved.";
      if (completed.length) setNotice(`${completed.join(". ")}.`);
      setError(message);
    }
    finally { submitting.current = false; setSaving(false); }
  };

  const name = data ? [data.profile.first_name, data.profile.last_name].filter(Boolean).join(" ") || data.account.email : user?.email ?? "My account";
  const initials = name.split(/[\s@._-]+/).filter(Boolean).slice(0, 2).map(part => part[0].toUpperCase()).join("");
  const busy = saving;

  return <div className="mx-auto max-w-6xl space-y-5">
    {error && <ActionFeedback error>{error}</ActionFeedback>}
    {notice && <ActionFeedback>{notice}</ActionFeedback>}
    {loading ? <div className="ui-card"><LoadingState label="Loading your profile…" /></div> : !data || !draft ? <div className="ui-card ui-card-padding"><p className="mb-4 text-sm text-slate-600">Your profile could not be loaded.</p><button type="button" onClick={reload} className={actionButtonStyles()}>Retry</button></div> : <>
      <div className="grid items-stretch gap-5 lg:grid-cols-[minmax(240px,1fr)_minmax(0,2fr)]">
        <aside className="ui-card ui-card-padding h-full">
          <div className="flex flex-col items-center border-b border-slate-100 pb-4 text-center"><div className="mb-2 flex h-16 w-16 items-center justify-center rounded-full bg-[#155D3B] text-xl font-bold text-white">{initials}</div><h3 className="break-words text-base font-semibold text-slate-900">{name}</h3><span className="mt-2 inline-flex items-center gap-1.5 rounded-full border border-green-200 bg-green-50 px-3 py-1 text-xs font-semibold text-[#155D3B]"><ShieldCheck className="h-3.5 w-3.5" aria-hidden="true" />{data.account.role}</span></div>
          <dl className="mt-4 space-y-3 text-sm"><div><dt className="flex items-center gap-2 text-xs text-slate-500"><Mail className="h-4 w-4" aria-hidden="true" />Sign-in email</dt><dd className="mt-1 break-all text-slate-800">{data.account.email}</dd></div><div><dt className="text-xs text-slate-500">Contact number</dt><dd className="mt-1 text-slate-800">{data.profile.phone || "Not recorded"}</dd></div><div><dt className="flex items-center gap-2 text-xs text-slate-500"><Building2 className="h-4 w-4" aria-hidden="true" />Department</dt><dd className="mt-1 break-words text-slate-800">{data.profile.department || "Not recorded"}</dd></div><div><dt className="text-xs text-slate-500">Account status</dt><dd className="mt-1 flex items-center gap-1.5 text-[#155D3B]"><CheckCircle2 className="h-4 w-4" aria-hidden="true" />{data.account.status}</dd></div><div><dt className="text-xs text-slate-500">Created</dt><dd className="mt-1 text-slate-800">{formatDate(data.account.createdAt)}</dd></div><div><dt className="flex items-center gap-2 text-xs text-slate-500"><Clock className="h-4 w-4" aria-hidden="true" />Last sign-in</dt><dd className="mt-1 text-slate-800">{formatDate(data.account.lastSignInAt)}</dd></div></dl>
        </aside>
        <div className="min-w-0 space-y-5">
        <section className="ui-card ui-card-padding h-full" aria-labelledby="edit-profile-heading"><h2 id="edit-profile-heading" className="flex items-center gap-2 text-card-title"><UserRound className="h-5 w-5 text-[#155D3B]" aria-hidden="true" />Personal information</h2>
          <form onSubmit={save} className="mt-5"><fieldset disabled={busy} className="grid gap-4 sm:grid-cols-2">
            {fields.map(field => <label key={field.key} className="block text-label text-portal-primary">{field.label}{field.key.endsWith("name") && <span className="ml-1 text-red-600">*</span>}<Input required={field.key.endsWith("name")} maxLength={field.key === "phone" ? 30 : 100} type={field.key === "phone" ? "tel" : "text"} autoComplete={field.key === "first_name" ? "given-name" : field.key === "last_name" ? "family-name" : field.key === "phone" ? "tel" : field.key === "position" ? "organization-title" : "organization"} value={draft[field.key]} placeholder={field.placeholder} onChange={event => { setDraft(current => current ? { ...current, [field.key]: event.target.value } : current); setNotice(""); }} className="mt-1 block w-full" /></label>)}
            <label className="block text-label text-portal-primary">Email address{role !== "super_admin" && <span className="ml-2 text-caption text-portal-secondary">(contact your Super Admin to change it)</span>}<Input type="email" autoComplete="email" maxLength={254} readOnly={role !== "super_admin"} value={role === "super_admin" ? emailDraft : data.account.email} onChange={event => { setEmailDraft(event.target.value); setNotice(""); }} className="mt-1 block w-full" /></label>
            <div className="block text-label text-portal-primary"><label htmlFor="profile-account-new-password">New password</label><PasswordInput id="profile-account-new-password" label="New password" maxLength={128} autoComplete="new-password" value={newPassword} onChange={event => { setNewPassword(event.target.value); setError(""); }} className="mt-1 block w-full" /></div>
            <div className="block text-label text-portal-primary"><label htmlFor="profile-account-confirm-password">Confirm new password</label><PasswordInput id="profile-account-confirm-password" label="Confirm new password" maxLength={128} autoComplete="new-password" value={confirmNewPassword} onChange={event => { setConfirmNewPassword(event.target.value); setError(""); }} className="mt-1 block w-full" /></div>
            <div className="sm:col-span-2">
              {data.account.pendingEmail && <p role="status" className="mb-3 rounded-lg border border-amber-200 bg-amber-50 p-3 text-sm text-amber-800">Awaiting email confirmation: <strong className="break-all">{data.account.pendingEmail}</strong>. Your current sign-in email remains {data.account.email} until confirmed.</p>}
            </div>
          </fieldset><div className="mt-5 flex flex-wrap items-center gap-3 border-t border-slate-100 pt-5"><button type="submit" disabled={busy || !hasChanges} className={actionButtonStyles("primary")}><Save className="h-4 w-4" aria-hidden="true" />{saving ? "Saving…" : "Save Changes"}</button>{hasChanges && <span className="text-xs text-amber-700">Unsaved changes</span>}</div></form>
        </section>
        </div>
      </div>
    </>}
  </div>;
}

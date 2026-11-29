# CSUCC cooperative portal — Flutter Web

This app is the parallel Flutter Web frontend for the existing Next.js portal.
The migration includes the shared sign-in flow, tracked portal session gate,
admin dashboard, and committee dashboard, assignment/history lists, and a
read-only assigned packet view. Feature screens are migrated incrementally
while the Next.js app remains the working reference.

## Security boundary

- Flutter receives only the Supabase project URL and publishable key.
- Never pass `SUPABASE_SERVICE_ROLE_KEY` to `--dart-define` or the Flutter build.
- Sign-in uses Supabase Auth. Committee access is checked through the existing
  `portal_session_access` function, and a tracked session must be started with
  the existing `/api/portal-session` handler before entering the portal.
- Future feature requests should use `lib/src/api/portal_api.dart` to send the
  Supabase access token to the existing protected Next.js API routes. Those
  handlers remain responsible for authorization and server-only operations.
- Serve the compiled Flutter app under the same origin as Next.js so `/api/*`
  requests stay same-origin. Cross-origin deployment needs an explicit CORS
  design in the backend before it is enabled.

## Build alongside Next.js

From this directory, build the web assets into the parent app's public tree:

```powershell
flutter pub get
flutter build web --base-href /flutter/ --output ../public/flutter `
  --dart-define=SUPABASE_URL=https://your-project.supabase.co `
  --dart-define=SUPABASE_PUBLISHABLE_KEY=your-publishable-key
```

Run the existing Next.js app and open `/flutter/index.html`. The public URL and
publishable key are browser configuration; the service-role key remains in the
Next.js server environment only.

## Current migration slice

The Flutter app currently implements the branded responsive sign-in screen,
email/password field validation, Supabase authentication, role checks,
committee access lookup, server-side tracked-session startup, and sign-out. It
also ports the admin dashboard and role-appropriate profile pages. Admin
profile edits, Super Admin email changes, and password updates use the
authenticated admin profile API. Committee profile and password changes use
the authenticated committee API. Both retain server validation, audit records,
and the existing Auth confirmation or verification behavior. Admin reports
include loan summaries, membership registries and recorded payment history with
Manila-based reporting periods, summary totals, sorting, pagination, CSV export
and print-to-PDF. The dashboard uses Manila-based reporting periods, active member
count from the existing secure account function, exact-count paginated loan
and payment reads, fee-aware net disbursement reporting, application trends,
loan type distribution, recent applications, retry states, and Realtime refresh.
Role-scoped Active Logs use the existing secured API, with search, role/date
filters, pagination and automatic refresh; committee users remain limited to
their own activity.

Admin Activity Notifications now use the authenticated recipient's own
Supabase rows, with read/unread and category filters, search, date sorting,
pagination, mark-read actions, and realtime plus periodic refresh. Record links
are generated from an allowlist of known portal destinations and validated
entity keys. Member notifications can be composed for all active members or one
selected active linked member, previewed, validated and sent through the
existing password-verified, one-use-grant API. Outgoing history preserves the
service's recorded recipient counts, send/schedule timestamps and delivery
statuses under the existing notification privilege and row security policies.
Scheduling remains disabled because the current service reports it unavailable.

The admin Documents workspace reads the existing protected document workspace, displays server-calculated loan requirements, versions, review status and time-limited file links, and saves verification or replacement decisions through the existing password-reauthenticated review endpoint with optimistic review IDs. Shared-document upload, publishing, staff library management and remaining staff document checks continue through the existing Next.js portal until their Flutter phases are complete.

The admin Documents workspace reads the existing protected document workspace,
displays server-calculated loan requirements, file versions, review state and
time-limited private file links, and saves verification or replacement
decisions through the existing password-reauthenticated review endpoint with
optimistic review IDs. The shared-document library can upload configured
supported file types as private drafts or confirmed publications, assign
recipients through the protected member search, open time-limited private file
links, publish drafts with optimistic timestamps, and delete documents through
the existing authorized server action. Next.js remains available for the
original richer preview and any remaining staff document checks while the
Flutter phases continue.

Flutter Settings supports general portal configuration through the existing
server permission gate, ending other Auth sessions without signing out the
current session, and Super Admin data snapshots that omit Auth credentials and
stored file contents. Loan policy, approval workflow and role/permission
management remain in their existing governed Settings screens until migrated.

The All Accounts directory loads through the existing authenticated account
listing Edge Function, retries once after an expired access token, and provides
search, role/status/membership filters, sorting, pagination, account details,
and data-integrity notices. Super Admins can create accounts through the
existing secure action API after validating identity and profile details,
checking the shared account-number preview and server-checked email
availability, setting a temporary password and confirming their own password.
The API issues a one-use grant before a separate final confirmation and
execution; the password is sent only in the protected request and the server
retains email delivery and account creation controls. Block, unblock, delete and password-reset actions
reuse the existing secure-action API's capability check, password verification,
one-use grant, final confirmation, audit recording and action-specific server
checks. Account editing uses the secure action API to preserve profile and
Auth-email synchronization, restrict role changes to Member/Admin, and require
password verification, a one-use grant and a final confirmation. Server-side
authorization and concurrency checks remain authoritative. Role and privilege assignment
use the existing Super Admin-only API, with password verification,
active-account checks, optimistic privilege versions and audit records.

Committee roles are kept out of the admin dashboard. Their Flutter workspace
loads assignment, approval progress, history, and assigned packet data through
the authenticated committee API. The packet view includes loan details,
requirements, staff verification state, recorded consent and witness evidence,
CRECOM/BOD approval progress, comments, and expiring signed document links.
Approve, reject, clarification, and recusal requests submit the exact packet
revision and state hash, with the account password, explicit decision
confirmation, and a unique retry key. The server still enforces committee
assignment scope, all three CRECOM approvals before BOD, and immutable review
decisions. Staff document verification and authorized final-decision screens
remain in Next.js. Other admin and committee pages and actions still need to be
ported and checked against the Next.js reference before this app can replace it.


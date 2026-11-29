# My Profile

`ProfileWorkspace` is the active page for both Admin and Super Admin routes.
It loads the signed-in account through `/api/admin/profile`, edits personal
details and account credentials from one form and Save Changes action, and
displays the latest ten own audit events. Authorization fields are read-only.
Super Admin can change their own sign-in email through their authenticated
session. The normal Auth confirmation flow is preserved, and pending email
changes are displayed until confirmation. Admin accounts cannot use this
email-change endpoint.

The server derives the target user from the verified bearer token. It accepts
only first name, last name, contact number, department and job title. Accounts
without a member record save their details in Auth user metadata. Linked accounts
also synchronize first name, last name, contact number and department to their
own member row. Failed synchronization is reported explicitly and can be retried.
Saving refreshes the authentication context so the header name updates immediately.

Password changes validate the new password and confirmation, then update through
the authenticated user's Auth endpoint. Passwords are never logged or included
in audit details.

Inactive/non-admin sessions and attempts to edit identity, role, account status
or privileges through profile edits are rejected. The dedicated PATCH email
endpoint accepts only an email, targeting the authenticated Super Admin account.
Audit failures are shown as warnings after
successful saves instead of incorrectly reporting that the update failed.

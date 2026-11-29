import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../api/portal_api.dart';
import '../theme/coop_theme.dart';
import 'edit_member_dialog.dart';
import 'new_member_dialog.dart';

const _privilegeCatalog = <(String, String, String)>[
  (
    'committee.accounts.manage',
    'Manage committee accounts',
    'Create and manage CRECOM and BOD reviewer accounts after confirming your own password. This does not grant loan approval or privilege assignment.',
  ),
  (
    'applications.finalize',
    'Record final loan decisions',
    'Confirm final approval after all required CRECOM and BOD approvals using your own account password.',
  ),
  (
    'loans.release',
    'Record loan releases',
    'Record an approved loan\'s actual disbursement after confirming your own account password.',
  ),
  (
    'applications.forward',
    'Manage committee reviews',
    'Forward verified applications, assign eligible reviewers, resolve clarifications and manage reassignment. This does not grant final approval.',
  ),
  (
    'applications.verify',
    'Verify applications',
    'Start application verification, save checks and mark a complete application verified. This does not grant loan approval.',
  ),
  (
    'applications.return',
    'Return application requirements',
    'Request application or file corrections with recorded instructions in the member inbox.',
  ),
  (
    'workflow.policy.manage',
    'Prepare approval policy drafts',
    'Save versioned workflow policy drafts. Activating a production approval policy is not included.',
  ),
  (
    'documents.review',
    'Review member documents',
    'Verify uploaded files or request a replacement with a recorded reason.',
  ),
  (
    'documents.upload',
    'Upload documents',
    'Upload cooperative documents to the document library.',
  ),
  (
    'documents.delete',
    'Delete documents',
    'Delete cooperative uploads. Loan attachments stay protected.',
  ),
  (
    'notifications.send',
    'Send member notifications',
    'Send messages to members after account-password verification.',
  ),
  (
    'settings.manage',
    'Edit general settings',
    'Change the cooperative name, document size limit and allowed file types.',
  ),
];

class _AdminAccount {
  const _AdminAccount({
    required this.key,
    required this.id,
    required this.name,
    required this.email,
    required this.phone,
    required this.address,
    required this.department,
    required this.role,
    required this.status,
    required this.membership,
    required this.created,
    required this.integrity,
    required this.authUserId,
    required this.profileLinked,
  });
  final String key,
      id,
      name,
      email,
      phone,
      address,
      department,
      role,
      status,
      created;
  final String? membership, integrity;
  final String? authUserId;
  final bool profileLinked;

  factory _AdminAccount.fromJson(Map value) {
    final role = value['role'];
    final status = value['status'];
    final membership = value['membershipType'];
    if (value['accountKey'] is! String ||
        value['idNumber'] is! String ||
        value['fullName'] is! String ||
        value['email'] is! String ||
        value['department'] is! String ||
        value['createdAt'] is! String ||
        ![
          'Member',
          'Admin',
          'Super Admin',
          'Unknown',
          'Administrator',
          'Super Administrator',
        ].contains(role) ||
        ![
          'Active',
          'Pending',
          'Suspended',
          'Inactive',
          'Blocked',
          'Unknown',
        ].contains(status) ||
        (membership != null && !['regular', 'associate'].contains(membership)))
      throw const FormatException(
        'The account service returned an unsupported account record.',
      );
    return _AdminAccount(
      key: value['accountKey'],
      id: value['idNumber'],
      name: value['fullName'],
      email: value['email'],
      phone: value['phone']?.toString() ?? '',
      address: value['address']?.toString() ?? '',
      department: value['department'],
      role: role,
      status: status,
      membership: membership as String?,
      created: value['createdAt'],
      integrity: value['integrityIssue']?.toString(),
      authUserId: value['authUserId']?.toString(),
      profileLinked: value['profileLinked'] == true,
    );
  }
}

class MemberDirectoryPage extends StatefulWidget {
  const MemberDirectoryPage({
    super.key,
    required this.isSuperAdmin,
    required this.openExisting,
  });
  final bool isSuperAdmin;
  final VoidCallback openExisting;
  @override
  State<MemberDirectoryPage> createState() => _MemberDirectoryPageState();
}

class _MemberDirectoryPageState extends State<MemberDirectoryPage> {
  List<_AdminAccount> _accounts = [];
  bool _busy = true;
  bool _actionBusy = false;
  int _integrityCount = 0, _page = 0, _pageSize = 10;
  String _search = '',
      _role = 'All Roles',
      _status = 'All Status',
      _membership = 'All Members',
      _sort = 'Newest';
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final client = Supabase.instance.client;
      var session = client.auth.currentSession;
      if (session == null)
        throw const AuthException('Your session expired. Sign in again.');
      FunctionResponse response;
      try {
        response = await client.functions.invoke(
          'list-admin-accounts',
          body: <String, dynamic>{},
          headers: {'Authorization': 'Bearer ${session.accessToken}'},
        );
      } on FunctionException catch (e) {
        if (e.status != 401) rethrow;
        final refreshed = await client.auth.refreshSession();
        session = refreshed.session;
        if (session == null) rethrow;
        response = await client.functions.invoke(
          'list-admin-accounts',
          body: <String, dynamic>{},
          headers: {'Authorization': 'Bearer ${session.accessToken}'},
        );
      }
      final data = response.data;
      if (data is! Map ||
          data['success'] != true ||
          data['accounts'] is! List ||
          data['dataIntegrityIssues'] is! num ||
          (data['dataIntegrityIssues'] as num) < 0)
        throw const FormatException(
          'The secure account service returned an invalid response.',
        );
      final accounts = (data['accounts'] as List).map((value) {
        if (value is! Map)
          throw const FormatException(
            'The account service returned an invalid account record.',
          );
        return _AdminAccount.fromJson(value);
      }).toList();
      if (mounted)
        setState(() {
          _accounts = accounts;
          _integrityCount = (data['dataIntegrityIssues'] as num).toInt();
        });
    } catch (e) {
      final message = e is FunctionException
          ? (e.details?.toString() ??
                'The secure account service could not load accounts. Retry or contact the system administrator.')
          : e.toString();
      if (mounted)
        setState(() {
          _accounts = [];
          _error = message;
        });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  List<_AdminAccount> get _filtered {
    final q = _search.trim().toLowerCase();
    final values = _accounts
        .where(
          (a) =>
              [
                a.name,
                a.email,
                a.department,
                a.id,
              ].join(' ').toLowerCase().contains(q) &&
              (_role == 'All Roles' || a.role == _role) &&
              (_status == 'All Status' || a.status == _status) &&
              (_membership == 'All Members' ||
                  a.membership ==
                      (_membership == 'Regular Member'
                          ? 'regular'
                          : 'associate')),
        )
        .toList();
    values.sort(
      (a, b) => switch (_sort) {
        'Name A-Z' => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
        'Name Z-A' => b.name.toLowerCase().compareTo(a.name.toLowerCase()),
        'Oldest' => _date(a.created).compareTo(_date(b.created)),
        _ => _date(b.created).compareTo(_date(a.created)),
      },
    );
    return values;
  }

  DateTime _date(String value) =>
      DateTime.tryParse(value) ?? DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> _showCreateAccount() async {
    if (!widget.isSuperAdmin || _actionBusy) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => NewMemberDialog(onSubmit: _createAccount),
    );
  }

  Future<void> _editAccount(_AdminAccount account) async {
    if (!widget.isSuperAdmin || !_canMutate(account) || _actionBusy) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => EditMemberDialog(
        account: {
          'idNumber': account.id,
          'fullName': account.name,
          'email': account.email,
          'phone': account.phone,
          'address': account.address,
          'department': account.department,
          'role': account.role,
          'membershipType': account.membership,
        },
        onSubmit: (payload) => _saveAccountEdit(account, payload),
      ),
    );
  }

  Future<void> _saveAccountEdit(
    _AdminAccount account,
    Map<String, dynamic> payload,
  ) async {
    if (!widget.isSuperAdmin || !_canMutate(account) || _actionBusy) return;
    final passwordController = TextEditingController();
    var grant = '';
    setState(() => _actionBusy = true);
    try {
      final acceptedPassword = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Verify account changes'),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: passwordController,
              obscureText: true,
              autofocus: true,
              maxLength: 1024,
              decoration: const InputDecoration(labelText: 'Your password'),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Verify'),
            ),
          ],
        ),
      );
      if (acceptedPassword != true || !mounted) return;
      if (passwordController.text.isEmpty ||
          passwordController.text.length > 1024) {
        _message('Enter your account password to continue.');
        return;
      }
      final verification = await PortalApi().post(
        '/api/admin/action',
        body: {
          'mode': 'verify',
          'action': 'edit-account',
          'target': account.id,
          'payload': {...payload, 'identityVerified': false},
          'password': passwordController.text,
        },
      );
      if (verification is! Map ||
          verification['grant'] is! String ||
          (verification['grant'] as String).isEmpty) {
        throw Exception(
          'The secure account service did not issue a verification grant.',
        );
      }
      grant = verification['grant'] as String;
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirm account changes'),
          content: Text(
            'Save the updated profile, email, and role for ${payload['fullName']} (${account.id})? The secure account service will check role restrictions and synchronize the sign-in email.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save changes'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await PortalApi().post(
        '/api/admin/action',
        body: {
          'mode': 'execute',
          'action': 'edit-account',
          'target': account.id,
          'payload': {...payload, 'identityVerified': false},
          'grant': grant,
        },
      );
      if (result is! Map || result['success'] != true) {
        throw Exception(
          'The secure account service did not confirm the account update.',
        );
      }
      await _load();
      if (mounted)
        _message(
          result['warning'] is String
              ? result['warning'] as String
              : 'Account updated successfully.',
        );
    } catch (e) {
      if (mounted) _message(e.toString());
    } finally {
      grant = '';
      passwordController.clear();
      passwordController.dispose();
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _createAccount(
    Map<String, dynamic> payload,
    String temporaryPassword,
  ) async {
    if (!widget.isSuperAdmin || _actionBusy) return;
    final passwordController = TextEditingController();
    var verifiedGrant = '';
    setState(() => _actionBusy = true);
    try {
      final acceptedPassword = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Verify your identity'),
          content: SizedBox(
            width: 420,
            child: TextField(
              controller: passwordController,
              obscureText: true,
              autofocus: true,
              maxLength: 1024,
              decoration: const InputDecoration(labelText: 'Your password'),
              onSubmitted: (_) => Navigator.pop(ctx, true),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Verify'),
            ),
          ],
        ),
      );
      if (acceptedPassword != true || !mounted) return;
      if (passwordController.text.isEmpty ||
          passwordController.text.length > 1024) {
        _message('Enter your account password to continue.');
        return;
      }
      final verification = await PortalApi().post(
        '/api/admin/action',
        body: {
          'mode': 'verify',
          'action': 'create-account',
          'target': 'new-account',
          'payload': payload,
          'secret': {'temporaryPassword': temporaryPassword},
          'password': passwordController.text,
        },
      );
      if (verification is! Map ||
          verification['grant'] is! String ||
          (verification['grant'] as String).isEmpty) {
        throw Exception(
          'The secure account service did not issue a verification grant.',
        );
      }
      verifiedGrant = verification['grant'] as String;
      if (!mounted) return;
      final accountId = payload['expectedAccountNumber']?.toString() ?? '';
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: const Text('Confirm account creation'),
          content: Text(
            'Create ${payload['fullName']} ($accountId) as ${payload['role']}? The secure account service will email the temporary sign-in credentials to ${payload['email']}. The member must change the temporary password at their next sign-in.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Create account'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await PortalApi().post(
        '/api/admin/action',
        body: {
          'mode': 'execute',
          'action': 'create-account',
          'target': 'new-account',
          'payload': payload,
          'secret': {'temporaryPassword': temporaryPassword},
          'grant': verifiedGrant,
        },
      );
      if (result is! Map || result['success'] != true) {
        throw Exception(
          'The secure account service did not confirm account creation.',
        );
      }
      await _load();
      if (mounted)
        _message(
          result['warning'] is String
              ? result['warning'] as String
              : 'Account created. The secure account service has sent the sign-in instructions by email.',
        );
    } catch (e) {
      if (mounted) _message(e.toString());
    } finally {
      verifiedGrant = '';
      passwordController.clear();
      passwordController.dispose();
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final values = _filtered,
        totalPages = (values.length / _pageSize).ceil().clamp(1, 999999),
        page = _page.clamp(0, totalPages - 1),
        visible = values.skip(page * _pageSize).take(_pageSize).toList();
    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'All Accounts',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                ),
              ),
              if (widget.isSuperAdmin)
                FilledButton.icon(
                  onPressed: _actionBusy ? null : _showCreateAccount,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('Create account'),
                ),
              IconButton(
                onPressed: _busy ? null : _load,
                tooltip: 'Refresh accounts',
                icon: const Icon(Icons.refresh),
              ),
              if (widget.isSuperAdmin)
                IconButton(
                  onPressed: widget.openExisting,
                  tooltip: 'Account actions in existing portal',
                  icon: const Icon(Icons.open_in_new),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SizedBox(
                width: 260,
                child: TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    labelText: 'Search accounts',
                  ),
                  onChanged: (v) => setState(() {
                    _search = v;
                    _page = 0;
                  }),
                ),
              ),
              _filter(
                'Role',
                _role,
                ['All Roles', 'Member', 'Admin', 'Super Admin'],
                (v) => setState(() {
                  _role = v;
                  _page = 0;
                }),
              ),
              _filter(
                'Status',
                _status,
                ['All Status', 'Active', 'Inactive', 'Blocked', 'Suspended'],
                (v) => setState(() {
                  _status = v;
                  _page = 0;
                }),
              ),
              _filter(
                'Membership',
                _membership,
                ['All Members', 'Regular Member', 'Associate Member'],
                (v) => setState(() {
                  _membership = v;
                  _page = 0;
                }),
              ),
              _filter(
                'Sort',
                _sort,
                ['Newest', 'Oldest', 'Name A-Z', 'Name Z-A'],
                (v) => setState(() {
                  _sort = v;
                  _page = 0;
                }),
              ),
            ],
          ),
          if (_integrityCount > 0)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 10),
              padding: const EdgeInsets.all(12),
              color: CoopColors.sunshine.withValues(alpha: .18),
              child: Text(
                '$_integrityCount account${_integrityCount == 1 ? ' has' : 's have'} incomplete or unlinked profile data. Missing information is not inferred.',
              ),
            ),
          if (_busy) const LinearProgressIndicator(),
          if (_error != null)
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _error!,
                      style: const TextStyle(color: CoopColors.danger),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 8),
                    FilledButton.tonal(
                      onPressed: _load,
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          if (!_busy && _error == null)
            Expanded(
              child: values.isEmpty
                  ? const Center(child: Text('No matching accounts.'))
                  : ListView(
                      children: [
                        for (final account in visible)
                          Card(
                            child: ListTile(
                              title: Text(
                                account.name.isEmpty
                                    ? 'Not recorded'
                                    : account.name,
                              ),
                              subtitle: Text(
                                '${account.id.isEmpty ? 'N/A' : account.id} · ${account.email}\n${account.role} · ${account.status}${account.role == 'Member' ? ' · ${_membershipLabel(account.membership)}' : ''}${account.integrity == null ? '' : '\nData integrity issue: ${account.integrity}'}',
                              ),
                              isThreeLine: true,
                              trailing: PopupMenuButton<String>(
                                tooltip: 'Account actions',
                                onSelected: (action) {
                                  if (action == 'view')
                                    _showDetails(account);
                                  else if (action == 'manage')
                                    widget.openExisting();
                                  else if (action == 'privileges')
                                    _managePrivileges(account);
                                  else if (action == 'edit-account')
                                    _editAccount(account);
                                  else
                                    _accountAction(account, action);
                                },
                                itemBuilder: (context) => [
                                  const PopupMenuItem(
                                    value: 'view',
                                    child: Text('View details'),
                                  ),
                                  if (widget.isSuperAdmin &&
                                      _canMutate(account) &&
                                      !_actionBusy)
                                    const PopupMenuItem(
                                      value: 'edit-account',
                                      child: Text('Edit account'),
                                    ),
                                  if (widget.isSuperAdmin &&
                                      _canMutate(account) &&
                                      !_actionBusy)
                                    PopupMenuItem(
                                      value: account.status == 'Blocked'
                                          ? 'unblock-account'
                                          : 'block-account',
                                      child: Text(
                                        account.status == 'Blocked'
                                            ? 'Unblock account'
                                            : 'Block account',
                                      ),
                                    ),
                                  if (widget.isSuperAdmin &&
                                      _canMutate(account) &&
                                      !_actionBusy)
                                    const PopupMenuItem(
                                      value: 'delete-account',
                                      child: Text('Delete account'),
                                    ),
                                  if (widget.isSuperAdmin &&
                                      _canMutate(account) &&
                                      !_actionBusy)
                                    const PopupMenuItem(
                                      value: 'reset-account-password',
                                      child: Text('Reset password'),
                                    ),
                                  if (_canManagePrivileges(account) &&
                                      !_actionBusy)
                                    const PopupMenuItem(
                                      value: 'privileges',
                                      child: Text('Role & privileges'),
                                    ),
                                  if (widget.isSuperAdmin)
                                    const PopupMenuItem(
                                      value: 'manage',
                                      child: Text('Open full account manager'),
                                    ),
                                ],
                              ),
                              onTap: () => _showDetails(account),
                            ),
                          ),
                      ],
                    ),
            ),
          if (!_busy && _error == null && values.isNotEmpty)
            Row(
              children: [
                Text(
                  '${page * _pageSize + 1}–${(page * _pageSize + visible.length)} of ${values.length}',
                ),
                const Spacer(),
                DropdownButton<int>(
                  value: _pageSize,
                  items: const [10, 20, 50]
                      .map(
                        (v) => DropdownMenuItem(
                          value: v,
                          child: Text('$v / page'),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() {
                    _pageSize = v ?? 10;
                    _page = 0;
                  }),
                ),
                IconButton(
                  onPressed: page > 0 ? () => setState(() => _page--) : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('${page + 1}/$totalPages'),
                IconButton(
                  onPressed: page + 1 < totalPages
                      ? () => setState(() => _page++)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          if (widget.isSuperAdmin)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: widget.openExisting,
                icon: const Icon(Icons.open_in_new),
                label: const Text('Open full account manager'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _filter(
    String label,
    String value,
    List<String> values,
    ValueChanged<String> onChanged,
  ) => SizedBox(
    width: 175,
    child: DropdownButtonFormField<String>(
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: values
          .map(
            (v) => DropdownMenuItem(
              value: v,
              child: Text(v, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: (v) {
        if (v != null) onChanged(v);
      },
    ),
  );
  String _membershipLabel(String? value) => value == 'regular'
      ? 'Regular Member'
      : value == 'associate'
      ? 'Associate Member'
      : 'Not set';

  bool _canMutate(_AdminAccount account) {
    final user = Supabase.instance.client.auth.currentUser;
    final superAccount = [
      'Super Admin',
      'Super Administrator',
    ].contains(account.role);
    final administrator = ['Admin', 'Administrator'].contains(account.role);
    final linked =
        account.profileLinked &&
        account.authUserId?.isNotEmpty == true &&
        account.id.isNotEmpty &&
        (account.integrity == null || account.integrity!.isEmpty);
    final ordinary = account.role == 'Member' || administrator;
    return widget.isSuperAdmin &&
        linked &&
        ordinary &&
        account.authUserId != user?.id &&
        !superAccount;
  }

  bool _canManagePrivileges(_AdminAccount account) {
    final linked =
        account.profileLinked &&
        account.authUserId?.isNotEmpty == true &&
        account.id.isNotEmpty &&
        (account.integrity == null || account.integrity!.isEmpty);
    return widget.isSuperAdmin &&
        linked &&
        ['Admin', 'Administrator'].contains(account.role);
  }

  Future<void> _managePrivileges(_AdminAccount account) async {
    if (!_canManagePrivileges(account) || _actionBusy) return;
    setState(() {
      _actionBusy = true;
      _error = null;
    });
    final password = TextEditingController();
    try {
      final response = await PortalApi().get('/api/admin/privileges');
      if (response is! Map || response['accounts'] is! List)
        throw const FormatException(
          'The privilege service returned invalid data.',
        );
      Map<String, dynamic>? target;
      for (final row in (response['accounts'] as List).whereType<Map>()) {
        if (row['id'] == account.authUserId)
          target = Map<String, dynamic>.from(row);
      }
      if (target == null)
        throw Exception(
          'This account is not available for Admin privilege management.',
        );
      final original = (target['privileges'] as List? ?? [])
          .map((v) => v.toString())
          .where((key) => _privilegeCatalog.any((item) => item.$1 == key))
          .toSet();
      final draft = Set<String>.from(original);
      final version = target['version'];
      if (version != null && version is! String)
        throw const FormatException('The privilege version is invalid.');
      final active = target['active'] == true;
      final edited = await showDialog<Map<String, dynamic>>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, refresh) => AlertDialog(
            title: Text('Role & Privileges · ${account.name}'),
            content: SizedBox(
              width: 620,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Role: Administrator',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 5, bottom: 12),
                      child: Text(
                        'Choose additional COOP permissions. Your password is verified before saving. To change this account’s role, use Edit from All Accounts.',
                      ),
                    ),
                    if (!active)
                      const Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: Text(
                          'This Admin account is inactive. Privilege editing is unavailable.',
                          style: TextStyle(color: CoopColors.danger),
                        ),
                      ),
                    const Text(
                      'Additional Privileges',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    for (final item in _privilegeCatalog)
                      CheckboxListTile(
                        value: draft.contains(item.$1),
                        onChanged: !active
                            ? null
                            : (enabled) => refresh(() {
                                if (enabled == true)
                                  draft.add(item.$1);
                                else
                                  draft.remove(item.$1);
                              }),
                        title: Text(
                          item.$2,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(item.$3),
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                      ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: password,
                      enabled: active,
                      obscureText: true,
                      maxLength: 1024,
                      onChanged: (_) => refresh(() {}),
                      decoration: const InputDecoration(
                        labelText: 'Your Super Admin Password *',
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed:
                    !active ||
                        password.text.isEmpty ||
                        (draft.length == original.length &&
                            draft.containsAll(original))
                    ? null
                    : () => Navigator.pop(ctx, {
                        'privileges': draft.toList(),
                        'password': password.text,
                      }),
                child: const Text('Review Changes'),
              ),
            ],
          ),
        ),
      );
      if (edited == null || !mounted) return;
      final nextPrivileges = (edited['privileges'] as List).cast<String>();
      final enabledLabels = nextPrivileges
          .map(
            (key) => _privilegeCatalog.firstWhere((item) => item.$1 == key).$2,
          )
          .toList();
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Save Account Privileges?'),
          content: Text(
            'Save these COOP permissions for ${account.name} (${account.id})?\n\nEnabled Privileges: ${enabledLabels.isEmpty ? 'None' : enabledLabels.join(', ')}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Back to Editing'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save Changes'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final saved = await PortalApi().put(
        '/api/admin/privileges',
        body: {
          'userId': target['id'],
          'privileges': nextPrivileges,
          'version': version,
          'password': edited['password'],
        },
      );
      if (saved is! Map ||
          saved['success'] != true ||
          saved['version'] is! String)
        throw Exception('The server did not confirm the privilege update.');
      if (mounted)
        _message(
          '${saved['warning'] is String ? saved['warning'] : 'Privileges saved for ${account.name}.'}',
        );
    } catch (e) {
      if (mounted) _message(e.toString());
    } finally {
      password.clear();
      password.dispose();
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<bool> _reasonActionsAvailable() async {
    try {
      final response = await Supabase.instance.client.functions.invoke(
        'secure-admin-action',
        body: const {'mode': 'account-action-reason-capability'},
      );
      final data = response.data;
      return data is Map &&
          data['version'] == 1 &&
          data['reason_max_length'] == 2000 &&
          data['audit_mode'] == 'authorized-request-and-result' &&
          data['actions'] is List &&
          (data['actions'] as List).length == 2 &&
          (data['actions'] as List).contains('block-account') &&
          (data['actions'] as List).contains('delete-account');
    } catch (_) {
      return false;
    }
  }

  Future<void> _accountAction(_AdminAccount account, String action) async {
    if (!_canMutate(account) || _actionBusy) return;
    final deleting = action == 'delete-account';
    final blocking = action == 'block-account';
    final resetting = action == 'reset-account-password';
    Map<String, dynamic>? secret;
    String reason = '';
    if (resetting) {
      final temporaryPassword = await _temporaryPasswordDialog(account);
      if (temporaryPassword == null) return;
      secret = {'temporaryPassword': temporaryPassword};
    }
    if (deleting || blocking) {
      if (!await _reasonActionsAvailable()) {
        if (mounted)
          _message(
            'Audited account actions are unavailable. Retry or contact the system administrator.',
          );
        return;
      }
      if (!mounted) return;
      final controller = TextEditingController();
      final acceptedReason = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(deleting ? 'Delete Account' : 'Block Account'),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  deleting
                      ? "This permanently deletes the member's sign-in, loan applications and payment history, savings records, co-maker requests, and linked loan documents. Resolve any co-maker link to another member's loan first. This cannot be undone. ${account.name} (${account.id})"
                      : 'Blocking prevents this account from signing in. It does not delete the account. ${account.name} (${account.id})',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  maxLength: 2000,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Reason *',
                    helperText:
                        'This reason and the acting Super Admin are recorded in the audit log. Do not enter passwords.',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final value = controller.text.trim();
                if (value.isNotEmpty && value.length <= 2000)
                  Navigator.pop(ctx, value);
              },
              child: const Text('Continue to password verification'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (acceptedReason == null || acceptedReason.isEmpty) return;
      reason = acceptedReason;
    }

    final verb = deleting
        ? 'delete'
        : blocking
        ? 'block'
        : resetting
        ? 'reset the password for'
        : 'unblock';
    final password = TextEditingController();
    final enteredPassword = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          resetting ? 'Verify Password Reset' : 'Verify Account Action',
        ),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Enter your Super Admin password to $verb this account.'),
              const SizedBox(height: 12),
              Text('Account: ${account.name}\nID Number: ${account.id}'),
              const SizedBox(height: 12),
              TextField(
                controller: password,
                obscureText: true,
                maxLength: 1024,
                autofocus: true,
                decoration: const InputDecoration(
                  labelText: 'Your Super Admin Password *',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (password.text.isNotEmpty) Navigator.pop(ctx, password.text);
            },
            child: const Text('Verify password'),
          ),
        ],
      ),
    );
    password.dispose();
    if (enteredPassword == null || enteredPassword.isEmpty || !mounted) return;

    setState(() {
      _actionBusy = true;
      _error = null;
    });
    try {
      final payload = <String, dynamic>{
        if (deleting || blocking) 'reason': reason,
      };
      final verified = await PortalApi().post(
        '/api/admin/action',
        body: {
          'mode': 'verify',
          'action': action,
          'target': account.id,
          'payload': payload,
          'password': enteredPassword,
          if (secret != null) 'secret': secret,
        },
      );
      if (verified is! Map ||
          verified['grant'] is! String ||
          (verified['grant'] as String).isEmpty)
        throw Exception(
          'The secure action service did not return an authorization grant.',
        );
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(
            deleting
                ? 'Confirm Permanent Account Deletion'
                : blocking
                ? 'Confirm Account Block'
                : resetting
                ? 'Confirm Password Reset'
                : 'Confirm Account Unblock',
          ),
          content: SizedBox(
            width: 500,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  deleting
                      ? "Permanently delete ${account.name}'s account and linked records? The server will reject deletion while another member's loan still lists this person as co-maker."
                      : resetting
                      ? 'Reset the password for ${account.name}? They must change the temporary password on their next sign-in.'
                      : 'Are you sure you want to ${blocking ? 'block' : 'unblock'} ${account.name}’s account?',
                ),
                const SizedBox(height: 12),
                Text(
                  'Full name: ${account.name}\nID Number: ${account.id}\n${deleting || blocking ? 'Reason: $reason' : ''}',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: deleting || blocking
                  ? FilledButton.styleFrom(
                      backgroundColor: deleting || blocking
                          ? CoopColors.danger
                          : CoopColors.primary,
                    )
                  : null,
              child: Text(
                deleting
                    ? 'Delete Account'
                    : blocking
                    ? 'Block Account'
                    : resetting
                    ? 'Reset Password'
                    : 'Unblock Account',
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final result = await PortalApi().post(
        '/api/admin/action',
        body: {
          'mode': 'execute',
          'action': action,
          'target': account.id,
          'payload': payload,
          'grant': verified['grant'],
          if (secret != null) 'secret': secret,
        },
      );
      if (result is! Map || result['success'] != true)
        throw Exception('The account action could not be completed.');
      await _load();
      if (mounted)
        _message(
          '${deleting
              ? 'Account deleted'
              : blocking
              ? 'Account blocked'
              : resetting
              ? 'Password reset'
              : 'Account unblocked'} successfully.${result['warning'] is String ? ' ${result['warning']}' : ''}',
        );
    } catch (e) {
      if (mounted) _message(e.toString());
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<String?> _temporaryPasswordDialog(_AdminAccount account) async {
    final temporary = TextEditingController(),
        confirmation = TextEditingController();
    String error = '';
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, refresh) => AlertDialog(
          title: const Text('Reset Account Password'),
          content: SizedBox(
            width: 430,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Set a temporary password for ${account.name}. They must change it on their next sign-in.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: temporary,
                  obscureText: true,
                  maxLength: 128,
                  decoration: const InputDecoration(
                    labelText: 'Temporary password *',
                  ),
                ),
                TextField(
                  controller: confirmation,
                  obscureText: true,
                  maxLength: 128,
                  decoration: const InputDecoration(
                    labelText: 'Confirm temporary password *',
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Use at least 8 characters, including an uppercase letter, a lowercase letter, and a number.',
                  ),
                ),
                if (error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      error,
                      style: const TextStyle(color: CoopColors.danger),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                final password = temporary.text;
                if (!RegExp(
                  r'^(?=.*[a-z])(?=.*[A-Z])(?=.*\d).{8,}$',
                ).hasMatch(password)) {
                  refresh(
                    () => error = 'Password does not meet the required policy.',
                  );
                  return;
                }
                if (password != confirmation.text) {
                  refresh(() => error = 'Passwords do not match.');
                  return;
                }
                Navigator.pop(ctx, password);
              },
              child: const Text('Continue to Verify'),
            ),
          ],
        ),
      ),
    );
    temporary.clear();
    confirmation.clear();
    temporary.dispose();
    confirmation.dispose();
    return value;
  }

  void _message(String value) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> _showDetails(_AdminAccount a) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Account details · ${a.id.isEmpty ? 'N/A' : a.id}'),
      content: SizedBox(
        width: 650,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final section in <(String, List<(String, String)>)>[
                (
                  'Personal Information',
                  [
                    ('ID Number', a.id),
                    ('Full Name', a.name),
                    if (a.role == 'Member')
                      ('Membership Type', _membershipLabel(a.membership)),
                    if (a.role == 'Member') ('Department', a.department),
                  ],
                ),
                (
                  'Contact Information',
                  [
                    ('Email Address', a.email),
                    ('Contact Number', a.phone),
                    ('Address', a.address),
                  ],
                ),
                (
                  'Account Information',
                  [
                    ('Role', a.role),
                    ('Status', a.status),
                    ('Date Registered', a.created),
                  ],
                ),
              ]) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 4),
                  child: Text(
                    section.$1,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      color: CoopColors.primary,
                    ),
                  ),
                ),
                for (final field in section.$2)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 150,
                          child: Text(
                            field.$1,
                            style: const TextStyle(
                              color: CoopColors.secondaryInk,
                            ),
                          ),
                        ),
                        Expanded(
                          child: SelectableText(
                            field.$2.isEmpty ? 'Not recorded' : field.$2,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (a.integrity != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Data integrity issue: ${a.integrity}',
                    style: const TextStyle(color: CoopColors.danger),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close'),
        ),
        if (widget.isSuperAdmin)
          TextButton.icon(
            onPressed: () {
              Navigator.pop(ctx);
              widget.openExisting();
            },
            icon: const Icon(Icons.open_in_new),
            label: const Text('Account actions'),
          ),
      ],
    ),
  );
}

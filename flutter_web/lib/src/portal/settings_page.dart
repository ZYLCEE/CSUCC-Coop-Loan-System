import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:web/web.dart' as web;

import '../api/portal_api.dart';
import '../theme/coop_theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final _api = PortalApi();
  final _name = TextEditingController(text: 'CSUCC MPC');
  final _size = TextEditingController(text: '10');
  final _types = TextEditingController(text: 'PDF, DOCX, PNG, JPG');
  bool _loading = true, _busy = false;
  int _tab = 0;
  String? _error, _notice;
  String get _role =>
      Supabase.instance.client.auth.currentUser?.appMetadata['role']
          ?.toString() ??
      '';
  bool get _canManage =>
      _role == 'super_admin' ||
      (Supabase
                      .instance
                      .client
                      .auth
                      .currentUser
                      ?.appMetadata['admin_privileges']
                  as List? ??
              [])
          .contains('settings.manage');
  bool get _isSuper => _role == 'super_admin';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _size.dispose();
    _types.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.get('/api/admin/resources?resource=general');
      if (data is Map) {
        _name.text = data['cooperativeName']?.toString() ?? _name.text;
        _size.text = data['maxUploadSize']?.toString() ?? _size.text;
        _types.text = data['allowedFileTypes']?.toString() ?? _types.text;
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim(),
        max = int.tryParse(_size.text.trim()),
        types = _types.text.trim();
    final allowed = types
        .split(',')
        .map((e) => e.trim().replaceFirst(RegExp(r'^\.'), '').toUpperCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    if (name.isEmpty ||
        name.length > 100 ||
        max == null ||
        max < 1 ||
        max > 10 ||
        allowed.isEmpty ||
        allowed.any(
          (e) => !{'PDF', 'DOCX', 'PNG', 'JPG', 'JPEG'}.contains(e),
        )) {
      setState(
        () => _error =
            'Enter a cooperative name, a 1–10 MB limit, and supported extensions: PDF, DOCX, PNG, JPG or JPEG.',
      );
      return;
    }
    if (!_canManage) {
      setState(
        () => _error = 'You do not have permission to edit general settings.',
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save portal settings?'),
        content: Text(
          'Cooperative: $name\nMaximum file size: $max MB\nAllowed extensions: ${allowed.join(', ')}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save settings'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await _api.post(
        '/api/admin/resources?resource=general',
        body: {
          'cooperativeName': name,
          'maxUploadSize': max,
          'allowedFileTypes': allowed.join(', '),
        },
      );
      if (mounted) setState(() => _notice = 'Settings saved.');
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signOutOthers() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out other sessions?'),
        content: const Text(
          'Other sessions will be signed out. Existing access tokens may remain valid until their configured expiry.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out other sessions'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      await Supabase.instance.client.auth.signOut(scope: SignOutScope.others);
      if (mounted)
        setState(
          () => _notice =
              'Other sessions signed out. Existing access tokens expire according to the Auth token lifetime.',
        );
    } catch (e) {
      if (mounted)
        setState(() => _error = 'Could not sign out other sessions: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _snapshot() async {
    if (!_isSuper) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Download data snapshot?'),
        content: const Text(
          'This downloads loan, member, payment, audit and general portal-setting records. Auth credentials and stored file contents are excluded.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Download snapshot'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _busy = true;
      _error = null;
      _notice = null;
    });
    try {
      const keys = ['loans', 'members', 'payments', 'audit', 'general'];
      final values = await Future.wait(
        keys.map((key) => _api.get('/api/admin/resources?resource=$key')),
      );
      final data = <String, dynamic>{
        for (var i = 0; i < keys.length; i++) keys[i]: values[i],
      };
      final content = const JsonEncoder.withIndent('  ').convert({
        'exportedAt': DateTime.now().toUtc().toIso8601String(),
        'data': data,
      });
      final blob = web.Blob(
        [content.toJS].toJS,
        web.BlobPropertyBag(type: 'application/json;charset=utf-8'),
      );
      final url = web.URL.createObjectURL(blob);
      final anchor = web.document.createElement('a') as web.HTMLAnchorElement
        ..href = url
        ..download =
            'coop-data-${DateTime.now().toUtc().toIso8601String().substring(0, 10)}.json';
      web.document.body?.append(anchor);
      anchor.click();
      anchor.remove();
      web.URL.revokeObjectURL(url);
      if (mounted)
        setState(
          () => _notice =
              'Data snapshot downloaded. Auth credentials and stored file contents are excluded.',
        );
    } catch (e) {
      if (mounted) setState(() => _error = 'Snapshot export failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Settings',
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          children: [
            for (final tab in [
              'General',
              'Security',
              'Backup',
              'Loan Policy',
              'Approval Workflow',
              'Roles & Permissions',
            ])
              ChoiceChip(
                label: Text(tab),
                selected:
                    _tab ==
                    [
                      'General',
                      'Security',
                      'Backup',
                      'Loan Policy',
                      'Approval Workflow',
                      'Roles & Permissions',
                    ].indexOf(tab),
                onSelected: (_) => setState(() {
                  _tab = [
                    'General',
                    'Security',
                    'Backup',
                    'Loan Policy',
                    'Approval Workflow',
                    'Roles & Permissions',
                  ].indexOf(tab);
                  _notice = null;
                  _error = null;
                }),
              ),
          ],
        ),
        if (_error != null) _alert(_error!, danger: true),
        if (_notice != null) _alert(_notice!),
        if (_loading) const LinearProgressIndicator(),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(top: 12),
            children: [
              if (_tab == 0) _general(),
              if (_tab == 1) _security(),
              if (_tab == 2) _backup(),
              if (_tab >= 3) _existingSettings(),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _general() => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _name,
              maxLength: 100,
              enabled: _canManage && !_busy,
              decoration: const InputDecoration(labelText: 'Cooperative name'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _size,
              enabled: _canManage && !_busy,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Maximum document size (MB)',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _types,
              enabled: _canManage && !_busy,
              decoration: const InputDecoration(
                labelText: 'Allowed document extensions',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: !_canManage || _busy || _loading ? null : _save,
              child: Text(_busy ? 'Saving…' : 'Save settings'),
            ),
            if (!_canManage)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text(
                  'Your Super Admin can enable general settings editing for your account.',
                ),
              ),
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Email delivery and authentication policies are managed in Supabase Auth.',
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _security() => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Session security',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          FilledButton.tonal(
            onPressed: _busy ? null : _signOutOthers,
            child: const Text('Sign out my other sessions'),
          ),
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
              'Password policies, OTP expiry and authentication rate limits are managed by Supabase Auth.',
            ),
          ),
        ],
      ),
    ),
  );

  Widget _backup() => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Data snapshot',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          const Text(
            'Download loan, member, payment, audit and portal-setting records as JSON. Auth credentials, stored file contents and database schema are excluded.',
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: !_isSuper || _busy ? null : _snapshot,
            icon: const Icon(Icons.download),
            label: Text(_busy ? 'Exporting…' : 'Download data snapshot'),
          ),
          if (!_isSuper)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text('Data snapshots require Super Admin access.'),
            ),
        ],
      ),
    ),
  );

  Widget _existingSettings() => Card(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            ['Loan Policy', 'Approval Workflow', 'Roles & Permissions'][_tab -
                3],
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          const Text(
            'This workflow remains in its existing governed portal while its Flutter migration is pending.',
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () {
              final section = _tab == 3 ? 'settings' : 'settings';
              final prefix = _isSuper ? '/super-admin' : '/admin';
              web.window.location.href = Uri.base
                  .resolve('$prefix/$section')
                  .toString();
            },
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open existing Settings workflows'),
          ),
        ],
      ),
    ),
  );

  Widget _alert(String message, {bool danger = false}) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(top: 8),
    padding: const EdgeInsets.all(12),
    color: (danger ? CoopColors.danger : CoopColors.forest).withValues(
      alpha: .1,
    ),
    child: Text(
      message,
      style: TextStyle(color: danger ? CoopColors.danger : CoopColors.forest),
    ),
  );
}

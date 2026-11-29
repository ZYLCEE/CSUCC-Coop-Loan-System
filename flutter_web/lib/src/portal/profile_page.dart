import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../api/portal_api.dart';
import '../auth/portal_auth.dart';
import '../theme/coop_theme.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({required this.identity, super.key});
  final PortalIdentity identity;
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final _api = PortalApi();
  final _form = GlobalKey<FormState>();
  final _currentPasswordController = TextEditingController();
  final _newPasswordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _loading = true, _saving = false;
  String? _error, _notice, _pendingEmail;
  late final bool _committee =
      widget.identity.role == 'crecom_member' ||
      widget.identity.role == 'bod_member';
  late final bool _superAdmin = widget.identity.role == 'super_admin';
  late String _email = widget.identity.email;
  String _originalEmail = '',
      _first = '',
      _last = '',
      _phone = '',
      _department = '',
      _position = '';
  String _originalFirst = '',
      _originalLast = '',
      _originalPhone = '',
      _originalDepartment = '',
      _originalPosition = '';
  String _name = '',
      _originalName = '',
      _committeePhone = '',
      _originalCommitteePhone = '';
  String _newEmail = '',
      _newPassword = '',
      _confirmPassword = '',
      _currentPassword = '';
  String get _roleLabel => widget.identity.label;

  @override
  void dispose() {
    _currentPasswordController.dispose();
    _newPasswordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (_committee) {
        final user = Supabase.instance.client.auth.currentUser;
        if (user == null)
          throw const PortalApiException('Sign in to continue.', 401);
        final meta = user.userMetadata ?? const <String, dynamic>{};
        _name = widget.identity.name;
        _originalName = _name;
        _committeePhone = meta['phone']?.toString() ?? '';
        _originalCommitteePhone = _committeePhone;
        _email = user.email ?? widget.identity.email;
      } else {
        final value = await _api.get('/api/admin/profile');
        if (value is! Map ||
            value['profile'] is! Map ||
            value['account'] is! Map)
          throw const FormatException(
            'The profile service returned incomplete information.',
          );
        final p = value['profile'] as Map, a = value['account'] as Map;
        _first = p['first_name']?.toString() ?? '';
        _last = p['last_name']?.toString() ?? '';
        _phone = p['phone']?.toString() ?? '';
        _department = p['department']?.toString() ?? '';
        _position = p['position']?.toString() ?? '';
        _originalFirst = _first;
        _originalLast = _last;
        _originalPhone = _phone;
        _originalDepartment = _department;
        _originalPosition = _position;
        _email = a['email']?.toString() ?? widget.identity.email;
        _originalEmail = _email;
        _newEmail = _email;
        _pendingEmail = a['pendingEmail']?.toString();
      }
      if (mounted) setState(() => _loading = false);
    } catch (error) {
      if (mounted)
        setState(() {
          _error = error.toString();
          _loading = false;
        });
    }
  }

  bool get _profileDirty => _committee
      ? _name.trim() != _originalName ||
            _committeePhone.trim() != _originalCommitteePhone
      : _first.trim() != _originalFirst ||
            _last.trim() != _originalLast ||
            _phone.trim() != _originalPhone ||
            _department.trim() != _originalDepartment ||
            _position.trim() != _originalPosition;

  Future<void> _saveProfile() async {
    if (!_form.currentState!.validate() || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    try {
      if (_committee) {
        final value = await _api.post(
          '/api/committee',
          body: {
            'operation': 'profile',
            'name': _name.trim(),
            'phone': _committeePhone.trim(),
          },
        );
        _originalName = _name.trim();
        _originalCommitteePhone = _committeePhone.trim();
        _notice = value is Map && value['warning'] is String
            ? value['warning'] as String
            : 'Profile updated.';
      } else {
        final profile = {
          'first_name': _first.trim(),
          'last_name': _last.trim(),
          'phone': _phone.trim(),
          'department': _department.trim(),
          'position': _position.trim(),
        };
        final value = await _api.put('/api/admin/profile', body: profile);
        _originalFirst = _first.trim();
        _originalLast = _last.trim();
        _originalPhone = _phone.trim();
        _originalDepartment = _department.trim();
        _originalPosition = _position.trim();
        _notice = value is Map && value['warning'] is String
            ? value['warning'] as String
            : 'Personal information saved.';
      }
    } catch (error) {
      _error = error.toString();
    }
    if (mounted) setState(() => _saving = false);
  }

  Future<void> _saveAccount() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
      _notice = null;
    });
    final messages = <String>[];
    try {
      if (_superAdmin &&
          _newEmail.trim().toLowerCase() != _originalEmail.toLowerCase()) {
        final email = _newEmail.trim().toLowerCase();
        if (email.length > 254 ||
            !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email))
          throw const FormatException('Enter a valid email address.');
        final result = await _api.patch(
          '/api/admin/profile',
          body: {'email': email},
        );
        if (result is Map) {
          _email = result['email']?.toString() ?? _email;
          _pendingEmail = result['pendingEmail']?.toString();
          _originalEmail = _email;
          _newEmail = _email;
          messages.add(
            result['confirmationRequired'] == true
                ? 'Check your inbox to confirm the email change.'
                : 'Email updated.',
          );
          if (result['warning'] is String && result['warning'] != '')
            messages.add(result['warning'] as String);
        }
      }
      if (_newPassword.isNotEmpty || _confirmPassword.isNotEmpty) {
        if (_newPassword != _confirmPassword)
          throw const FormatException('New passwords do not match.');
        if (!RegExp(
          r'^(?=.*[a-z])(?=.*[A-Z])(?=.*\d)(?=.*[^A-Za-z0-9]).{8,128}$',
        ).hasMatch(_newPassword))
          throw const FormatException(
            'Use 8–128 characters, including uppercase, lowercase, a number and a symbol.',
          );
        if (_committee) {
          if (_currentPassword.isEmpty)
            throw const FormatException('Enter your current password.');
          final result = await _api.post(
            '/api/committee',
            body: {
              'operation': 'password',
              'payload': {
                'current': _currentPassword,
                'next': _newPassword,
                'confirm': _confirmPassword,
              },
            },
          );
          if (result is Map &&
              result['warning'] is String &&
              result['warning'] != '') {
            messages.add(result['warning'] as String);
          } else {
            messages.add('Password updated.');
          }
        } else {
          final result = await _api.post(
            '/api/admin/profile',
            body: {'next': _newPassword, 'confirm': _confirmPassword},
          );
          if (result is Map &&
              result['warning'] is String &&
              result['warning'] != '') {
            messages.add(result['warning'] as String);
          } else {
            messages.add('Password updated.');
          }
        }
        _newPassword = '';
        _confirmPassword = '';
        _currentPassword = '';
        _newPasswordController.clear();
        _confirmPasswordController.clear();
        _currentPasswordController.clear();
      }
      if (messages.isEmpty)
        throw const FormatException(
          'Enter a new password or a different email address.',
        );
      _notice = messages.join(' ');
    } catch (error) {
      _error = error.toString();
      if (messages.isNotEmpty) _notice = messages.join(' ');
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading)
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(40),
          child: CircularProgressIndicator(),
        ),
      );
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1050),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'My Profile',
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 16),
              if (_error != null) _feedback(_error!, true),
              if (_notice != null) _feedback(_notice!, false),
              LayoutBuilder(
                builder: (context, box) => Flex(
                  direction: box.maxWidth >= 760
                      ? Axis.horizontal
                      : Axis.vertical,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ExpandedIfWide(
                      wide: box.maxWidth >= 760,
                      child: _identityCard(),
                    ),
                    const SizedBox(width: 16, height: 16),
                    ExpandedIfWide(wide: box.maxWidth >= 760, child: _forms()),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _identityCard() {
    final display = _committee
        ? _name
        : [_first, _last].where((e) => e.isNotEmpty).join(' ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 30,
              backgroundColor: CoopColors.primary,
              foregroundColor: Colors.white,
              child: Text(
                (display.isEmpty ? _email : display)
                    .split(RegExp(r'[\s@._-]+'))
                    .where((s) => s.isNotEmpty)
                    .take(2)
                    .map((s) => s[0].toUpperCase())
                    .join(),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              display.isEmpty ? _email : display,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              _roleLabel,
              style: const TextStyle(
                color: CoopColors.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const Divider(height: 28),
            _info('Sign-in email', _email),
            _info('Account status', 'Active'),
            if (!_committee) ...[
              _info(
                'Department',
                _department.isEmpty ? 'Not recorded' : _department,
              ),
              _info(
                'Created',
                _date(Supabase.instance.client.auth.currentUser?.createdAt),
              ),
              _info(
                'Last sign-in',
                _date(Supabase.instance.client.auth.currentUser?.lastSignInAt),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _forms() => Column(
    children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Personal information',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                if (_committee) ...[
                  _field(
                    'Full name',
                    _name,
                    (v) => _name = v,
                    required: true,
                    max: 160,
                  ),
                  _field(
                    'Contact number',
                    _committeePhone,
                    (v) => _committeePhone = v,
                    max: 30,
                  ),
                  _info('Registered email', _email),
                ] else ...[
                  _field(
                    'First name',
                    _first,
                    (v) => _first = v,
                    required: true,
                  ),
                  _field('Last name', _last, (v) => _last = v, required: true),
                  _field('Contact number', _phone, (v) => _phone = v, max: 30),
                  _field('Department', _department, (v) => _department = v),
                  _field(
                    'Position / job title',
                    _position,
                    (v) => _position = v,
                  ),
                  TextFormField(
                    initialValue: _superAdmin ? _newEmail : _email,
                    readOnly: !_superAdmin,
                    maxLength: 254,
                    keyboardType: TextInputType.emailAddress,
                    decoration: const InputDecoration(
                      labelText: 'Email address',
                    ),
                    onChanged: (v) {
                      _newEmail = v;
                      setState(() {});
                    },
                  ),
                ],
                if (_pendingEmail?.isNotEmpty == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text(
                      'Awaiting email confirmation: $_pendingEmail. Your current sign-in email remains $_email until confirmed.',
                      style: const TextStyle(color: CoopColors.secondaryInk),
                    ),
                  ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _saving || !_profileDirty ? null : _saveProfile,
                  child: Text(_saving ? 'Saving…' : 'Save profile'),
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      Card(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Change password',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              if (_committee)
                _textField('Current password', _currentPasswordController, (v) {
                  _currentPassword = v;
                  setState(() {});
                }, obscure: true),
              _textField('New password', _newPasswordController, (v) {
                _newPassword = v;
                setState(() {});
              }, obscure: true),
              _textField('Confirm new password', _confirmPasswordController, (
                v,
              ) {
                _confirmPassword = v;
                setState(() {});
              }, obscure: true),
              const Text(
                'Use 8–128 characters with uppercase, lowercase, a number and a symbol.',
                style: TextStyle(color: CoopColors.secondaryInk),
              ),
              const SizedBox(height: 14),
              FilledButton(
                onPressed:
                    _saving ||
                        ((_newPassword.isEmpty && _confirmPassword.isEmpty) &&
                            (!_superAdmin ||
                                _newEmail.trim().toLowerCase() ==
                                    _originalEmail.toLowerCase()))
                    ? null
                    : _saveAccount,
                child: Text(_saving ? 'Saving…' : 'Save account changes'),
              ),
            ],
          ),
        ),
      ),
    ],
  );

  Widget _field(
    String label,
    String value,
    ValueChanged<String> changed, {
    bool required = false,
    int max = 100,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextFormField(
      initialValue: value,
      maxLength: max,
      decoration: InputDecoration(labelText: label),
      validator: (raw) {
        final text = raw?.trim() ?? '';
        if (required && text.isEmpty) return 'This field is required.';
        if (text.length > max || RegExp(r'[\x00-\x1f\x7f]').hasMatch(text))
          return 'Enter up to $max characters without control characters.';
        if ((label == 'Contact number') &&
            text.isNotEmpty &&
            (!RegExp(r'^[+\d\s().-]+$').hasMatch(text) ||
                text.replaceAll(RegExp(r'\D'), '').length < 7 ||
                text.replaceAll(RegExp(r'\D'), '').length > 15))
          return 'Enter a valid contact number with 7–15 digits.';
        return null;
      },
      onChanged: (v) {
        changed(v);
        setState(() {});
      },
    ),
  );
  Widget _textField(
    String label,
    TextEditingController controller,
    ValueChanged<String> changed, {
    bool obscure = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(
      controller: controller,
      obscureText: obscure,
      maxLength: 128,
      decoration: InputDecoration(labelText: label),
      onChanged: changed,
    ),
  );
  Widget _info(String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(color: CoopColors.secondaryInk, fontSize: 12),
        ),
        SelectableText(value),
      ],
    ),
  );
  Widget _feedback(String text, bool error) => Container(
    width: double.infinity,
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: error ? const Color(0xFFFFF1F2) : const Color(0xFFECFDF5),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      text,
      style: TextStyle(color: error ? CoopColors.danger : CoopColors.primary),
    ),
  );
  String _date(String? value) {
    if (value == null) return 'Not recorded';
    final d = DateTime.tryParse(value);
    return d == null
        ? 'Not recorded'
        : DateFormat(
            'MMM d, y · h:mm a',
            'en_PH',
          ).format(d.toUtc().add(const Duration(hours: 8)));
  }
}

class ExpandedIfWide extends StatelessWidget {
  const ExpandedIfWide({required this.wide, required this.child, super.key});
  final bool wide;
  final Widget child;
  @override
  Widget build(BuildContext context) => wide ? Expanded(child: child) : child;
}

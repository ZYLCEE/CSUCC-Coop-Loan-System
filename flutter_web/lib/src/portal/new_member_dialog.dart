import 'dart:async';

import 'package:flutter/material.dart';

import '../api/portal_api.dart';
import '../theme/coop_theme.dart';

class NewMemberDialog extends StatefulWidget {
  const NewMemberDialog({super.key, required this.onSubmit});
  final Future<void> Function(
    Map<String, dynamic> payload,
    String temporaryPassword,
  )
  onSubmit;
  @override
  State<NewMemberDialog> createState() => _NewMemberDialogState();
}

class _NewMemberDialogState extends State<NewMemberDialog> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController(),
      _email = TextEditingController(),
      _phone = TextEditingController(),
      _address = TextEditingController(),
      _department = TextEditingController(),
      _password = TextEditingController(),
      _confirm = TextEditingController();
  final _api = PortalApi();
  Timer? _idTimer, _emailTimer;
  String _role = 'Member',
      _membership = 'regular',
      _accountId = '',
      _emailState = '',
      _emailResult = '';
  bool _identityVerified = false, _loadingId = true, _busy = false;
  String? _idError;

  @override
  void initState() {
    super.initState();
    _loadAccountId();
    _idTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _loadAccountId(),
    );
  }

  @override
  void dispose() {
    _idTimer?.cancel();
    _emailTimer?.cancel();
    for (final controller in [
      _name,
      _email,
      _phone,
      _address,
      _department,
      _password,
      _confirm,
    ]) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAccountId() async {
    if (_loadingId && _accountId.isNotEmpty) return;
    if (mounted)
      setState(() {
        _loadingId = true;
        _idError = null;
      });
    try {
      final response = await _api.post('/api/admin/member-account-id');
      final value = response is Map
          ? response['accountNumber']?.toString()
          : null;
      if (value == null || !RegExp(r'^CSUCC-2026-\d{4,}$').hasMatch(value))
        throw const FormatException(
          'The account service returned an invalid ID preview.',
        );
      if (mounted)
        setState(() {
          _accountId = value;
          _idError = null;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          _idError = e.toString();
          _accountId = '';
        });
    } finally {
      if (mounted) setState(() => _loadingId = false);
    }
  }

  void _checkEmail(String raw) {
    _emailTimer?.cancel();
    final value = raw.trim().toLowerCase();
    if (!_validEmail(value)) {
      setState(() {
        _emailState = '';
        _emailResult = '';
      });
      return;
    }
    setState(() {
      _emailState = 'checking';
      _emailResult = '';
    });
    _emailTimer = Timer(const Duration(milliseconds: 450), () async {
      try {
        final response = await _api.post(
          '/api/admin/member-email-check',
          body: {'email': value},
        );
        if (!mounted || _email.text.trim().toLowerCase() != value) return;
        setState(() {
          _emailState = response is Map && response['available'] == true
              ? 'available'
              : 'used';
          _emailResult = '';
        });
      } catch (e) {
        if (!mounted || _email.text.trim().toLowerCase() != value) return;
        setState(() {
          _emailState = 'error';
          _emailResult = e.toString();
        });
      }
    });
  }

  bool _validEmail(String value) {
    if (value.isEmpty ||
        value.length > 100 ||
        !RegExp(
          r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$",
        ).hasMatch(value))
      return false;
    final parts = value.split('@'), local = parts.first, domain = parts.last;
    return local.length <= 64 &&
        !local.startsWith('.') &&
        !local.endsWith('.') &&
        !local.contains('..') &&
        domain.split('.').every((part) => part.length <= 63);
  }

  String? _nameError(String? input) {
    final value = (input ?? '').trim();
    if (value.isEmpty) return 'Full Name is required.';
    if (value.length > 200) return 'Full Name must be 200 characters or fewer.';
    if (!RegExp(r"^[\p{L}\p{M} .'-]+$", unicode: true).hasMatch(value))
      return 'Use letters, spaces, hyphens, apostrophes, or periods.';
    if (RegExp(r'\p{L}', unicode: true).allMatches(value).length < 2)
      return 'Enter a name with at least 2 letters.';
    if (value
        .split(RegExp(r'\s+'))
        .any(
          (word) => !RegExp(r'^[\p{Lu}\p{Lt}]', unicode: true).hasMatch(word),
        ))
      return 'Each word must start with a capital letter (e.g. Juan Dela Cruz).';
    return null;
  }

  String? _emailError(String? value) => value == null || value.trim().isEmpty
      ? 'Email Address is required.'
      : _validEmail(value.trim().toLowerCase())
      ? null
      : 'Enter a valid email address.';
  String? _phoneError(String? value) {
    final phone = (value ?? '').trim(),
        digits = phone.replaceAll(RegExp(r'\D'), '').length;
    if (phone.isEmpty) return 'Contact Number is required.';
    if (phone.length > 20 ||
        !RegExp(r'^\+?[0-9() .-]+$').hasMatch(phone) ||
        digits < 7 ||
        digits > 15)
      return 'Enter a valid contact number with 7–15 digits and at most 20 characters.';
    return null;
  }

  String? _addressError(String? value) => value == null || value.trim().isEmpty
      ? 'Address is required.'
      : value.trim().length > 500
      ? 'Address must be 500 characters or fewer.'
      : null;
  String? _passwordError(String? value) => value == null || value.isEmpty
      ? 'Temporary Password is required.'
      : value.length > 128
      ? 'Temporary Password must be 128 characters or fewer.'
      : !RegExp(r'^(?=.*[A-Z])(?=.*[a-z])(?=.*\d).{8,}$').hasMatch(value)
      ? 'Use at least 8 characters, including uppercase, lowercase and a number.'
      : null;

  void _submit() {
    if (_busy) return;
    final valid = _form.currentState?.validate() == true;
    if (!valid) return;
    if (_loadingId || _accountId.isEmpty || _idError != null) {
      setState(
        () => _idError = 'Wait for the next shared ID to load, then retry.',
      );
      return;
    }
    if (_emailState != 'available') {
      setState(
        () => _emailResult = _emailState == 'used'
            ? 'An account profile with this email already exists.'
            : _emailState == 'error'
            ? 'Retry the protected email availability check before continuing.'
            : 'Wait for the email availability check to finish.',
      );
      return;
    }
    if (_password.text != _confirm.text) {
      setState(() {});
      return;
    }
    if (!_identityVerified) {
      setState(() {});
      return;
    }
    final role = _role;
    final membership = role == 'Member' ? _membership : null;
    final payload = <String, dynamic>{
      'fullName': _name.text.trim(),
      'expectedAccountNumber': _accountId,
      'email': _email.text.trim(),
      'phone': _phone.text.trim(),
      'address': _address.text.trim(),
      'role': role,
      'membershipType': membership,
      'department': role == 'Member' && membership == 'regular'
          ? _department.text.trim()
          : '',
      'identityVerified': true,
    };
    Navigator.pop(context);
    unawaited(widget.onSubmit(payload, _password.text));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Create Account'),
    content: SizedBox(
      width: 760,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 680),
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                SizedBox(
                  width: 330,
                  child: TextFormField(
                    initialValue: _accountId,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: 'ID Number (Auto-generated)',
                      suffixIcon: IconButton(
                        onPressed: _loadingId ? null : _loadAccountId,
                        icon: const Icon(Icons.refresh),
                        tooltip: 'Refresh next shared ID',
                      ),
                      errorText: _idError,
                    ),
                    key: ValueKey('account-id-$_accountId'),
                  ),
                ),
                SizedBox(
                  width: 330,
                  child: TextFormField(
                    controller: _name,
                    enabled: !_busy,
                    maxLength: 200,
                    validator: _nameError,
                    decoration: const InputDecoration(
                      labelText: 'Full Name *',
                      hintText: 'e.g. Juan Dela Cruz',
                    ),
                  ),
                ),
                SizedBox(
                  width: 330,
                  child: TextFormField(
                    controller: _email,
                    enabled: !_busy,
                    maxLength: 100,
                    keyboardType: TextInputType.emailAddress,
                    validator: _emailError,
                    onChanged: _checkEmail,
                    decoration: InputDecoration(
                      labelText: 'Email Address *',
                      suffixIcon: _emailState == 'checking'
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                            )
                          : null,
                    ),
                  ),
                ),
                if (_emailState.isNotEmpty)
                  SizedBox(
                    width: 330,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _emailState == 'available'
                            ? 'Email available'
                            : _emailState == 'used'
                            ? 'Email already used'
                            : _emailState == 'checking'
                            ? 'Checking email…'
                            : _emailResult,
                        style: TextStyle(
                          color: _emailState == 'available'
                              ? CoopColors.forest
                              : _emailState == 'used' || _emailState == 'error'
                              ? CoopColors.danger
                              : CoopColors.secondaryInk,
                        ),
                      ),
                    ),
                  ),
                SizedBox(
                  width: 330,
                  child: TextFormField(
                    controller: _phone,
                    enabled: !_busy,
                    maxLength: 20,
                    keyboardType: TextInputType.phone,
                    validator: _phoneError,
                    decoration: const InputDecoration(
                      labelText: 'Contact Number *',
                    ),
                  ),
                ),
                SizedBox(
                  width: 330,
                  child: TextFormField(
                    controller: _address,
                    enabled: !_busy,
                    maxLength: 500,
                    validator: _addressError,
                    decoration: const InputDecoration(labelText: 'Address *'),
                  ),
                ),
                SizedBox(
                  width: 330,
                  child: DropdownButtonFormField<String>(
                    initialValue: _role,
                    decoration: const InputDecoration(labelText: 'Role *'),
                    items: const ['Member', 'Admin', 'Super Admin']
                        .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                        .toList(),
                    onChanged: _busy
                        ? null
                        : (v) => setState(() {
                            if (v != null) {
                              _role = v;
                              if (v != 'Member') _department.clear();
                            }
                          }),
                  ),
                ),
                if (_role == 'Member')
                  SizedBox(
                    width: 330,
                    child: DropdownButtonFormField<String>(
                      initialValue: _membership,
                      decoration: const InputDecoration(
                        labelText: 'Membership Type *',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'regular',
                          child: Text('Regular Member'),
                        ),
                        DropdownMenuItem(
                          value: 'associate',
                          child: Text('Associate Member'),
                        ),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) => setState(() {
                              if (v != null) {
                                _membership = v;
                                if (v == 'associate') _department.clear();
                              }
                            }),
                    ),
                  ),
                if (_role == 'Member' && _membership == 'regular')
                  SizedBox(
                    width: 330,
                    child: TextFormField(
                      controller: _department,
                      enabled: !_busy,
                      maxLength: 200,
                      validator: (v) => v == null || v.trim().isEmpty
                          ? 'Department is required for Regular Members.'
                          : v.trim().length > 200
                          ? 'Department must be 200 characters or fewer.'
                          : null,
                      decoration: const InputDecoration(
                        labelText: 'Department *',
                      ),
                    ),
                  ),
                SizedBox(
                  width: 330,
                  child: TextFormField(
                    controller: _password,
                    enabled: !_busy,
                    obscureText: true,
                    maxLength: 128,
                    validator: _passwordError,
                    decoration: const InputDecoration(
                      labelText: 'Temporary Password *',
                    ),
                  ),
                ),
                SizedBox(
                  width: 330,
                  child: TextFormField(
                    controller: _confirm,
                    enabled: !_busy,
                    obscureText: true,
                    maxLength: 128,
                    validator: (v) => v == null || v.isEmpty
                        ? 'Please confirm the temporary password.'
                        : v != _password.text
                        ? 'Temporary passwords do not match.'
                        : null,
                    decoration: const InputDecoration(
                      labelText: 'Confirm Temporary Password *',
                    ),
                  ),
                ),
                const SizedBox(
                  width: 690,
                  child: Text(
                    'The member must change the temporary password on their next sign-in. The secure account service emails the credentials after successful creation.',
                    style: TextStyle(color: CoopColors.secondaryInk),
                  ),
                ),
                SizedBox(
                  width: 690,
                  child: CheckboxListTile(
                    value: _identityVerified,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _identityVerified = v == true),
                    title: const Text(
                      'I confirm this person’s identity has been verified.',
                    ),
                    subtitle: const Text(
                      'Confirm the person’s identity in person before creating this account.',
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
                if (!_identityVerified)
                  const SizedBox(
                    width: 690,
                    child: Text(
                      'Identity verification is required before account creation.',
                      style: TextStyle(color: CoopColors.danger),
                    ),
                  ),
                if (_emailResult.isNotEmpty && _emailState != 'available')
                  SizedBox(
                    width: 690,
                    child: Text(
                      _emailResult,
                      style: const TextStyle(color: CoopColors.danger),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _busy ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _busy ? null : _submit,
        child: const Text('Continue to Verify'),
      ),
    ],
  );
}

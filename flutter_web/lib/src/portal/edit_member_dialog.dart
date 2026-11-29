import 'package:flutter/material.dart';

import '../theme/coop_theme.dart';

class EditMemberDialog extends StatefulWidget {
  const EditMemberDialog({
    super.key,
    required this.account,
    required this.onSubmit,
  });
  final Map<String, dynamic> account;
  final Future<void> Function(Map<String, dynamic>) onSubmit;

  @override
  State<EditMemberDialog> createState() => _EditMemberDialogState();
}

class _EditMemberDialogState extends State<EditMemberDialog> {
  final _form = GlobalKey<FormState>();
  late final TextEditingController _name, _email, _phone, _address, _department;
  late String _role, _membership;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final a = widget.account;
    _name = TextEditingController(text: '${a['fullName'] ?? ''}');
    _email = TextEditingController(text: '${a['email'] ?? ''}');
    _phone = TextEditingController(text: '${a['phone'] ?? ''}');
    _address = TextEditingController(text: '${a['address'] ?? ''}');
    _department = TextEditingController(text: '${a['department'] ?? ''}');
    _role = a['role'] == 'Admin' ? 'Admin' : 'Member';
    _membership = a['membershipType'] == 'associate' ? 'associate' : 'regular';
  }

  @override
  void dispose() {
    for (final c in [_name, _email, _phone, _address, _department]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _nameError(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Full Name is required.';
    if (s.length > 200) return 'Full Name must be 200 characters or fewer.';
    if (!RegExp(r"^[\p{L}\p{M} .'-]+$", unicode: true).hasMatch(s))
      return 'Use letters, spaces, hyphens, apostrophes, or periods.';
    if (RegExp(r'\p{L}', unicode: true).allMatches(s).length < 2)
      return 'Enter a name with at least 2 letters.';
    if (s
        .split(RegExp(r'\s+'))
        .any((w) => !RegExp(r'^[\p{Lu}\p{Lt}]', unicode: true).hasMatch(w)))
      return 'Each word must start with a capital letter.';
    return null;
  }

  String? _emailError(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Email Address is required.';
    if (s.length > 100) return 'Email Address must be 100 characters or fewer.';
    if (!RegExp(
      r"^[A-Za-z0-9.!#$%&'*+/=?^_`{|}~-]+@[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?(?:\.[A-Za-z0-9](?:[A-Za-z0-9-]*[A-Za-z0-9])?)+$",
    ).hasMatch(s))
      return 'Enter a valid email address.';
    final parts = s.split('@');
    if (parts[0].length > 64 ||
        parts[0].startsWith('.') ||
        parts[0].endsWith('.') ||
        parts[0].contains('..'))
      return 'The part before @ must be valid and 64 characters or fewer.';
    if (parts[1].split('.').any((label) => label.length > 63))
      return 'Enter a valid email domain.';
    return null;
  }

  String? _phoneError(String? v) {
    final s = v?.trim() ?? '';
    if (s.isEmpty) return 'Contact Number is required.';
    final digits = s.replaceAll(RegExp(r'\D'), '').length;
    if (s.length > 20 ||
        !RegExp(r'^\+?[0-9() .-]+$').hasMatch(s) ||
        digits < 7 ||
        digits > 15)
      return 'Use a valid contact number with 7–15 digits.';
    return null;
  }

  void _submit() async {
    if (_busy || !(_form.currentState?.validate() ?? false)) return;
    setState(() => _busy = true);
    final role = _role;
    final membership = role == 'Member' ? _membership : null;
    final payload = <String, dynamic>{
      'fullName': _name.text.trim(),
      'expectedAccountNumber': widget.account['idNumber'],
      'email': _email.text.trim(),
      'phone': _phone.text.trim(),
      'address': _address.text.trim(),
      'role': role,
      'membershipType': membership,
      'department': role == 'Member' && membership == 'regular'
          ? _department.text.trim()
          : '',
    };
    Navigator.pop(context);
    await widget.onSubmit(payload);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Edit Account · ${widget.account['idNumber'] ?? ''}'),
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
                    controller: _name,
                    enabled: !_busy,
                    maxLength: 200,
                    validator: _nameError,
                    decoration: const InputDecoration(labelText: 'Full Name *'),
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
                    decoration: const InputDecoration(
                      labelText: 'Email Address *',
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
                    validator: (v) => v == null || v.trim().isEmpty
                        ? 'Address is required.'
                        : v.trim().length > 500
                        ? 'Address must be 500 characters or fewer.'
                        : null,
                    decoration: const InputDecoration(labelText: 'Address *'),
                  ),
                ),
                SizedBox(
                  width: 330,
                  child: DropdownButtonFormField<String>(
                    initialValue: _role,
                    decoration: const InputDecoration(labelText: 'Role *'),
                    items: const ['Member', 'Admin']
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
                const SizedBox(
                  width: 690,
                  child: Text(
                    'Changes are checked by the secure account service. Promoting an account to Super Admin is not available here.',
                    style: TextStyle(color: CoopColors.secondaryInk),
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

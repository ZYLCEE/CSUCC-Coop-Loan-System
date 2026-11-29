import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../auth/portal_auth.dart';
import '../theme/coop_theme.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({required this.onAuthenticated, super.key});
  final ValueChanged<PortalIdentity> onAuthenticated;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _passwordFocus = FocusNode();
  bool _showPassword = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || !(_formKey.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final identity = await PortalAuth().signIn(
        _emailController.text,
        _passwordController.text,
      );
      if (!mounted) return;
      _passwordController.clear();
      widget.onAuthenticated(identity);
    } on AuthException catch (error) {
      if (mounted) {
        setState(() => _error = _friendlyAuthError(error.message));
      }
    } on PortalSessionException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on FunctionException catch (error) {
      if (mounted) {
        setState(
          () => _error =
              error.details?.toString() ??
              'Your portal access could not be checked. Please retry.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'We could not connect to the portal. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _friendlyAuthError(String message) {
    final normalized = message.toLowerCase();
    if (normalized.contains('invalid_credentials') ||
        normalized.contains('invalid login credential') ||
        normalized.contains('email_not_confirmed') ||
        normalized.contains('email not confirmed')) {
      return 'Invalid email or password.';
    }
    if (normalized.contains('network') || normalized.contains('fetch')) {
      return 'Cannot connect to the login server. Please check your internet connection.';
    }
    if (message == 'Sign in could not be completed.') return message;
    return 'Login failed. Please try again.';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 820;
        return Stack(
          fit: StackFit.expand,
          children: [
            const _CampusBackdrop(),
            SafeArea(
              child: Column(
                children: [
                  const _UniversityHeader(),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: EdgeInsets.symmetric(
                        horizontal: compact ? 20 : 48,
                        vertical: compact ? 20 : 30,
                      ),
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          minHeight: (constraints.maxHeight - 120)
                              .clamp(0.0, 1200.0)
                              .toDouble(),
                        ),
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 1120),
                            child: compact
                                ? Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const _PortalBrand(compact: true),
                                      const SizedBox(height: 22),
                                      _loginCard(),
                                    ],
                                  )
                                : Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      const Expanded(child: _PortalBrand()),
                                      const SizedBox(width: 64),
                                      Expanded(child: _loginCard()),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    ),
  );

  Widget _loginCard() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 384),
      child: Card(
        elevation: 12,
        shadowColor: Colors.black.withValues(alpha: .34),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
          child: AutofillGroup(
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Log In',
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      color: const Color(0xFF093D2C),
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Sign in to access your management dashboard.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF53606F), fontSize: 13),
                  ),
                  const SizedBox(height: 20),
                  const _FieldLabel('Email Address'),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    autofillHints: const [
                      AutofillHints.username,
                      AutofillHints.email,
                    ],
                    autocorrect: false,
                    inputFormatters: [
                      FilteringTextInputFormatter.deny(RegExp(r'\s')),
                    ],
                    decoration: const InputDecoration(
                      hintText: 'Enter your email address',
                      prefixIcon: Icon(Icons.mail_outline, size: 19),
                    ),
                    validator: (value) {
                      final email = value?.trim() ?? '';
                      if (email.isEmpty) return 'Enter your email address.';
                      if (email.length > 254 ||
                          !RegExp(
                            r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                          ).hasMatch(email)) {
                        return 'Please enter a valid email address.';
                      }
                      return null;
                    },
                    onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
                  ),
                  const SizedBox(height: 14),
                  const _FieldLabel('Password'),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _passwordController,
                    focusNode: _passwordFocus,
                    obscureText: !_showPassword,
                    textInputAction: TextInputAction.done,
                    autofillHints: const [AutofillHints.password],
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      hintText: 'Enter your password',
                      prefixIcon: const Icon(Icons.lock_outline, size: 19),
                      suffixIcon: IconButton(
                        tooltip: _showPassword
                            ? 'Hide password'
                            : 'Show password',
                        onPressed: () =>
                            setState(() => _showPassword = !_showPassword),
                        icon: Icon(
                          _showPassword
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                          size: 19,
                        ),
                      ),
                    ),
                    validator: (value) => value == null || value.isEmpty
                        ? 'Enter your password.'
                        : null,
                    onFieldSubmitted: (_) => _submit(),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFFFF0F0),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFF3C8C8)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(
                            Icons.error_outline,
                            size: 18,
                            color: CoopColors.danger,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              style: const TextStyle(
                                color: CoopColors.danger,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 20),
                  FilledButton.icon(
                    onPressed: _busy ? null : _submit,
                    icon: _busy
                        ? const SizedBox(
                            width: 17,
                            height: 17,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.login, size: 19),
                    label: Text(_busy ? 'Signing in…' : 'Sign In'),
                  ),
                  const SizedBox(height: 12),
                  const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.verified_user_outlined,
                        size: 15,
                        color: CoopColors.secondaryInk,
                      ),
                      SizedBox(width: 6),
                      Text(
                        'Authorized cooperative personnel only',
                        style: TextStyle(
                          color: CoopColors.secondaryInk,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _CampusBackdrop extends StatelessWidget {
  const _CampusBackdrop();

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Image.asset(
        'assets/images/csu-cabadbaran-campus.jpg',
        fit: BoxFit.cover,
        alignment: const Alignment(0, .15),
      ),
      DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: const Alignment(-.8, -1),
            end: const Alignment(.7, 1),
            colors: [
              CoopColors.forest.withValues(alpha: .91),
              const Color(0xFF005764).withValues(alpha: .67),
              CoopColors.primary.withValues(alpha: .72),
              CoopColors.forest.withValues(alpha: .78),
            ],
            stops: const [0, .38, .72, 1],
          ),
        ),
      ),
    ],
  );
}

class _UniversityHeader extends StatelessWidget {
  const _UniversityHeader();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 18, 24, 8),
    child: Row(
      children: [
        Image.asset(
          'assets/images/csu-cabadbaran-logo.png',
          width: 42,
          height: 42,
          fit: BoxFit.contain,
        ),
        const SizedBox(width: 12),
        Container(width: 1, height: 34, color: Colors.white70),
        const SizedBox(width: 12),
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'CARAGA STATE UNIVERSITY',
              style: TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w800,
                letterSpacing: .35,
              ),
            ),
            Text(
              'Cabadbaran Campus',
              style: TextStyle(color: Colors.white, fontSize: 12),
            ),
          ],
        ),
      ],
    ),
  );
}

class _PortalBrand extends StatelessWidget {
  const _PortalBrand({this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Image.asset(
        'assets/images/csucc-logo.png',
        width: compact ? 112 : 218,
        height: compact ? 100 : 192,
        fit: BoxFit.contain,
      ),
      const SizedBox(height: 4),
      Text.rich(
        const TextSpan(
          style: TextStyle(
            color: Colors.white,
            fontSize: 30,
            height: 1.15,
            fontWeight: FontWeight.w800,
            letterSpacing: -.8,
          ),
          children: [
            TextSpan(
              text: 'CSUCC',
              style: TextStyle(color: CoopColors.sunshine),
            ),
            TextSpan(text: ' ERMPC Management Portal'),
          ],
        ),
        textAlign: TextAlign.center,
      ),
      const SizedBox(height: 10),
      const Text(
        'Empowering efficient and secure cooperative management.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.white, fontSize: 14, height: 1.5),
      ),
    ],
  );
}

class _FieldLabel extends StatelessWidget {
  const _FieldLabel(this.label);
  final String label;

  @override
  Widget build(BuildContext context) => Text(
    label,
    style: const TextStyle(
      color: CoopColors.primary,
      fontSize: 13,
      fontWeight: FontWeight.w600,
    ),
  );
}

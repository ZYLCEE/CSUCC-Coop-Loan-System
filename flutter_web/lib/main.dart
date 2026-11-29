import 'package:flutter/material.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'src/auth/portal_auth.dart';
import 'src/portal/portal_home.dart';
import 'src/theme/coop_theme.dart';
import 'src/ui/login_page.dart';

const _supabaseUrl = String.fromEnvironment('SUPABASE_URL');
const _supabaseKey = String.fromEnvironment('SUPABASE_PUBLISHABLE_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('en_PH');
  if (_supabaseUrl.isNotEmpty && _supabaseKey.isNotEmpty) {
    await Supabase.initialize(url: _supabaseUrl, publishableKey: _supabaseKey);
  }
  runApp(const CoopAdminApp());
}

class CoopAdminApp extends StatelessWidget {
  const CoopAdminApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'CSUCC ERMPC Management Portal',
    debugShowCheckedModeBanner: false,
    theme: buildCoopTheme(),
    home: _supabaseUrl.isEmpty || _supabaseKey.isEmpty
        ? const _ConfigurationPage()
        : const _PortalGate(),
  );
}

class _PortalGate extends StatefulWidget {
  const _PortalGate();

  @override
  State<_PortalGate> createState() => _PortalGateState();
}

class _PortalGateState extends State<_PortalGate> {
  late Future<PortalIdentity?> _restore = PortalAuth().restoreSession();

  void _retry() => setState(() => _restore = PortalAuth().restoreSession());

  @override
  Widget build(BuildContext context) => FutureBuilder<PortalIdentity?>(
    future: _restore,
    builder: (context, snapshot) {
      if (snapshot.connectionState != ConnectionState.done) {
        return const Scaffold(
          backgroundColor: CoopColors.forest,
          body: Center(
            child: CircularProgressIndicator(color: CoopColors.sunshine),
          ),
        );
      }
      final identity = snapshot.data;
      if (identity != null) {
        return PortalHome(
          identity: identity,
          onSignedOut: () => setState(() => _restore = Future.value(null)),
        );
      }
      if (snapshot.hasError) {
        return _SessionErrorPage(onRetry: _retry);
      }
      return LoginPage(
        onAuthenticated: (identity) =>
            setState(() => _restore = Future.value(identity)),
      );
    },
  );
}

class _SessionErrorPage extends StatelessWidget {
  const _SessionErrorPage({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CoopColors.forest,
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.cloud_off_outlined,
                  size: 38,
                  color: CoopColors.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'Your portal session could not be checked.',
                  style: Theme.of(context).textTheme.titleMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 18),
                FilledButton(onPressed: onRetry, child: const Text('Retry')),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _ConfigurationPage extends StatelessWidget {
  const _ConfigurationPage();

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: CoopColors.forest,
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.settings_outlined,
                  size: 40,
                  color: CoopColors.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  'Supabase configuration is missing',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                const Text(
                  'Build with SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY. '
                  'Never place a service-role key in the Flutter app.',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

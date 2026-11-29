import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

const _apiBase = String.fromEnvironment('COOP_API_BASE_URL');

class PortalIdentity {
  const PortalIdentity({
    required this.role,
    required this.name,
    required this.email,
  });

  final String role;
  final String name;
  final String email;

  String get label => switch (role) {
    'super_admin' => 'Super Admin',
    'admin' => 'Admin',
    'crecom_member' => 'CRECOM Member',
    'bod_member' => 'BOD Member',
    _ => 'Portal User',
  };
}

class PortalSessionException implements Exception {
  const PortalSessionException(this.message, this.statusCode);
  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

class PortalAuth {
  PortalAuth({SupabaseClient? client, http.Client? httpClient})
    : _supabase = client ?? Supabase.instance.client,
      _http = httpClient ?? http.Client();

  final SupabaseClient _supabase;
  final http.Client _http;

  Future<PortalIdentity> signIn(String email, String password) async {
    final result = await _supabase.auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
    final user = result.user;
    if (user == null) {
      throw const AuthException('Sign in could not be completed.');
    }

    try {
      final session = result.session;
      if (session == null) {
        throw const AuthException('Sign in could not be completed.');
      }
      final identity = await _authorizeUser(user);
      await _sessionAction('start', session.accessToken);
      return identity;
    } catch (_) {
      await _supabase.auth.signOut();
      rethrow;
    }
  }

  Future<PortalIdentity?> restoreSession() async {
    final session = _supabase.auth.currentSession;
    if (session == null) return null;
    try {
      final identity = await _authorizeUser(session.user);
      await _sessionAction('start', session.accessToken);
      return identity;
    } on AuthException {
      await _supabase.auth.signOut();
      return null;
    } on PortalSessionException catch (error) {
      if (error.statusCode == 401 || error.statusCode == 403) {
        await _supabase.auth.signOut();
        return null;
      }
      rethrow;
    }
  }

  Future<void> signOut() async {
    final session = _supabase.auth.currentSession;
    if (session != null) {
      await _sessionAction('logout', session.accessToken);
    }
    await _supabase.auth.signOut();
  }

  Future<PortalIdentity> _authorizeUser(User user) async {
    final metadata = user.appMetadata;
    final rawRole = metadata['role']?.toString();
    final admin =
        rawRole == 'admin' ||
        rawRole == 'coop_admin' ||
        rawRole == 'super_admin';
    if (admin) {
      if (metadata['account_status'] != null &&
          metadata['account_status'] != 'active') {
        throw const AuthException(
          'This account is blocked or inactive. Please contact your system administrator.',
        );
      }
      final role = rawRole == 'super_admin' ? 'super_admin' : 'admin';
      return PortalIdentity(
        role: role,
        name: _displayName(user),
        email: user.email ?? '',
      );
    }

    if (rawRole == 'crecom_member' || rawRole == 'bod_member') {
      final response = await _supabase.rpc('portal_session_access');
      final access = response is Map ? response : const <String, dynamic>{};
      if (access['setupRequired'] == true || access['setup_required'] == true) {
        throw const AuthException(
          'Complete the password setup from your committee invitation before signing in.',
        );
      }
      final allowed = access['allowed'] == true;
      final role = access['role']?.toString();
      if (!allowed || role != rawRole) {
        throw const AuthException(
          'Committee access is inactive or unavailable.',
        );
      }
      return PortalIdentity(
        role: rawRole!,
        name: access['name']?.toString() ?? _displayName(user),
        email: access['email']?.toString() ?? user.email ?? '',
      );
    }

    throw const AuthException(
      'This account is not authorized for the admin portal.',
    );
  }

  Future<void> _sessionAction(String operation, String token) async {
    final origin = _apiBase.isNotEmpty ? _apiBase : Uri.base.origin;
    final uri = Uri.parse(origin).resolve('/api/portal-session');
    final response = await _http
        .post(
          uri,
          headers: {
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
          body: jsonEncode({'operation': operation, 'idleSeconds': 0}),
        )
        .timeout(const Duration(seconds: 15));
    final decoded = jsonDecode(response.body);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map ? decoded['error']?.toString() : null;
      throw PortalSessionException(
        message ?? 'Portal session could not be checked.',
        response.statusCode,
      );
    }
  }

  String _displayName(User user) {
    final metadata = user.userMetadata ?? const <String, dynamic>{};
    final fullName = metadata['full_name']?.toString().trim();
    if (fullName != null && fullName.isNotEmpty) return fullName;
    return user.email?.split('@').first ?? 'Portal User';
  }
}

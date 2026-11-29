import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

const _apiBase = String.fromEnvironment('COOP_API_BASE_URL');

class PortalApiException implements Exception {
  const PortalApiException(this.message, this.statusCode);
  final String message;
  final int statusCode;

  @override
  String toString() => message;
}

/// Authenticated access to the existing Next.js API routes.
/// A Supabase user token is sent on every request; no server secret is stored here.
class PortalApi {
  PortalApi({SupabaseClient? supabase, http.Client? client})
    : _supabase = supabase ?? Supabase.instance.client,
      _client = client ?? http.Client();

  final SupabaseClient _supabase;
  final http.Client _client;

  Future<dynamic> get(String path) => _send('GET', path);

  Future<dynamic> post(String path, {Object? body}) =>
      _send('POST', path, body: body);

  Future<dynamic> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);

  Future<dynamic> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<dynamic> delete(String path, {Object? body}) =>
      _send('DELETE', path, body: body);

  Future<dynamic> postMultipart(
    String path, {
    required Uint8List bytes,
    required String filename,
    required Map<String, dynamic> fields,
  }) async {
    final token = _supabase.auth.currentSession?.accessToken;
    if (token == null || token.isEmpty) {
      throw const PortalApiException('Sign in to continue.', 401);
    }
    final base = _apiBase.isNotEmpty ? Uri.parse(_apiBase) : Uri.base;
    final request =
        http.MultipartRequest(
            'POST',
            base.resolve(path.startsWith('/') ? path : '/$path'),
          )
          ..headers.addAll({
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
            'Cache-Control': 'no-store',
          })
          ..fields['metadata'] = jsonEncode(fields)
          ..files.add(
            http.MultipartFile.fromBytes('file', bytes, filename: filename),
          );
    final streamed = await _client
        .send(request)
        .timeout(const Duration(seconds: 60));
    final response = await http.Response.fromStream(streamed);
    dynamic decoded;
    if (response.body.isNotEmpty) {
      try {
        decoded = jsonDecode(response.body);
      } on FormatException {
        decoded = response.body;
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PortalApiException(
        decoded is Map
            ? decoded['error']?.toString() ??
                  'The upload could not be completed.'
            : 'The upload could not be completed.',
        response.statusCode,
      );
    }
    return decoded;
  }

  Future<dynamic> _send(String method, String path, {Object? body}) async {
    final token = _supabase.auth.currentSession?.accessToken;
    if (token == null || token.isEmpty) {
      throw const PortalApiException('Sign in to continue.', 401);
    }
    final base = _apiBase.isNotEmpty ? Uri.parse(_apiBase) : Uri.base;
    final uri = base.resolve(path.startsWith('/') ? path : '/$path');
    final request = http.Request(method, uri)
      ..headers.addAll({
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
        if (body != null) 'Content-Type': 'application/json',
        'Cache-Control': 'no-store',
      });
    if (body != null) request.body = jsonEncode(body);
    final streamed = await _client
        .send(request)
        .timeout(const Duration(seconds: 30));
    final response = await http.Response.fromStream(streamed);
    dynamic decoded;
    if (response.body.isNotEmpty) {
      try {
        decoded = jsonDecode(response.body);
      } on FormatException {
        decoded = response.body;
      }
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = decoded is Map ? decoded['error']?.toString() : null;
      throw PortalApiException(
        message ?? 'The portal request could not be completed.',
        response.statusCode,
      );
    }
    return decoded;
  }
}

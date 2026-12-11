import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

/// Tiny client for the BotherMe FastAPI backend (see bother_me/backend/README.md).
///
/// Usage:
///   final friends = await Api.get('/friends') as List;
///   await Api.patch('/users/me', {'status': 'irl'});
class Api {
  /// Shared HTTPS API used by Android and iOS.
  static String get baseUrl => 'https://echo-venus-mankind.ngrok-free.dev';

  static Future<Map<String, String>> _headers() async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    return {
      'Content-Type': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
    };
  }

  static dynamic _handle(http.Response res) {
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return res.body.isEmpty ? null : jsonDecode(res.body);
    }
    throw ApiException(res.statusCode, res.body);
  }

  static Future<dynamic> get(String path) async => _handle(
    await http.get(Uri.parse('$baseUrl$path'), headers: await _headers()),
  );

  static Future<dynamic> post(String path, [Object? body]) async => _handle(
    await http.post(
      Uri.parse('$baseUrl$path'),
      headers: await _headers(),
      body: jsonEncode(body ?? {}),
    ),
  );

  static Future<dynamic> put(String path, Object body) async => _handle(
    await http.put(
      Uri.parse('$baseUrl$path'),
      headers: await _headers(),
      body: jsonEncode(body),
    ),
  );

  static Future<dynamic> patch(String path, Object body) async => _handle(
    await http.patch(
      Uri.parse('$baseUrl$path'),
      headers: await _headers(),
      body: jsonEncode(body),
    ),
  );

  static Future<dynamic> delete(String path) async => _handle(
    await http.delete(Uri.parse('$baseUrl$path'), headers: await _headers()),
  );

  /// The signed-in user's Postgres row, or null if they haven't registered yet.
  static Future<Map<String, dynamic>?> fetchMe() async {
    try {
      return await get('/users/me') as Map<String, dynamic>;
    } on ApiException catch (e) {
      if (e.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Creates the Postgres row linked to the current Firebase user (by firebase_uid).
  static Future<void> registerMe(String username, String? fullName) async {
    await post('/users/me', {
      'username': username,
      if (fullName != null && fullName.isNotEmpty) 'full_name': fullName,
    });
  }
}

class ApiException implements Exception {
  final int statusCode;
  final String body;
  ApiException(this.statusCode, this.body);

  @override
  String toString() => 'ApiException($statusCode): $body';
}

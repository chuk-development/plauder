import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'config.dart';
import 'kv.dart';

class AuthSession {
  AuthSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.email,
  });
  final String accessToken;
  final String refreshToken;

  /// Seconds since epoch.
  final int expiresAt;
  final String email;

  bool get expiresSoon =>
      DateTime.now().millisecondsSinceEpoch ~/ 1000 > expiresAt - 60;

  Map<String, Object> toJson() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_at': expiresAt,
    'email': email,
  };

  static AuthSession fromGoTrue(Map<String, dynamic> j, {String? email}) =>
      AuthSession(
        accessToken: j['access_token'] as String,
        refreshToken: j['refresh_token'] as String,
        expiresAt:
            (j['expires_at'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch ~/ 1000 +
                ((j['expires_in'] as num?)?.toInt() ?? 3600),
        email:
            email ??
            ((j['user'] as Map?)?['email'] as String?) ??
            (j['email'] as String? ?? ''),
      );
}

/// Thrown by [Auth]. [network] = try again later, never a logout.
class AuthError implements Exception {
  AuthError(this.message, {this.network = false});
  final String message;
  final bool network;
  @override
  String toString() => message;
}

/// Minimal Supabase GoTrue client: password login and token refresh.
///
/// The full Supabase SDK made the app ~5 MB bigger for two HTTP calls.
/// A failed refresh for lack of network keeps the session. Only the user's
/// own "Abmelden" removes it.
class Auth {
  Auth._(this._prefs);
  final Kv _prefs;
  static Auth? _i;
  static Auth get instance => _i!;

  static const _key = 'auth_session';
  final ValueNotifier<AuthSession?> session = ValueNotifier(null);
  Future<AuthSession>? _refreshing;

  static Future<Auth> load() async {
    if (_i != null) return _i!;
    final a = _i = Auth._(await Kv.load());
    a._readStored();
    return a;
  }

  void _readStored() {
    final raw = _prefs.getString(_key);
    if (raw == null) {
      session.value = null;
      return;
    }
    final j = jsonDecode(raw) as Map<String, dynamic>;
    session.value = AuthSession(
      accessToken: j['access_token'] as String,
      refreshToken: j['refresh_token'] as String,
      expiresAt: j['expires_at'] as int,
      email: j['email'] as String? ?? '',
    );
  }

  Future<void> _store(AuthSession s) async {
    await _prefs.set(_key, jsonEncode(s.toJson()));
    session.value = s;
  }

  Map<String, String> get _headers => {
    'apikey': supabaseAnonKey,
    'Content-Type': 'application/json',
  };

  Future<Map<String, dynamic>> _token(
    String grant,
    Map<String, String> body,
  ) async {
    final http.Response res;
    try {
      res = await http
          .post(
            Uri.parse('$supabaseUrl/auth/v1/token?grant_type=$grant'),
            headers: _headers,
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw AuthError('Zeitüberschreitung', network: true);
    } on SocketException catch (e) {
      throw AuthError('Kein Netz: ${e.message}', network: true);
    } on http.ClientException catch (e) {
      throw AuthError('Verbindung: ${e.message}', network: true);
    }
    final j = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    if (res.statusCode >= 500 || res.statusCode == 429) {
      throw AuthError('Server ${res.statusCode}', network: true);
    }
    if (res.statusCode != 200) {
      throw AuthError(
        (j['error_description'] ??
                j['msg'] ??
                j['message'] ??
                'Fehler ${res.statusCode}')
            .toString(),
      );
    }
    return j;
  }

  Future<void> signIn(String email, String password) async {
    final j = await _token('password', {'email': email, 'password': password});
    await _store(AuthSession.fromGoTrue(j, email: email));
  }

  /// A valid access token. Refreshes when it is about to expire.
  Future<String> accessToken() async {
    // The Android service engine may have refreshed in the meantime.
    await _prefs.reload();
    _readStored();
    final s = session.value;
    if (s == null) throw AuthError('Nicht angemeldet');
    if (!s.expiresSoon) return s.accessToken;
    _refreshing ??= _refresh(s).whenComplete(() => _refreshing = null);
    return (await _refreshing!).accessToken;
  }

  Future<AuthSession> _refresh(AuthSession s) async {
    final j = await _token('refresh_token', {'refresh_token': s.refreshToken});
    final next = AuthSession.fromGoTrue(j, email: s.email);
    await _store(next);
    return next;
  }

  Future<void> signOut() async {
    await _prefs.remove(_key);
    session.value = null;
  }
}

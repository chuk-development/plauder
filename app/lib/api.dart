import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

import 'auth.dart';
import 'config.dart';

/// What went wrong with one API call, sorted by what the queue must do.
enum ApiFailure {
  /// No network, timeout, 5xx, 429: keep the row, try again later.
  retry,

  /// 401: the token is bad. Keep the row, wait for a new login.
  auth,

  /// 402: no credits. Keep the row, wait until the user tops up.
  payment,

  /// Any other 4xx: this request will never work.
  fatal,
}

class ApiException implements Exception {
  ApiException(this.failure, this.message, {this.status});
  final ApiFailure failure;
  final String message;
  final int? status;
  @override
  String toString() => 'ApiException($status, $failure): $message';
}

class CleanupResult {
  CleanupResult(this.content, this.finishReason);
  final String content;
  final String? finishReason;
}

/// Client for api.chuk.chat. The server stores account and usage only.
String? _provider(String model) {
  for (final m in cleanupModels) {
    if (m.id == model) return m.provider;
  }
  return null;
}

class ChukApi {
  ChukApi({http.Client? client}) : _http = client ?? _keepAliveClient();
  final http.Client _http;

  /// dart:io drops an idle connection after 15 s. A dictation is often
  /// longer, so the upload after it paid for a new TLS handshake each time.
  static http.Client _keepAliveClient() =>
      IOClient(HttpClient()..idleTimeout = const Duration(minutes: 3));

  DateTime _warmedAt = DateTime(0);

  /// Called when a recording starts: refreshes the login token if it is
  /// about to expire and opens the TLS connection, while the user speaks.
  /// The upload after the stop then starts at once. Errors do not matter
  /// here; the real request handles them.
  Future<void> warmUp() async {
    final now = DateTime.now();
    if (now.difference(_warmedAt) < const Duration(seconds: 20)) return;
    _warmedAt = now;
    try {
      await _token();
      await _http
          .get(Uri.parse('$apiBase/health'))
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  static const _timeout = Duration(seconds: 60);

  Future<String> _token() async {
    try {
      return await Auth.instance.accessToken();
    } on AuthError catch (e) {
      throw ApiException(
        e.network ? ApiFailure.retry : ApiFailure.auth,
        e.message,
      );
    }
  }

  ApiException _fromResponse(int status, String body) {
    String msg = body;
    try {
      final j = jsonDecode(body);
      if (j is Map) {
        final e = j['error'] ?? j['detail'];
        msg = e is Map ? '${e['message'] ?? e}' : '$e';
      }
    } catch (_) {}
    if (msg.length > 300) msg = msg.substring(0, 300);
    final f = switch (status) {
      401 || 403 => ApiFailure.auth,
      402 => ApiFailure.payment,
      408 || 425 || 429 => ApiFailure.retry,
      >= 500 => ApiFailure.retry,
      _ => ApiFailure.fatal,
    };
    return ApiException(f, msg, status: status);
  }

  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      return await f().timeout(_timeout);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException(ApiFailure.retry, 'Timed out');
    } on SocketException catch (e) {
      throw ApiException(ApiFailure.retry, 'No network: ${e.message}');
    } on http.ClientException catch (e) {
      throw ApiException(ApiFailure.retry, 'Connection: ${e.message}');
    } on HandshakeException catch (e) {
      throw ApiException(ApiFailure.retry, 'TLS: ${e.message}');
    }
  }

  Future<String> transcribe({
    required File audio,
    required String model,
    String prompt = '',
    String language = '',
  }) => _guard(() async {
    final req =
        http.MultipartRequest(
            'POST',
            Uri.parse('$apiBase/v1/audio/transcriptions'),
          )
          ..headers['Authorization'] = 'Bearer ${await _token()}'
          ..fields['model'] = model
          ..fields['response_format'] = 'json'
          ..fields['temperature'] = '0'
          ..files.add(await http.MultipartFile.fromPath('file', audio.path));
    if (prompt.isNotEmpty) req.fields['prompt'] = prompt;
    if (language.isNotEmpty) req.fields['language'] = language;
    final res = await http.Response.fromStream(await _http.send(req));
    final body = utf8.decode(res.bodyBytes);
    if (res.statusCode != 200) throw _fromResponse(res.statusCode, body);
    return ((jsonDecode(body) as Map)['text'] as String? ?? '').trim();
  });

  Future<CleanupResult> cleanup({
    required String text,
    required String systemPrompt,
    required String model,
  }) => _guard(() async {
    final payload = <String, Object?>{
      'model': model,
      'stream': false,
      'temperature': 0.1,
      'max_completion_tokens': 8192,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': text},
      ],
      // The stage only punctuates. More reasoning made gpt-oss rewrite
      // the speaker's sentences.
      if (model.startsWith('openai/gpt-oss')) 'reasoning_effort': 'low',
      // Groq: lowest latency for this model (api_server docs/plauder.md).
      // Without it the server picks the cheapest provider.
      'provider': ?_provider(model),
    };
    final res = await _http.post(
      Uri.parse('$apiBase/v1/chat/completions'),
      headers: {
        'Authorization': 'Bearer ${await _token()}',
        'Content-Type': 'application/json',
      },
      body: jsonEncode(payload),
    );
    final body = utf8.decode(res.bodyBytes);
    if (res.statusCode != 200) throw _fromResponse(res.statusCode, body);
    final choice =
        ((jsonDecode(body) as Map)['choices'] as List).first
            as Map<String, dynamic>;
    final content = ((choice['message'] as Map?)?['content'] as String?) ?? '';
    return CleanupResult(content, choice['finish_reason'] as String?);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class AccountApiResponse {
  const AccountApiResponse(this.statusCode, this.body);

  final int statusCode;
  final Map<String, dynamic> body;

  bool get isSuccessful => statusCode >= 200 && statusCode < 300;
}

class AccountApi {
  AccountApi._();

  static const _cookieName = 'naive_rt';
  static const _cookieStorageKey = 'naive.account.refresh_cookie';
  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static Uri? parseBaseUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri;
  }

  static Future<AccountApiResponse> getMe(String baseUrl) =>
      _request(baseUrl, '/api/auth/me');

  static Future<AccountApiResponse> post(
    String baseUrl,
    String path,
    Map<String, Object?> body,
  ) => _request(baseUrl, '/api/auth$path', body: body);

  static Future<void> clearCookie() => _storage.delete(key: _cookieStorageKey);

  static Future<AccountApiResponse> _request(
    String baseUrl,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final base = parseBaseUrl(baseUrl);
    if (base == null) {
      throw const HttpException(
        'No valid HTTPS server address is configured. Set NAIVE_API_URL to your server URL.',
      );
    }

    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = body == null
          ? await client.getUrl(base.resolve(path))
          : await client.postUrl(base.resolve(path));
      final cookie = await _storage.read(key: _cookieStorageKey);
      if (cookie != null && cookie.isNotEmpty) {
        request.headers.set(HttpHeaders.cookieHeader, cookie);
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }

      final response = await request.close().timeout(
        const Duration(seconds: 20),
      );
      await _saveRefreshCookie(response);
      final text = await utf8.decoder
          .bind(response)
          .join()
          .timeout(const Duration(seconds: 10));
      final decoded = text.isEmpty
          ? const <String, dynamic>{}
          : jsonDecode(text);
      if (decoded is! Map) {
        throw const FormatException(
          'The account server returned invalid data.',
        );
      }
      return AccountApiResponse(
        response.statusCode,
        Map<String, dynamic>.from(decoded),
      );
    } finally {
      client.close(force: true);
    }
  }

  static Future<void> _saveRefreshCookie(HttpClientResponse response) async {
    for (final header in response.headers[HttpHeaders.setCookieHeader] ?? []) {
      final pair = header.split(';').first.trim();
      if (!pair.startsWith('$_cookieName=')) continue;
      final expired =
          pair == '$_cookieName=' ||
          RegExp(
            r'(?:^|;)\s*Max-Age=0(?:;|$)',
            caseSensitive: false,
          ).hasMatch(header);
      if (expired) {
        await clearCookie();
      } else {
        await _storage.write(key: _cookieStorageKey, value: pair);
      }
      return;
    }
  }
}

import 'dart:convert';
import 'dart:io';

enum Assay {
  pt('PT'),
  aptt('APTT');

  const Assay(this.label);
  final String label;
}

/// Thin HTTP client for the SF8X recharge server.
///
/// Uses `dart:io` directly so the app needs no pub.dev HTTP package (important
/// for the offline build environment). All crypto stays on the server; this
/// client only shuttles UID + block hex in and keys/plan out.
class ApiClient {
  ApiClient(this.baseUrl, {this.authToken});

  /// e.g. "https://api.example.com"
  final String baseUrl;

  /// Phase 3: bearer token so only the authorized app can mint recharges.
  final String? authToken;

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body,
  ) async {
    final req = await _http.postUrl(Uri.parse('$baseUrl$path'));
    req.headers.contentType = ContentType.json;
    if (authToken != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $authToken');
    }
    req.add(utf8.encode(jsonEncode(body)));
    final resp = await req.close();
    final text = await resp.transform(utf8.decoder).join();
    final decoded = text.isEmpty ? <String, dynamic>{} : jsonDecode(text);
    if (resp.statusCode >= 400) {
      throw ApiException(resp.statusCode, decoded);
    }
    return decoded as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> resetPlan(
    String uidHex, {
    required Assay assay,
  }) => _post('/reset/plan', {'uid_hex': uidHex, 'assay': assay.label});

  /// Report the write outcome so the server starts the UID cooldown (on success)
  /// and closes the audit record.
  Future<Map<String, dynamic>> rechargeConfirm(
    String planId,
    String uidHex,
    bool ok, {
    String? detail,
  }) {
    final body = <String, dynamic>{
      'plan_id': planId,
      'uid_hex': uidHex,
      'ok': ok,
    };
    if (detail != null) body['detail'] = detail;
    return _post('/recharge/confirm', body);
  }

  void close() => _http.close(force: true);
}

class ApiException implements Exception {
  ApiException(this.status, this.body);
  final int status;
  final dynamic body;

  /// Server error code (e.g. "EMPTY_TAG") when the detail carries one.
  String? get errorCode {
    final detail = (body is Map) ? body['detail'] : null;
    if (detail is Map && detail['error'] is String) {
      return detail['error'] as String;
    }
    return null;
  }

  @override
  String toString() => 'ApiException($status, $body)';
}

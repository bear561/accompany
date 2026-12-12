import 'dart:convert';

import 'package:http/http.dart' as http;

class ApiException implements Exception {
  ApiException(this.statusCode, this.code);

  final int statusCode;
  final String code;

  @override
  String toString() => 'ApiException($statusCode, $code)';
}

class ApiClient {
  ApiClient({required String baseUrl, this.token})
      : baseUrl = baseUrl.replaceAll(RegExp(r'/+$'), '');

  final String baseUrl;
  final String? token;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token != null && token!.isNotEmpty) 'Authorization': 'Bearer $token',
      };

  Uri _uri(String path, [Map<String, String>? query]) {
    final uri = Uri.parse('$baseUrl$path');
    return query == null ? uri : uri.replace(queryParameters: query);
  }

  Future<Map<String, dynamic>> _decode(http.Response response) async {
    Map<String, dynamic> json;
    try {
      json = jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      json = {'raw': response.body};
    }
    if (response.statusCode >= 200 && response.statusCode < 300) return json;
    throw ApiException(
      response.statusCode,
      (json['error'] ?? 'request_failed').toString(),
    );
  }

  Future<Map<String, dynamic>> _get(String path, [Map<String, String>? query]) async {
    final response = await http
        .get(_uri(path, query), headers: _headers)
        .timeout(const Duration(seconds: 10));
    return _decode(response);
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final response = await http
        .post(_uri(path), headers: _headers, body: jsonEncode(body))
        .timeout(const Duration(seconds: 10));
    return _decode(response);
  }

  Future<Map<String, dynamic>> createPair(String deviceName) =>
      _post('/v1/pair/create', {'device_name': deviceName});

  Future<Map<String, dynamic>> joinPair(String code, String deviceName) =>
      _post('/v1/pair/join', {'code': code, 'device_name': deviceName});

  Future<Map<String, dynamic>> me() => _get('/v1/me');

  Future<Map<String, dynamic>> partnerToday({String? day}) =>
      _get('/v1/partner/today', day == null ? null : {'day': day});

  Future<Map<String, dynamic>> partnerSessions({int limit = 30}) =>
      _get('/v1/partner/sessions', {'limit': '$limit'});

  Future<void> setSharing(bool enabled) =>
      _post('/v1/sharing', {'enabled': enabled});

  Future<Map<String, dynamic>> sendMessage(String text) =>
      _post('/v1/messages', {'text': text});

  Future<Map<String, dynamic>> messages({int limit = 100}) =>
      _get('/v1/messages', {'limit': '$limit'});

  Future<void> setFocusAllowed(bool allowed) =>
      _post('/v1/focus-settings', {'allowed': allowed});

  Future<Map<String, dynamic>> startFocus(int minutes, {bool strict = false}) =>
      _post('/v1/focus', {'minutes': minutes, 'strict': strict});

  Future<void> endFocus() => _post('/v1/focus/end', {});

  Future<Map<String, dynamic>> focus() => _get('/v1/focus');

  /// 服务器没有发布过版本时返回 null。
  Future<Map<String, dynamic>?> latestVersion(String abi) async {
    final response = await http
        .get(_uri('/v1/version', {'abi': abi}))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode == 404) return null;
    return _decode(response);
  }

  Future<void> unpair() async {
    // DELETE 没有请求体，不能带 Content-Type: application/json，
    // 否则 Fastify 会以"空 JSON body"拒绝。
    final response = await http.delete(
      _uri('/v1/pair'),
      headers: {
        if (token != null && token!.isNotEmpty) 'Authorization': 'Bearer $token',
      },
    ).timeout(const Duration(seconds: 10));
    await _decode(response);
  }
}
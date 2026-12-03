  import 'dart:async';
import 'dart:convert';
import 'connection_errors_stub.dart'
    if (dart.library.io) 'connection_errors_io.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

bool isConnectionFailure(Object error) =>
    error is TimeoutException ||
    error is http.ClientException ||
    isPlatformConnectionFailure(error);

class ApiException implements Exception {
  ApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;
  @override
  String toString() => message;
}

class ApiService {
  ApiService({String? baseUrl})
      : _baseUrl = _normalizeUrl(baseUrl ?? _defaultBaseUrl);

  static String get _defaultBaseUrl {
    const envUrl = String.fromEnvironment('API_URL',
        defaultValue: String.fromEnvironment('API_BASE_URL'));
    if (envUrl.isNotEmpty) return envUrl;
    return 'http://192.168.3.15:3000/api';
  }

  static String _normalizeUrl(String url) {
    var trimmed = url.trim();
    while (trimmed.endsWith('/')) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    if (!trimmed.endsWith('/api')) {
      trimmed = '$trimmed/api';
    }
    return trimmed;
  }

  final String _baseUrl;
  final http.Client _client = http.Client();
  String get baseUrl => _baseUrl;
  String? authToken;

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (authToken != null) 'Authorization': 'Bearer $authToken',
      };

  Future<dynamic> get(String endpoint) async {
    try {
      debugPrint('🌐 GET $_baseUrl$endpoint');
      final response = await _client
          .get(Uri.parse('$_baseUrl$endpoint'), headers: _headers)
          .timeout(const Duration(seconds: 15));
      return _processResponse(response);
    } catch (e) {
      debugPrint('❌ Erro HTTP GET [$endpoint]: $e');
      rethrow;
    }
  }

  Future<dynamic> post(String endpoint, Map<String, dynamic> body) async {
    try {
      debugPrint('🌐 POST $_baseUrl$endpoint');
      final timeout = endpoint.startsWith('/ai/')
          ? const Duration(seconds: 60)
          : const Duration(seconds: 15);
      final response = await _client
          .post(
            Uri.parse('$_baseUrl$endpoint'),
            headers: _headers,
            body: jsonEncode(body),
          )
          .timeout(timeout);
      return _processResponse(response);
    } catch (e) {
      debugPrint('❌ Erro HTTP POST [$endpoint]: $e');
      rethrow;
    }
  }

  Future<dynamic> put(String endpoint, Map<String, dynamic> body) async {
    try {
      debugPrint('🌐 PUT $_baseUrl$endpoint');
      final response = await _client
          .put(
            Uri.parse('$_baseUrl$endpoint'),
            headers: _headers,
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 15));
      return _processResponse(response);
    } catch (e) {
      debugPrint('❌ Erro HTTP PUT [$endpoint]: $e');
      rethrow;
    }
  }

  Future<dynamic> delete(String endpoint) async {
    try {
      debugPrint('🌐 DELETE $_baseUrl$endpoint');
      final response = await _client
          .delete(Uri.parse('$_baseUrl$endpoint'), headers: _headers)
          .timeout(const Duration(seconds: 15));
      return _processResponse(response);
    } catch (e) {
      debugPrint('❌ Erro HTTP DELETE [$endpoint]: $e');
      rethrow;
    }
  }

  Future<dynamic> sendQueuedMutation(String method, String endpoint,
      Map<String, dynamic> body, String operationId) async {
    final request = http.Request(method, Uri.parse('$_baseUrl$endpoint'))
      ..headers.addAll({..._headers, 'Idempotency-Key': operationId})
      ..body = jsonEncode(body);
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 15));
    return _processResponse(response);
  }

  Future<dynamic> postMultipart(
    String endpoint, {
    Map<String, String> fields = const {},
    List<http.MultipartFile> files = const [],
    Duration timeout = const Duration(seconds: 60),
  }) async {
    try {
      debugPrint(
          '🌐 POST MULTIPART $_baseUrl$endpoint (${files.length} arquivos)');
      final request =
          http.MultipartRequest('POST', Uri.parse('$_baseUrl$endpoint'));
      if (authToken != null) {
        request.headers['Authorization'] = 'Bearer $authToken';
      }
      request.fields.addAll(fields);
      request.files.addAll(files);
      final streamed = await _client.send(request).timeout(timeout);
      final response = await http.Response.fromStream(streamed).timeout(timeout);
      return _processResponse(response);
    } catch (e) {
      debugPrint('❌ Erro HTTP POST MULTIPART [$endpoint]: $e');
      rethrow;
    }
  }

  dynamic _processResponse(http.Response response) {
    debugPrint(
        '📥 Response [${response.statusCode}] for URL ${response.request?.url}');
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.body.isEmpty) return null;
      return jsonDecode(response.body);
    }
    dynamic errorBody;
    try {
      errorBody = jsonDecode(response.body);
    } catch (_) {}
    final message = errorBody is Map
        ? errorBody['error'] ?? 'Erro na requisição'
        : 'Erro ${response.statusCode}';
    throw ApiException(response.statusCode, message.toString());
  }
}

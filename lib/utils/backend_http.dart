/// Shared HTTP helpers for all backend service calls.
library;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../config/api_config.dart';

class BackendHttp {
  static List<String> _bases() => [APIConfig.backendBaseUrl];

  static Future<http.Response?> get(
    String path, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    try {
      return await http
          .get(Uri.parse('${_bases().first}$path'), headers: headers)
          .timeout(timeout);
    } catch (_) {
      return null;
    }
  }

  static Future<http.Response?> post(
    String path, {
    required Map<String, String> headers,
    required String body,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    try {
      return await http
          .post(Uri.parse('${_bases().first}$path'), headers: headers, body: body)
          .timeout(timeout);
    } catch (_) {
      return null;
    }
  }
}

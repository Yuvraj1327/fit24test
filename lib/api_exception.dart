import 'dart:convert';
import 'package:http/http.dart' as http;

class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final String? originalError;

  ApiException(this.message, {this.statusCode, this.originalError});

  @override
  String toString() => message;

  static ApiException fromResponse(http.Response response) {
    String message = 'Something went wrong. Please try again.';
    String? detail;

    try {
      final body = jsonDecode(response.body);
      detail = body['detail']?.toString();
    } catch (_) {}

    final status = response.statusCode;

    if (status == 400) {
      message = detail ?? 'Invalid request. Please check your input.';
      if (message.contains('already claimed')) message = 'You have already claimed this reward!';
    } else if (status == 401) {
      message = 'Your session has expired. Please sign in again.';
    } else if (status == 403) {
      message = 'You do not have permission to perform this action.';
    } else if (status == 404) {
      message = 'The requested resource was not found.';
    } else if (status == 429) {
      message = 'Too many requests. Please slow down and try again later.';
    } else if (status >= 500) {
      message = 'Our servers are having a moment. Please try again in a few minutes.';
    } else {
      message = detail ?? 'An unexpected error occurred ($status).';
    }

    return ApiException(message, statusCode: status, originalError: response.body);
  }
}

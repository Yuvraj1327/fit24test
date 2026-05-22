import 'dart:io';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'auth_state.dart';
import 'api_exception.dart';


String kBaseUrl = 'https://api.fit24.global/api/v1';
const String kFallbackUrl = 'https://fit24bc-production.up.railway.app/api/v1';

class ApiService {
  final String token;
  final Ref ref;
  ApiService(this.token, this.ref);

  Map<String, String> get _headers {
    final t = ref.read(accessTokenProvider);
    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $t',
    };
  }

  // Wrapper to automatically handle network errors and fallback URL
  Future<http.Response> _safeCall(Future<http.Response> Function() call) async {
    try {
      return await call();
    } on SocketException catch (_) {
      throw ApiException('No internet connection. Please check your network.');
    } on http.ClientException catch (_) {
      throw ApiException('Network connection failed. Please check your internet connection.');
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('An unexpected error occurred. Please try again.');
    }

  }

  // Wrapper for all authenticated requests to handle token expiration (401)
  Future<http.Response> _req(Future<http.Response> Function(Map<String, String> headers) call) async {
    var res = await _safeCall(() => call(_headers));
    if (res.statusCode == 401) {
      final auth = ref.read(authProvider).valueOrNull;
      if (auth != null && auth.refreshToken.isNotEmpty) {
        try {
          final refreshRes = await _safeCall(() => http.post(
            Uri.parse('$kBaseUrl/auth/refresh-token?refresh_token=${auth.refreshToken}'),
          ));
          if (refreshRes.statusCode == 200) {
            final data = jsonDecode(refreshRes.body);
            await ref.read(authProvider.notifier).signIn(
              accessToken: data['access_token'],
              refreshToken: data['refresh_token'] ?? auth.refreshToken,
              userId: auth.userId,
              phone: auth.phone,
            );
            // Retry with NEW headers (which will now have the new token)
            return await _safeCall(() => call(_headers));
          }
        } catch (_) {}
      }
      ref.read(authProvider.notifier).signOut();
    }
    return res;
  }

  // ── Auth ───────────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> sendOtp({String? phone, String? email, required String mode}) async {
    final body = <String, dynamic>{'mode': mode};
    if (phone != null) body['phone'] = phone;
    if (email != null) body['email'] = email;

    final res = await _safeCall(() => http.post(
      Uri.parse('$kBaseUrl/auth/send-otp'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> verifyOtp({String? phone, String? email, required String token, required String mode}) async {
    final body = <String, dynamic>{
      'token': token,
      'mode': mode,
    };
    if (phone != null) body['phone'] = phone;
    if (email != null) body['email'] = email;

    final res = await _safeCall(() => http.post(
      Uri.parse('$kBaseUrl/auth/verify-otp'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> signInWithGoogle(String idToken) async {
    final res = await _safeCall(() => http.post(
      Uri.parse('$kBaseUrl/auth/google'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'id_token': idToken}),
    ));
    
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> refreshToken(String refreshToken) async {
    final res = await _safeCall(() => http.post(
      Uri.parse('$kBaseUrl/auth/refresh-token?refresh_token=$refreshToken'),
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  // ── Steps ──────────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> syncSteps(int steps, {DateTime? date}) async {
    final effectiveDate = date ?? DateTime.now();
    final dateStr = effectiveDate.toIso8601String().split('T')[0];
    final body = {
      'steps': steps,
      'log_date': dateStr,
    };
    final res = await _req((h) => http.post(
      Uri.parse('$kBaseUrl/steps/sync'),
      headers: h,
      body: jsonEncode(body),
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> getTodaySteps({DateTime? date}) async {
    final effectiveDate = date ?? DateTime.now();
    final dateStr = effectiveDate.toIso8601String().split('T')[0];
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/steps/today?log_date=$dateStr'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> getStepHistory({int days = 7}) async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/steps/history?days=$days'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> getStats() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/steps/stats'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> getLeaderboard({String period = 'weekly', int offset = 0}) async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/steps/leaderboard?period=$period&offset=$offset'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<List<dynamic>> getSessions() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/steps/sessions'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<void> saveSession(Map<String, dynamic> session) async {
    final res = await _req((h) => http.post(
      Uri.parse('$kBaseUrl/steps/sessions'),
      headers: h,
      body: jsonEncode(session),
    ));
    if (res.statusCode != 201 && res.statusCode != 200) {
      throw ApiException.fromResponse(res);
    }

  }

  // ── Profile ────────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> getProfile() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/profile/me'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> setupProfile(Map<String, dynamic> data) async {
    final res = await _req((h) => http.post(
      Uri.parse('$kBaseUrl/profile/setup'),
      headers: h,
      body: jsonEncode(data),
    ));
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw ApiException.fromResponse(res);
    }

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> updateProfile(Map<String, dynamic> data) async {
    final res = await _req((h) => http.patch(
      Uri.parse('$kBaseUrl/profile/me'),
      headers: h,
      body: jsonEncode(data),
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> uploadAvatar(String filePath) async {
    try {
      final request = http.MultipartRequest('POST', Uri.parse('$kBaseUrl/profile/me/avatar'));
      request.headers.addAll({'Authorization': 'Bearer $token'});
      request.files.add(await http.MultipartFile.fromPath('file', filePath));
      
      final streamedRes = await request.send();
      final res = await http.Response.fromStream(streamedRes);
      
      if (res.statusCode != 200) throw ApiException.fromResponse(res);

      return jsonDecode(res.body);
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException('An unexpected error occurred. Please try again.');
    }

  }

  Future<void> deleteAccount() async {
    final res = await _req((h) => http.delete(
      Uri.parse('$kBaseUrl/profile/me'),
      headers: h,
    ));
    if (res.statusCode != 204 && res.statusCode != 200) {
      throw ApiException.fromResponse(res);
    }

  }

  Future<List<dynamic>> getNotifications() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/profile/me/notifications'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> getNetwork() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/profile/me/network'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> recordSpinWin(int points) async {
    final res = await _req((h) => http.post(
      Uri.parse('$kBaseUrl/profile/spin-win'),
      headers: h,
      body: jsonEncode({'points': points}),
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<void> markNotificationRead(String id) async {
    final res = await _req((h) => http.post(
      Uri.parse('$kBaseUrl/profile/notifications/$id/read'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

  }

  // ── Content ────────────────────────────────────────────────────────────────

  Future<List<dynamic>> getCategories() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/admin/categories'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  Future<List<dynamic>> getTutorials() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/admin/tutorials'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  // ── Config ─────────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>> getKeys() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/config/keys'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  // ── Challenges ─────────────────────────────────────────────────────────────
  
  Future<List<dynamic>> getChallenges() async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/challenges/'),
      headers: h,
    ));
    if (res.statusCode != 200) return [];
    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> claimChallenge(String id) async {
    final res = await _req((h) => http.post(
      Uri.parse('$kBaseUrl/challenges/claim/$id'),
      headers: h,
    ));
    return jsonDecode(res.body);
  }

  Future<Map<String, dynamic>> claimDailyCheckIn() async {
    final res = await _req((h) => http.post(
      Uri.parse('$kBaseUrl/challenges/claim-daily-checkin'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }

  // ── Social ─────────────────────────────────────────────────────────────────
  
  Future<void> followUser(String id) async {
    final res = await _req((h) => http.post(
      Uri.parse('$kBaseUrl/profile/follow/$id'),
      headers: h,
    ));
    if (res.statusCode != 200 && res.statusCode != 201) {
      throw ApiException.fromResponse(res);
    }

  }

  Future<void> unfollowUser(String id) async {
    final res = await _req((h) => http.delete(
      Uri.parse('$kBaseUrl/profile/follow/$id'),
      headers: h,
    ));
    if (res.statusCode != 200 && res.statusCode != 204) {
      throw ApiException.fromResponse(res);
    }

  }

  Future<Map<String, dynamic>> getPublicProfile(String id) async {
    final res = await _req((h) => http.get(
      Uri.parse('$kBaseUrl/profile/public/$id'),
      headers: h,
    ));
    if (res.statusCode != 200) throw ApiException.fromResponse(res);

    return jsonDecode(res.body);
  }
}

final apiServiceProvider = Provider<ApiService>((ref) {
  final token = ref.watch(accessTokenProvider);
  return ApiService(token, ref);
});


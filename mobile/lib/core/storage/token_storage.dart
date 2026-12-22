import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../constants/app_constants.dart';

class TokenStorage {
  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(resetOnError: true),
  );

  static Future<void> saveTokens({
    required String accessToken,
    required String refreshToken,
  }) async {
    await _storage.write(key: AppConstants.keyAccessToken, value: accessToken);
    await _storage.write(
      key: AppConstants.keyRefreshToken,
      value: refreshToken,
    );
  }

  static Future<String?> getAccessToken() async {
    return await _storage.read(key: AppConstants.keyAccessToken);
  }

  static Future<String?> getRefreshToken() async {
    return await _storage.read(key: AppConstants.keyRefreshToken);
  }

  static Future<void> clearTokens() async {
    await _storage.delete(key: AppConstants.keyAccessToken);
    await _storage.delete(key: AppConstants.keyRefreshToken);
  }

  static Future<bool> hasAccessToken() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }

  static String _cloudAiConsentKey(String userId) =>
      'cloud_ai_consent_${userId.trim()}';

  /// Persists serialized per-user Cloud AI consent in FlutterSecureStorage.
  /// Survives logout (clearTokens only removes access/refresh tokens) and app restarts.
  static Future<void> saveCloudAiConsent(String userId, String encodedJson) async {
    if (userId.trim().isEmpty) return;
    await _storage.write(key: _cloudAiConsentKey(userId), value: encodedJson);
  }

  /// Reads serialized per-user Cloud AI consent from FlutterSecureStorage.
  static Future<String?> getCloudAiConsent(String userId) async {
    if (userId.trim().isEmpty) return null;
    return await _storage.read(key: _cloudAiConsentKey(userId));
  }
}

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api_config.dart';
import '../constants/api_endpoints.dart';
import '../constants/app_constants.dart';
import '../network/dio_client.dart';
import 'token_storage.dart';

class PreferenceStorage {
  static SharedPreferences? _prefs;

  static Future<SharedPreferences> get _instance async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  @visibleForTesting
  static void resetForTesting() {
    _prefs = null;
  }

  // Base URL & Connection Configuration
  static Future<String> getBaseUrl() async {
    final prefs = await _instance;
    final saved = prefs.getString(AppConstants.keyCustomBaseUrl);
    final savedMode = prefs.getString(AppConstants.keyConnectionMode);

    // In release mode, strictly enforce HTTPS URL (respecting saved non-local URL or compile-time API_BASE_URL)
    if (kReleaseMode) {
      if (saved != null && saved.trim().isNotEmpty) {
        final normalized = ApiConfig.normalizeUrl(saved);
        if (_isLocalUrl(normalized) || normalized.contains('api.vertexdocs.com')) {
          return ApiConfig.baseUrl;
        }
        return normalized;
      }
      return ApiConfig.baseUrl;
    }

    // In debug mode, honor explicit user-saved configuration first so Test & Apply works even with API_BASE_URL set
    if (saved != null && saved.trim().isNotEmpty) {
      final normalized = ApiConfig.normalizeUrl(saved);

      // If savedMode is explicitly 'custom', respect the user's custom URL
      if (savedMode == ConnectionMode.custom.name) {
        return normalized;
      }

      // If savedMode is explicitly 'wifi', respect Wi-Fi URL
      if (savedMode == ConnectionMode.wifi.name) {
        return normalized.contains('192.168.') ||
                normalized.contains('10.') ||
                normalized.contains('172.')
            ? normalized
            : ApiConfig.wifiDefaultUrl;
      }

      // If savedMode is explicitly 'emulator', respect emulator gateway
      if (savedMode == ConnectionMode.emulator.name) {
        return ApiConfig.emulatorDefaultUrl;
      }

      // If savedMode is explicitly 'production', respect the saved Render URL or default
      if (savedMode == ConnectionMode.production.name) {
        if (normalized.contains('onrender.com') || normalized.contains('vertexdocs.com')) {
          return normalized;
        }
        return ApiConfig.defaultCloudUrl;
      }

      // If saved URL is a local loopback (127.0.0.1 or localhost), keep it as USB port forwarding URL
      if (_isLocalUrl(normalized)) {
        return ApiConfig.usbDefaultUrl;
      }

      // Respect saved Render URLs in debug mode when explicitly configured
      if (normalized.contains('onrender.com')) {
        return normalized;
      }

      // If saved URL is an older LAN IP without explicit non-USB mode, default to USB port forwarding
      if (normalized.contains('192.168.1.5') ||
          normalized.contains('192.168.1.6')) {
        return ApiConfig.usbDefaultUrl;
      }

      return normalized;
    }

    // If no saved preference exists and a compile-time API_BASE_URL was provided, use it
    if (ApiConfig.hasEnvOverride) {
      return ApiConfig.baseUrl;
    }

    // Default for debug builds: Render staging URL (https://vertex-docs-mobile-app-development-51b6.onrender.com/api)
    return ApiConfig.defaultDevelopmentUrl;
  }

  static bool _isLocalUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains('127.0.0.1') ||
        lower.contains('localhost') ||
        lower.contains('10.0.2.2');
  }

  static Future<ConnectionMode> getConnectionMode() async {
    final prefs = await _instance;
    final modeStr = prefs.getString(AppConstants.keyConnectionMode);
    if (modeStr != null) {
      for (final m in ConnectionMode.values) {
        if (m.name == modeStr) return m;
      }
    }
    final currentUrl = await getBaseUrl();
    return ApiConfig.detectMode(currentUrl);
  }

  static Future<String> getHostWifiIp() async {
    final prefs = await _instance;
    return prefs.getString(AppConstants.keyHostWifiIp) ?? ApiConfig.wifiDefaultHostIp;
  }

  static Future<void> setHostWifiIp(String ip) async {
    final prefs = await _instance;
    await prefs.setString(AppConstants.keyHostWifiIp, ip.trim());
  }

  static Future<void> setBaseUrl(String url) async {
    final prefs = await _instance;
    final normalized = ApiConfig.normalizeUrl(url);
    await prefs.setString(AppConstants.keyCustomBaseUrl, normalized);
    final mode = ApiConfig.detectMode(normalized);
    await prefs.setString(AppConstants.keyConnectionMode, mode.name);
    if (mode == ConnectionMode.wifi) {
      final ip = ApiConfig.extractHostIp(normalized);
      await prefs.setString(AppConstants.keyHostWifiIp, ip);
    }
    await DioClient.updateBaseUrl(normalized);
  }

  static Future<void> setConnectionConfig({
    required String url,
    ConnectionMode? mode,
  }) async {
    final prefs = await _instance;
    final normalized = ApiConfig.normalizeUrl(url);
    await prefs.setString(AppConstants.keyCustomBaseUrl, normalized);
    final detectedMode = mode ?? ApiConfig.detectMode(normalized);
    await prefs.setString(AppConstants.keyConnectionMode, detectedMode.name);
    if (detectedMode == ConnectionMode.wifi) {
      final ip = ApiConfig.extractHostIp(normalized);
      await prefs.setString(AppConstants.keyHostWifiIp, ip);
    }
    await DioClient.updateBaseUrl(normalized);
  }

  static Future<void> resetBaseUrl() async {
    final prefs = await _instance;
    await prefs.remove(AppConstants.keyCustomBaseUrl);
    await prefs.remove(AppConstants.keyConnectionMode);
    await DioClient.updateBaseUrl(ApiEndpoints.getDefaultBaseUrl());
  }

  // User Profile Cache
  static Future<void> saveUserCache(Map<String, dynamic> userJson) async {
    final prefs = await _instance;
    await prefs.setString(AppConstants.keyUserCache, jsonEncode(userJson));
  }

  static Future<Map<String, dynamic>?> getUserCache() async {
    final prefs = await _instance;
    final raw = prefs.getString(AppConstants.keyUserCache);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  static Future<String?> getCachedUserId() async {
    final user = await getUserCache();
    return user?['id']?.toString();
  }

  static Future<void> clearUserCache() async {
    final prefs = await _instance;
    await prefs.remove(AppConstants.keyUserCache);
  }

  static const String currentCloudAiPolicyVersion = '1.0.0';

  static String _cloudAiConsentKey(String userId) =>
      'cloud_ai_consent_${userId.trim()}';

  /// Persists Cloud AI consent per authenticated user ID securely (FlutterSecureStorage)
  /// with SharedPreferences mirror so it survives app restarts, token refreshes,
  /// logout, and subsequent re-logins.
  static Future<void> saveCloudAiConsentForUser(
    String userId, {
    required bool consented,
    DateTime? consentedAt,
    String policyVersion = currentCloudAiPolicyVersion,
    bool pendingSync = false,
  }) async {
    if (userId.trim().isEmpty) return;
    final encoded = jsonEncode({
      'consented': consented,
      'consentedAt': consentedAt?.toIso8601String(),
      'policyVersion': policyVersion,
      'pendingSync': pendingSync,
    });
    try {
      await TokenStorage.saveCloudAiConsent(userId, encoded);
    } catch (_) {
      // Secure storage channel may be unavailable in widget/unit tests; SharedPreferences mirror handles fallback.
    }
    final prefs = await _instance;
    await prefs.setString(_cloudAiConsentKey(userId), encoded);
  }

  /// Reads persisted per-user Cloud AI consent state from secure storage first,
  /// falling back to SharedPreferences if needed.
  static Future<({
    bool consented,
    DateTime? consentedAt,
    String policyVersion,
    bool pendingSync,
  })?> getCloudAiConsentForUser(String userId) async {
    if (userId.trim().isEmpty) return null;
    String? raw;
    try {
      raw = await TokenStorage.getCloudAiConsent(userId);
    } catch (_) {
      raw = null;
    }
    if (raw == null || raw.isEmpty) {
      final prefs = await _instance;
      raw = prefs.getString(_cloudAiConsentKey(userId));
    }
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return (
        consented: map['consented'] == true,
        consentedAt: map['consentedAt'] != null
            ? DateTime.tryParse(map['consentedAt'].toString())
            : null,
        policyVersion:
            map['policyVersion']?.toString() ?? currentCloudAiPolicyVersion,
        pendingSync: map['pendingSync'] == true,
      );
    } catch (_) {
      return null;
    }
  }

  // User ID scoped storage keys for strict multi-tenant isolation
  static String _draftsKey(String? userId) =>
      userId != null && userId.isNotEmpty
          ? '${AppConstants.keyLocalDrafts}_$userId'
          : AppConstants.keyLocalDrafts;

  static String _uploadsKey(String? userId) =>
      userId != null && userId.isNotEmpty
          ? '${AppConstants.keyLocalUploadedDocs}_$userId'
          : AppConstants.keyLocalUploadedDocs;

  // Local Drafts (Scoped per user to guarantee tenant isolation)
  static Future<List<Map<String, dynamic>>> getLocalDrafts([String? userId]) async {
    final prefs = await _instance;
    final key = _draftsKey(userId);
    final rawList = prefs.getStringList(key) ?? [];
    return rawList
        .map((item) {
          try {
            return jsonDecode(item) as Map<String, dynamic>;
          } catch (_) {
            return <String, dynamic>{};
          }
        })
        .where((m) => m.isNotEmpty)
        .toList();
  }

  static Future<void> saveLocalDrafts(
    List<Map<String, dynamic>> drafts, [
    String? userId,
  ]) async {
    final prefs = await _instance;
    final key = _draftsKey(userId);
    final list = drafts.map((d) => jsonEncode(d)).toList();
    await prefs.setStringList(key, list);
  }

  // Local Uploaded Docs (Scoped per user to guarantee tenant isolation)
  static Future<List<Map<String, dynamic>>> getLocalUploadedDocs([String? userId]) async {
    final prefs = await _instance;
    final key = _uploadsKey(userId);
    final rawList = prefs.getStringList(key) ?? [];
    return rawList
        .map((item) {
          try {
            return jsonDecode(item) as Map<String, dynamic>;
          } catch (_) {
            return <String, dynamic>{};
          }
        })
        .where((m) => m.isNotEmpty)
        .toList();
  }

  static Future<void> saveLocalUploadedDocs(
    List<Map<String, dynamic>> docs, [
    String? userId,
  ]) async {
    final prefs = await _instance;
    final key = _uploadsKey(userId);
    final list = docs.map((d) => jsonEncode(d)).toList();
    await prefs.setStringList(key, list);
  }

  /// Clears all local document references and drafts for a specific user ID
  static Future<void> clearUserData(String userId) async {
    final prefs = await _instance;
    await prefs.remove('${AppConstants.keyLocalDrafts}_$userId');
    await prefs.remove('${AppConstants.keyLocalUploadedDocs}_$userId');
  }

  // Permanent Light Mode (legacy theme preference cleared if present)
  static Future<ThemeMode> getThemeMode() async {
    final prefs = await _instance;
    if (prefs.containsKey(AppConstants.keyThemeMode)) {
      await prefs.remove(AppConstants.keyThemeMode);
    }
    return ThemeMode.light;
  }

  static Future<void> setThemeMode(ThemeMode mode) async {
    final prefs = await _instance;
    await prefs.setString(AppConstants.keyThemeMode, 'light');
  }

  // Language Code Persistence ('en', 'ta', 'hi')
  static Future<String> getLanguageCode() async {
    final prefs = await _instance;
    return prefs.getString(AppConstants.keyLanguageCode) ?? 'en';
  }

  static Future<void> setLanguageCode(String code) async {
    final prefs = await _instance;
    await prefs.setString(AppConstants.keyLanguageCode, code.trim().toLowerCase());
  }
}

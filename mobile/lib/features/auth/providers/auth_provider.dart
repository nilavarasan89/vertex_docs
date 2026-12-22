import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../../../core/config/api_config.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/storage/preference_storage.dart';
import '../../../core/storage/token_storage.dart';
import '../models/user_model.dart';
import '../services/auth_api_service.dart';

class AuthProvider extends ChangeNotifier {
  UserModel? _currentUser;
  bool _isLoading = false;
  String? _errorMessage;
  bool _isInitialized = false;
  Future<bool>? _initFuture;
  int _consentMutationVersion = 0;
  Timer? _heartbeatTimer;

  UserModel? get currentUser => _currentUser;
  UserModel? get user => _currentUser;
  bool get isAuthenticated => _currentUser != null;
  bool get hasValidCloudAiConsent => _currentUser?.cloudAiConsent == true;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;
  bool get isInitialized => _isInitialized;

  /// Global callback invoked whenever the user session ends (manual logout or auth expiration)
  static VoidCallback? onUserLoggedOut;

  AuthProvider() {
    ApiClient.onAuthenticationLost = _handleAuthLost;
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    if (_currentUser == null) return;
    unawaited(AuthApiService.sendHeartbeat());
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_currentUser != null) {
        unawaited(AuthApiService.sendHeartbeat());
      } else {
        _stopHeartbeat();
      }
    });
  }

  void _stopHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
  }

  /// Pause presence heartbeats when the app moves to the background and
  /// immediately resume + ping when returning to the foreground.
  void handleAppLifecycleState(AppLifecycleState state) {
    if (_currentUser == null) {
      _stopHeartbeat();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      _startHeartbeat();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _stopHeartbeat();
    }
  }

  @override
  void dispose() {
    _stopHeartbeat();
    super.dispose();
  }

  void _handleAuthLost() {
    _consentMutationVersion++;
    _stopHeartbeat();
    final hadUser = _currentUser != null;
    _currentUser = null;
    TokenStorage.clearTokens();
    PreferenceStorage.clearUserCache();
    if (hadUser) {
      onUserLoggedOut?.call();
    }
    notifyListeners();
  }

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void setCurrentUserForTesting(UserModel user) {
    _currentUser = user;
    notifyListeners();
  }

  Future<bool> initializeAuth() async {
    if (_initFuture != null) {
      return _initFuture!;
    }
    _initFuture = _runInitializeAuth();
    try {
      return await _initFuture!;
    } finally {
      _initFuture = null;
    }
  }

  /// Ensures auth and persisted Cloud AI consent state have been loaded before checking consent.
  Future<bool> ensureConsentStateLoaded() async {
    if (_currentUser == null && !_isInitialized) {
      await initializeAuth();
    } else if (_initFuture != null) {
      await _initFuture!;
    }
    if (_currentUser != null) {
      _currentUser = await _applyPersistedCloudAiConsent(_currentUser!);
    }
    return hasValidCloudAiConsent;
  }

  Future<bool> _runInitializeAuth() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final hasToken = await TokenStorage.hasAccessToken();
      if (!hasToken) {
        _currentUser = null;
        _isInitialized = true;
        _isLoading = false;
        notifyListeners();
        return false;
      }

      // Fast local session restoration from cache
      final cached = await PreferenceStorage.getUserCache();
      if (cached != null) {
        _currentUser = await _applyPersistedCloudAiConsent(UserModel.fromJson(cached));
        _isInitialized = true;
        _isLoading = false;
        _startHeartbeat();
        notifyListeners();

        // Background session verification & profile refresh
        unawaited(_verifyProfileInBackground());
        return true;
      }

      // If no cached user exists, verify synchronously with backend (with cold-start friendly timeout)
      try {
        final freshUser = await AuthApiService.getMe().timeout(
          const Duration(seconds: 30),
        );
        _currentUser = await _applyPersistedCloudAiConsent(freshUser);
        await PreferenceStorage.saveUserCache(_currentUser!.toJson());
      } on UnauthorizedException {
        await logout();
        return false;
      } catch (_) {
        // Network timeout / offline fallback
      }

      _isInitialized = true;
      _isLoading = false;
      if (_currentUser != null) {
        _startHeartbeat();
      }
      notifyListeners();
      return _currentUser != null;
    } catch (_) {
      _currentUser = null;
      _isInitialized = true;
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> _verifyProfileInBackground() async {
    final mutationBefore = _consentMutationVersion;
    try {
      final freshUser = await AuthApiService.getMe();
      if (!isAuthenticated) return;
      if (_consentMutationVersion != mutationBefore && _currentUser != null) {
        // Preserve newer local consent mutation made while getMe() was in flight
        _currentUser = freshUser.copyWith(
          cloudAiConsent: _currentUser!.cloudAiConsent,
          cloudAiConsentAt: _currentUser!.cloudAiConsentAt,
        );
      } else {
        _currentUser = await _applyPersistedCloudAiConsent(freshUser);
      }
      await PreferenceStorage.saveUserCache(_currentUser!.toJson());
      notifyListeners();
    } on UnauthorizedException {
      await logout();
    } catch (_) {
      // Offline or network error - keep cached session active
    }
  }

  Future<bool> login({required String email, required String password}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      if (kDebugMode) {
        debugPrint(
          '[AuthProvider] Attempting login for: ${email.trim().toLowerCase()}',
        );
      }

      final res = await AuthApiService.login(email: email, password: password);

      final userJson = res['user'] as Map<String, dynamic>;
      _currentUser = await _applyPersistedCloudAiConsent(UserModel.fromJson(userJson));
      await PreferenceStorage.saveUserCache(_currentUser!.toJson());

      if (kDebugMode) {
        debugPrint('[AuthProvider] Login successful for user: ${_currentUser?.id}');
      }

      _isLoading = false;
      _startHeartbeat();
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      if (kDebugMode) {
        debugPrint(
          '[AuthProvider] Login API Exception [${e.statusCode}] (${e.errorType}): ${e.message}',
        );
      }
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } on NetworkException catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] Login Network Exception: ${e.message}');
      }
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e, stack) {
      if (kDebugMode) {
        debugPrint(
          '[AuthProvider] Login Unexpected Exception [${e.runtimeType}]: $e',
        );
        debugPrint('[AuthProvider] Stack trace: $stack');
      }
      _errorMessage = 'Login failed: ${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> signInWithGoogle() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      if (!ApiConfig.isGoogleSignInConfigured) {
        if (kDebugMode) {
          debugPrint(
            '[AuthProvider] Google Sign-In not configured: GOOGLE_WEB_CLIENT_ID is empty.',
          );
        }
        _errorMessage =
            'Google Sign-In is not configured. Please build the app with --dart-define=GOOGLE_WEB_CLIENT_ID="your_client_id.apps.googleusercontent.com"';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final googleSignIn = GoogleSignIn(
        serverClientId: ApiConfig.googleWebClientId,
        scopes: const ['email', 'profile'],
      );

      final GoogleSignInAccount? account = await googleSignIn.signIn();
      if (account == null) {
        // User cancelled account selection
        if (kDebugMode) {
          debugPrint('[AuthProvider] Google Sign-In cancelled by user.');
        }
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final GoogleSignInAuthentication auth = await account.authentication;
      final String? idToken = auth.idToken;

      if (idToken == null || idToken.isEmpty) {
        _errorMessage =
            'Google authentication failed: No ID token returned. Ensure serverClientId matches your Web Application Client ID.';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final res = await AuthApiService.googleAuth(idToken: idToken);

      final userJson = res['user'] as Map<String, dynamic>;
      _currentUser = await _applyPersistedCloudAiConsent(UserModel.fromJson(userJson));
      await PreferenceStorage.saveUserCache(_currentUser!.toJson());

      _isLoading = false;
      _startHeartbeat();
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      if (kDebugMode) {
        debugPrint(
          '[AuthProvider] Google Sign-In API Exception [${e.statusCode}]: ${e.message}',
        );
      }
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } on NetworkException catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] Google Sign-In Network Exception: ${e.message}');
      }
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e, stack) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] Google Sign-In Unexpected Exception: $e');
        debugPrint('[AuthProvider] Stack trace: $stack');
      }
      _errorMessage = 'Google Sign-In failed: ${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<bool> register({
    required String email,
    required String password,
    String? fullName,
    required bool termsAccepted,
    required bool privacyNoticeAcknowledged,
    String? termsVersion,
    String? privacyPolicyVersion,
    bool cloudAiConsent = false,
    bool marketingOptIn = false,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      if (kDebugMode) {
        debugPrint(
          '[AuthProvider] Attempting registration for: ${email.trim().toLowerCase()}',
        );
      }

      final res = await AuthApiService.register(
        email: email,
        password: password,
        fullName: fullName,
        termsAccepted: termsAccepted,
        privacyNoticeAcknowledged: privacyNoticeAcknowledged,
        termsVersion: termsVersion,
        privacyPolicyVersion: privacyPolicyVersion,
        cloudAiConsent: cloudAiConsent,
        marketingOptIn: marketingOptIn,
      );

      final accessToken = res['accessToken']?.toString() ?? '';
      final refreshToken = res['refreshToken']?.toString() ?? '';

      if (accessToken.isNotEmpty && refreshToken.isNotEmpty && res['user'] is Map) {
        await TokenStorage.saveTokens(
          accessToken: accessToken,
          refreshToken: refreshToken,
        );
        final userJson = res['user'] as Map<String, dynamic>;
        _currentUser = await _applyPersistedCloudAiConsent(UserModel.fromJson(userJson));
        await PreferenceStorage.saveUserCache(_currentUser!.toJson());
        _isLoading = false;
        _startHeartbeat();
        notifyListeners();
        return true;
      }

      if (kDebugMode) {
        debugPrint(
          '[AuthProvider] Registration succeeded. Auto-logging in...',
        );
      }

      // Auto login after registration
      return await login(email: email, password: password);
    } on ApiException catch (e) {
      if (kDebugMode) {
        debugPrint(
          '[AuthProvider] Registration API Exception [${e.statusCode}] (${e.errorType}): ${e.message}',
        );
      }
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } on NetworkException catch (e) {
      if (kDebugMode) {
        debugPrint('[AuthProvider] Registration Network Exception: ${e.message}');
      }
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e, stack) {
      if (kDebugMode) {
        debugPrint(
          '[AuthProvider] Registration Unexpected Exception [${e.runtimeType}]: $e',
        );
        debugPrint('[AuthProvider] Stack trace: $stack');
      }
      _errorMessage = 'Registration could not be completed: ${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> logout() async {
    _consentMutationVersion++;
    _stopHeartbeat();
    _isLoading = true;
    notifyListeners();

    try {
      await AuthApiService.logout();
    } catch (_) {}

    try {
      if (ApiConfig.isGoogleSignInConfigured) {
        final googleSignIn = GoogleSignIn();
        await googleSignIn.signOut();
      }
    } catch (_) {}

    await TokenStorage.clearTokens();
    await PreferenceStorage.clearUserCache();
    _currentUser = null;
    _isLoading = false;
    onUserLoggedOut?.call();
    notifyListeners();
  }

  Future<Map<String, dynamic>?> forgotPassword({required String email}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await AuthApiService.forgotPassword(email: email);
      _isLoading = false;
      notifyListeners();
      return res;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return null;
    } on NetworkException catch (e) {
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return null;
    } catch (e) {
      _errorMessage = 'Password reset request failed: ${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return null;
    }
  }

  Future<String?> verifyResetOtp({
    required String email,
    required String otp,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await AuthApiService.verifyResetOtp(
        email: email,
        otp: otp,
      );
      final resetToken = res['resetToken']?.toString() ?? '';
      _isLoading = false;
      if (resetToken.isEmpty) {
        _errorMessage = 'Invalid server response during OTP verification.';
        notifyListeners();
        return null;
      }
      notifyListeners();
      return resetToken;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return null;
    } on NetworkException catch (e) {
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return null;
    } catch (e) {
      _errorMessage = 'OTP verification failed: ${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return null;
    }
  }

  Future<bool> resetPassword({
    required String resetToken,
    required String newPassword,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await AuthApiService.resetPassword(
        resetToken: resetToken,
        newPassword: newPassword,
      );
      _isLoading = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } on NetworkException catch (e) {
      _errorMessage = e.message;
      _isLoading = false;
      notifyListeners();
      return false;
    } catch (e) {
      _errorMessage = 'Password reset failed: ${e.toString()}';
      _isLoading = false;
      notifyListeners();
      return false;
    }
  }

  Future<void> updateLocalProfileName(String newName) async {
    if (_currentUser == null) return;
    _currentUser = _currentUser!.copyWith(
      fullName: newName.trim(),
    );
    await PreferenceStorage.saveUserCache(_currentUser!.toJson());
    notifyListeners();
  }

  /// Reconciles backend Cloud AI consent with per-user persisted consent.
  /// Preserves granted consent across restarts, token refresh, and logout/re-login,
  /// while respecting withdrawals and policy version changes.
  Future<UserModel> _applyPersistedCloudAiConsent(UserModel user) async {
    if (user.id.trim().isEmpty) return user;
    final local = await PreferenceStorage.getCloudAiConsentForUser(user.id);
    if (local != null &&
        local.policyVersion != PreferenceStorage.currentCloudAiPolicyVersion) {
      return user.copyWith(cloudAiConsent: false, cloudAiConsentAt: null);
    }

    if (local != null && local.pendingSync) {
      unawaited(_syncPendingConsentInBackground(user.id, local.consented));
      return user.copyWith(
        cloudAiConsent: local.consented,
        cloudAiConsentAt: local.consented ? (local.consentedAt ?? DateTime.now()) : null,
      );
    }

    if (user.cloudAiConsent) {
      await PreferenceStorage.saveCloudAiConsentForUser(
        user.id,
        consented: true,
        consentedAt: user.cloudAiConsentAt ?? DateTime.now(),
        pendingSync: false,
      );
      return user;
    }

    if (local != null && local.consented && !local.pendingSync) {
      // Backend explicitly reports consent is withdrawn/false with no pending local sync.
      await PreferenceStorage.saveCloudAiConsentForUser(
        user.id,
        consented: false,
        consentedAt: null,
        pendingSync: false,
      );
      return user.copyWith(cloudAiConsent: false, cloudAiConsentAt: null);
    }

    return user;
  }

  Future<void> _syncPendingConsentInBackground(String userId, bool consent) async {
    try {
      final res = await AuthApiService.updateCloudAiConsent(consent);
      final data = res['data'] as Map<String, dynamic>? ?? res;
      final bool serverConsent = data['cloudAiConsent'] == true;
      final DateTime? consentAt = data['cloudAiConsentAt'] != null
          ? DateTime.tryParse(data['cloudAiConsentAt'].toString())
          : (serverConsent ? DateTime.now() : null);
      await PreferenceStorage.saveCloudAiConsentForUser(
        userId,
        consented: serverConsent,
        consentedAt: consentAt,
        pendingSync: false,
      );
      if (_currentUser != null && _currentUser!.id == userId) {
        _currentUser = _currentUser!.copyWith(
          cloudAiConsent: serverConsent,
          cloudAiConsentAt: consentAt,
        );
        await PreferenceStorage.saveUserCache(_currentUser!.toJson());
        notifyListeners();
      }
    } catch (_) {
      // Keep pendingSync=true for next session/refresh
    }
  }

  Future<bool> updateCloudAiConsent(bool consent) async {
    _consentMutationVersion++;
    _errorMessage = null;

    if (_currentUser == null && !_isInitialized) {
      await initializeAuth();
    }

    final previousUser = _currentUser;
    final userId = _currentUser?.id;
    final optimisticAt = consent ? DateTime.now() : null;

    if (consent && _currentUser != null) {
      _currentUser = _currentUser!.copyWith(
        cloudAiConsent: true,
        cloudAiConsentAt: optimisticAt,
      );
      await PreferenceStorage.saveUserCache(_currentUser!.toJson());
      if (userId != null && userId.isNotEmpty) {
        await PreferenceStorage.saveCloudAiConsentForUser(
          userId,
          consented: true,
          consentedAt: optimisticAt,
          pendingSync: true,
        );
      }
      notifyListeners();
    }

    try {
      final res = await AuthApiService.updateCloudAiConsent(consent);
      final data = res['data'] as Map<String, dynamic>? ?? res;
      final bool newConsent = data.containsKey('cloudAiConsent')
          ? data['cloudAiConsent'] == true
          : consent;
      final DateTime? consentAt = data['cloudAiConsentAt'] != null
          ? DateTime.tryParse(data['cloudAiConsentAt'].toString())
          : (newConsent ? DateTime.now() : null);

      if (_currentUser != null) {
        _currentUser = _currentUser!.copyWith(
          cloudAiConsent: newConsent,
          cloudAiConsentAt: consentAt,
        );
        await PreferenceStorage.saveUserCache(_currentUser!.toJson());
        if (userId != null && userId.isNotEmpty) {
          await PreferenceStorage.saveCloudAiConsentForUser(
            userId,
            consented: newConsent,
            consentedAt: consentAt,
            pendingSync: false,
          );
        }
        notifyListeners();
      }
      return _currentUser != null && newConsent == consent;
    } on ApiException catch (e) {
      if (e.statusCode == 404 && _currentUser != null) {
        if (!consent && userId != null && userId.isNotEmpty) {
          _currentUser = _currentUser!.copyWith(
            cloudAiConsent: false,
            cloudAiConsentAt: null,
          );
          await PreferenceStorage.saveUserCache(_currentUser!.toJson());
          await PreferenceStorage.saveCloudAiConsentForUser(
            userId,
            consented: false,
            consentedAt: null,
            pendingSync: false,
          );
          notifyListeners();
        }
        return true;
      }
      if (!consent) {
        _currentUser = previousUser;
      }
      _errorMessage = e.message;
      notifyListeners();
      return consent && _currentUser != null;
    } on NetworkException catch (e) {
      if (!consent) {
        _currentUser = previousUser;
      }
      _errorMessage = e.message;
      notifyListeners();
      return consent && _currentUser != null;
    } catch (e) {
      if (!consent) {
        _currentUser = previousUser;
      }
      _errorMessage = 'Failed to update Cloud AI consent: $e';
      notifyListeners();
      return consent && _currentUser != null;
    }
  }

  Future<void> refreshProfile() async {
    if (!isAuthenticated) return;
    try {
      final user = await AuthApiService.getMe();
      _currentUser = await _applyPersistedCloudAiConsent(user);
      await PreferenceStorage.saveUserCache(_currentUser!.toJson());
      notifyListeners();
    } catch (_) {}
  }
}

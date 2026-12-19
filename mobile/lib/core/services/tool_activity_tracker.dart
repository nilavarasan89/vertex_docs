import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';

import '../constants/api_endpoints.dart';
import '../network/api_client.dart';
import '../storage/token_storage.dart';

class _ActiveTrackedSession {
  final String sessionId;
  final String toolId;
  final String toolName;
  Timer? heartbeatTimer;
  bool ended = false;

  _ActiveTrackedSession({
    required this.sessionId,
    required this.toolId,
    required this.toolName,
  });
}

/// Tracks real authenticated user tool operations with automatic nesting deduplication,
/// periodic active heartbeats, and foreground/background idle exclusion.
class ToolActivityTracker {
  static const Object _zoneKey = #_vertexToolTrackingZone;
  static final Random _rng = Random.secure();
  static final Map<String, _ActiveTrackedSession> _activeSessions = {};
  static bool _isAppForeground = true;

  @visibleForTesting
  static bool enabled = true;

  @visibleForTesting
  static Future<dynamic> Function(String path, Map<String, dynamic> body)?
      startRequestOverride;

  @visibleForTesting
  static Future<dynamic> Function(String path, Map<String, dynamic> body)?
      updateRequestOverride;

  static String _generateSessionId() {
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final randA = _rng.nextInt(1 << 30).toRadixString(36);
    final randB = _rng.nextInt(1 << 30).toRadixString(36);
    return 'vs_${ts}_${randA}_$randB';
  }

  /// Called from app-level WidgetsBindingObserver so background/idle time is excluded.
  static void handleAppLifecycleState(AppLifecycleState state) {
    final nowForeground = state == AppLifecycleState.resumed;
    if (nowForeground == _isAppForeground) return;
    _isAppForeground = nowForeground;

    if (!_isAppForeground) {
      for (final entry in _activeSessions.values) {
        if (!entry.ended) {
          unawaited(_sendHeartbeat(entry.sessionId, active: false));
        }
      }
    } else {
      for (final entry in _activeSessions.values) {
        if (!entry.ended) {
          unawaited(_sendHeartbeat(entry.sessionId, active: true));
        }
      }
    }
  }

  static Future<bool> _hasAuthToken() async {
    if (startRequestOverride != null || updateRequestOverride != null) {
      return true;
    }
    try {
      final token = await TokenStorage.getAccessToken();
      return token != null && token.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _sendStart({
    required String sessionId,
    required String toolId,
    required String toolName,
    Map<String, dynamic>? metadata,
  }) async {
    try {
      final payload = <String, dynamic>{
        'sessionId': sessionId,
        'toolId': toolId,
        'toolName': toolName,
        if (metadata != null && metadata.isNotEmpty) 'metadata': metadata,
      };
      if (startRequestOverride != null) {
        await startRequestOverride!(ApiEndpoints.activitySessionStart, payload);
      } else {
        await ApiClient.post(ApiEndpoints.activitySessionStart, body: payload);
      }
    } catch (_) {
      // Never block or crash user tool operations if analytics network call fails
    }
  }

  static Future<void> _sendHeartbeat(String sessionId, {required bool active}) async {
    try {
      final path = ApiEndpoints.activitySessionHeartbeat(sessionId);
      final body = {'active': active};
      if (updateRequestOverride != null) {
        await updateRequestOverride!(path, body);
      } else {
        await ApiClient.patch(path, body: body);
      }
    } catch (_) {
      // Best-effort heartbeat
    }
  }

  static Future<void> _sendEnd({
    required String sessionId,
    required String status,
    String? operationResult,
    Map<String, dynamic>? metadata,
  }) async {
    try {
      final path = ApiEndpoints.activitySessionEnd(sessionId);
      final body = <String, dynamic>{
        'status': status,
        if (operationResult != null) 'operationResult': operationResult,
        if (metadata != null && metadata.isNotEmpty) 'metadata': metadata,
      };
      if (updateRequestOverride != null) {
        await updateRequestOverride!(path, body);
      } else {
        await ApiClient.patch(path, body: body);
      }
    } catch (_) {
      // Best-effort session completion
    }
  }

  /// Wraps a real tool operation (`action`), preventing nested duplicate tracking via Zone.
  static Future<T> trackOperation<T>({
    required String toolId,
    required String toolName,
    required Future<T> Function() action,
    Map<String, dynamic>? metadata,
  }) async {
    if (!enabled || Zone.current[_zoneKey] == true) {
      return await action();
    }

    final authed = await _hasAuthToken();
    if (!authed) {
      return await action();
    }

    final sessionId = _generateSessionId();
    final activeSession = _ActiveTrackedSession(
      sessionId: sessionId,
      toolId: toolId,
      toolName: toolName,
    );
    _activeSessions[sessionId] = activeSession;

    await _sendStart(
      sessionId: sessionId,
      toolId: toolId,
      toolName: toolName,
      metadata: metadata,
    );

    activeSession.heartbeatTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        if (!activeSession.ended) {
          unawaited(_sendHeartbeat(sessionId, active: _isAppForeground));
        }
      },
    );

    String status = 'COMPLETED';
    String opResult = 'SUCCESS';
    try {
      final result = await runZoned(
        action,
        zoneValues: {_zoneKey: true},
      );
      return result;
    } catch (e) {
      final lower = e.toString().toLowerCase();
      if (lower.contains('cancel')) {
        status = 'CANCELLED';
        opResult = 'CANCELLED';
      } else {
        status = 'FAILED';
        opResult = 'FAILED';
      }
      rethrow;
    } finally {
      activeSession.ended = true;
      activeSession.heartbeatTimer?.cancel();
      _activeSessions.remove(sessionId);
      await _sendEnd(
        sessionId: sessionId,
        status: status,
        operationResult: opResult,
      );
    }
  }

  /// Starts a manual session for interactive multi-step editors (returns sessionId or null).
  static Future<String?> startInteractiveSession({
    required String toolId,
    required String toolName,
    Map<String, dynamic>? metadata,
  }) async {
    if (!enabled || !(await _hasAuthToken())) return null;
    final sessionId = _generateSessionId();
    final activeSession = _ActiveTrackedSession(
      sessionId: sessionId,
      toolId: toolId,
      toolName: toolName,
    );
    _activeSessions[sessionId] = activeSession;
    await _sendStart(
      sessionId: sessionId,
      toolId: toolId,
      toolName: toolName,
      metadata: metadata,
    );
    activeSession.heartbeatTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) {
        if (!activeSession.ended) {
          unawaited(_sendHeartbeat(sessionId, active: _isAppForeground));
        }
      },
    );
    return sessionId;
  }

  static Future<void> endInteractiveSession(
    String? sessionId, {
    String status = 'COMPLETED',
    String? operationResult,
  }) async {
    if (sessionId == null || sessionId.isEmpty) return;
    final activeSession = _activeSessions.remove(sessionId);
    if (activeSession != null) {
      activeSession.ended = true;
      activeSession.heartbeatTimer?.cancel();
    }
    await _sendEnd(
      sessionId: sessionId,
      status: status,
      operationResult: operationResult ?? (status == 'COMPLETED' ? 'SUCCESS' : status),
    );
  }
}

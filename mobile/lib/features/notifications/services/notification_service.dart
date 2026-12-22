import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Centralized local notification manager for Vertex Docs Mobile.
///
/// Handles document upload/download progress, security alerts, and system notifications.
class NotificationService {
  static final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  static bool _isInitialized = false;
  static void Function(String? payload)? _onNotificationTapped;
  static final Map<String, DateTime> _recentDownloadNotifications = {};

  static const String _channelId = 'vertex_docs_channel';
  static const String _channelName = 'Vertex Docs Notifications';
  static const String _channelDesc =
      'Notifications for document uploads, downloads, and security events';

  static String get channelId => _channelId;
  static String get channelName => _channelName;

  /// Initializes the local notification plugin with platform-specific settings.
  static Future<void> initialize({
    void Function(String? payload)? onNotificationTapped,
  }) async {
    // Keep the latest handler even if the plugin was initialized earlier.
    _onNotificationTapped = onNotificationTapped;

    if (_isInitialized) return;

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _notifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        _onNotificationTapped?.call(response.payload);
      },
    );

    // Create high-importance Android notification channel
    final androidImplementation =
        _notifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();

    if (androidImplementation != null) {
      const channel = AndroidNotificationChannel(
        _channelId,
        _channelName,
        description: _channelDesc,
        importance: Importance.high,
      );
      await androidImplementation.createNotificationChannel(channel);
    }

    _isInitialized = true;
  }

  /// Displays an immediate notification
  static Future<void> showNotification({
    int id = 0,
    required String title,
    required String body,
    String? payload,
  }) async {
    try {
      const androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.high,
        priority: Priority.high,
      );

      const darwinDetails = DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      );

      const details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
      );

      await _notifications.show(id, title, body, details, payload: payload);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[NotificationService] Error displaying notification: $e');
      }
    }
  }

  /// Returns the notification payload if the app was launched from a notification tap
  /// (e.g., after the app was killed/restarted).
  static Future<String?> getLaunchPayload() async {
    try {
      final details = await _notifications.getNotificationAppLaunchDetails();
      if (details != null && details.didNotificationLaunchApp) {
        return details.notificationResponse?.payload;
      }
    } catch (_) {}
    return null;
  }

  /// Displays or updates an ongoing download progress notification.
  static Future<void> showDownloadProgress({
    required int id,
    required String fileName,
    required int progress,
    int maxProgress = 100,
  }) async {
    try {
      final androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDesc,
        importance: Importance.low,
        priority: Priority.low,
        onlyAlertOnce: true,
        showProgress: true,
        maxProgress: maxProgress,
        progress: progress.clamp(0, maxProgress),
        ongoing: progress < maxProgress,
      );
      final details = NotificationDetails(android: androidDetails);
      await _notifications.show(
        id,
        'Downloading $fileName',
        '$progress%',
        details,
      );
    } catch (_) {}
  }

  /// Displays download completion with an action payload. Tapping the
  /// notification opens the document (wired in `main.dart`).
  static Future<void> showDownloadComplete({
    required String fileName,
    required String filePath,
    String? location,
    int? notificationId,
  }) async {
    final dedupKey = '$fileName|$filePath';
    final now = DateTime.now();
    final last = _recentDownloadNotifications[dedupKey];
    if (last != null && now.difference(last).inSeconds < 3) {
      return; // Prevent duplicate completion notifications
    }
    _recentDownloadNotifications[dedupKey] = now;

    final where = location == null || location.isEmpty
        ? 'Downloads'
        : location;
    await showNotification(
      id: notificationId ?? (fileName.hashCode.abs() % 100000),
      title: 'Download Complete',
      body: '$fileName saved to $where. Tap to open.',
      payload: filePath,
    );
  }

  /// Displays upload completion
  static Future<void> showUploadComplete({
    required String fileName,
  }) async {
    await showNotification(
      id: fileName.hashCode.abs() % 100000,
      title: 'Document Uploaded',
      body: '$fileName has been securely synced to your cloud vault.',
    );
  }

  /// Displays security alert notification
  static Future<void> showSecurityAlert({
    required String title,
    required String message,
  }) async {
    await showNotification(
      id: 99999,
      title: title,
      body: message,
    );
  }

  /// Cancels an active notification by id
  static Future<void> cancel(int id) async {
    await _notifications.cancel(id);
  }

  /// Cancels all active notifications
  static Future<void> cancelAll() async {
    await _notifications.cancelAll();
  }
}

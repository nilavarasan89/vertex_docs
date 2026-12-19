import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../features/notifications/services/notification_service.dart';

/// Result of a "save to device Downloads" operation.
class DownloadResult {
  const DownloadResult({
    required this.success,
    this.savedPath,
    this.displayName,
    this.location,
    this.bytes,
    this.usedMediaStore = false,
    this.message,
  });

  final bool success;

  /// Path or content URI returned by the platform. For Android 10+ this is a
  /// `content://` MediaStore URI; on older Android it is an absolute file path.
  final String? savedPath;
  final String? displayName;
  final String? location;
  final int? bytes;
  final bool usedMediaStore;
  final String? message;

  static DownloadResult failure(String message) =>
      DownloadResult(success: false, message: message);
}

/// Single, reusable entry point for saving generated documents to the device's
/// public Downloads folder.
///
/// - Android 10+ (API 29): uses the native `MediaStore.Downloads` bridge from
///   [MainActivity], so no storage permission or legacy file access is needed.
/// - Android 7–9 (API 24–28): requests `WRITE_EXTERNAL_STORAGE` once and writes
///   to the public Downloads directory through the same native bridge.
/// - iOS/desktop: falls back to the platform downloads/documents directory.
///
/// Every successful save also posts a local notification whose payload is the
/// original (still readable) app file path, so tapping the notification opens
/// the document. During development the notification payload is logged.
class DownloadService {
  static const MethodChannel _channel =
      MethodChannel('com.jmvertex.vertexdoxs/downloads');

  static const String _downloadsChannel = 'com.jmvertex.vertexdoxs/downloads';

  /// Saves [sourcePath] into the public Downloads folder and (by default)
  /// raises a completion notification.
  ///
  /// [preferredFileName] lets callers provide a cleaner name than the internal
  /// temp file name. Duplicate names are automatically de-duplicated
  /// (`name (1).pdf`, `name (2).pdf`, ...).
  static Future<DownloadResult> saveToDownloads({
    required String sourcePath,
    String? preferredFileName,
    String? mimeType,
    bool notify = true,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      return DownloadResult.failure('Output file not found on device.');
    }
    try {
      final len = await source.length();
      if (len <= 0) {
        return DownloadResult.failure('Output file is empty (0 bytes).');
      }
      await source.openRead(0, 1).first;
    } catch (e) {
      return DownloadResult.failure('Output file is not readable: $e');
    }

    final resolvedMime = mimeType ?? inferMimeType(preferredFileName ?? sourcePath);
    final requestedDisplay = preferredFileName ?? _fileNameOf(source.path);
    final notifId = requestedDisplay.hashCode.abs() % 100000;
    bool notificationAllowed = true;

    try {
      if (Platform.isAndroid) {
        notificationAllowed = await _ensureAndroidPermissions();
        if (notify && notificationAllowed) {
          await NotificationService.showDownloadProgress(
            id: notifId,
            fileName: requestedDisplay,
            progress: 25,
          );
        }
        final raw = await _channel.invokeMapMethod<String, dynamic>(
          'saveToDownloads',
          {
            'path': source.path,
            'fileName': preferredFileName,
            'mimeType': resolvedMime,
          },
        );

        if (raw == null) {
          return DownloadResult.failure('Downloads bridge returned no result.');
        }

        final savedName = (raw['fileName'] as String?) ??
            preferredFileName ??
            _fileNameOf(source.path);
        final savedPath = raw['path'] as String?;

        return await _finish(
          source: source,
          savedName: savedName,
          savedPath: savedPath,
          mimeType: resolvedMime,
          location: raw['location'] as String?,
          bytes: (raw['bytes'] as num?)?.toInt(),
          usedMediaStore: raw['mediaStore'] == true,
          notify: notify && notificationAllowed,
          notificationId: notifId,
        );
      }

      // Non-Android fallback: use the platform Downloads/Documents folder.
      Directory? targetDir;
      try {
        targetDir = await getDownloadsDirectory();
      } catch (_) {
        targetDir = null;
      }
      targetDir ??= await getApplicationDocumentsDirectory();

      final requested = preferredFileName ?? _fileNameOf(source.path);
      final finalName = await _uniqueFileName(targetDir, requested);
      final target = File('${targetDir.path}${Platform.pathSeparator}$finalName');
      if (target.path != source.path) {
        await source.copy(target.path);
      }

      return await _finish(
        source: source,
        savedName: finalName,
        savedPath: target.path,
        mimeType: resolvedMime,
        location: targetDir.path,
        bytes: await target.length(),
        usedMediaStore: false,
        notify: notify && notificationAllowed,
        notificationId: notifId,
      );
    } on PlatformException catch (e) {
      return DownloadResult.failure(e.message ?? 'Unable to save to Downloads.');
    } catch (e) {
      return DownloadResult.failure(e.toString());
    }
  }

  static Future<DownloadResult> _finish({
    required File source,
    required String savedName,
    required String? savedPath,
    required String mimeType,
    required String? location,
    required int? bytes,
    required bool usedMediaStore,
    required bool notify,
    required int notificationId,
  }) async {
    if (notify) {
      final payloadJson = jsonEncode({
        'uri': savedPath ?? source.path,
        'fallbackPath': await source.exists() ? source.path : null,
        'mimeType': mimeType,
      });
      await NotificationService.showDownloadComplete(
        fileName: savedName,
        filePath: payloadJson,
        location: location ?? 'Downloads',
        notificationId: notificationId,
      );
    }

    return DownloadResult(
      success: true,
      savedPath: savedPath,
      displayName: savedName,
      location: location,
      bytes: bytes,
      usedMediaStore: usedMediaStore,
    );
  }

  /// Opens a downloaded file from a notification payload even after app restart.
  static Future<void> openFromNotificationPayload(String payload) async {
    if (payload.trim().isEmpty) return;
    String? uri;
    String? fallbackPath;
    String? mimeType;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        uri = decoded['uri']?.toString();
        fallbackPath = decoded['fallbackPath']?.toString();
        mimeType = decoded['mimeType']?.toString();
      }
    } catch (_) {
      uri = payload;
    }

    if (Platform.isAndroid && uri != null && uri.startsWith('content://')) {
      try {
        final opened = await _channel.invokeMethod<bool>(
          'openDownloadedFile',
          {
            'uri': uri,
            'mimeType': mimeType ?? 'application/octet-stream',
          },
        );
        if (opened == true) return;
      } catch (_) {}
    }

    if (fallbackPath != null &&
        fallbackPath.isNotEmpty &&
        await File(fallbackPath).exists()) {
      await OpenFilex.open(fallbackPath, type: mimeType);
      return;
    }
    if (uri != null && uri.isNotEmpty) {
      await OpenFilex.open(uri, type: mimeType);
    }
  }

  /// Requests the permissions required on older Android versions and for
  /// notifications. Never throws; returns true if notifications are permitted.
  static Future<bool> _ensureAndroidPermissions() async {
    bool notificationAllowed = true;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      if (info.version.sdkInt < 29) {
        final storage = await Permission.storage.status;
        if (!storage.isGranted) {
          await Permission.storage.request();
        }
      }
      final notification = await Permission.notification.status;
      if (!notification.isGranted) {
        final res = await Permission.notification.request();
        notificationAllowed = res.isGranted;
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[DownloadService] Permission probe failed: $e');
      }
    }
    return notificationAllowed;
  }

  static Future<String> _uniqueFileName(Directory dir, String requested) async {
    final dot = requested.lastIndexOf('.');
    final base = dot > 0 ? requested.substring(0, dot) : requested;
    final ext = dot > 0 ? requested.substring(dot) : '';
    var candidate = requested;
    var index = 1;
    while (await File('${dir.path}${Platform.pathSeparator}$candidate').exists()) {
      candidate = '$base ($index)$ext';
      index++;
      if (index > 9999) break;
    }
    return candidate;
  }

  static String _fileNameOf(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty ? 'document' : parts.last;
  }

  /// Best-effort MIME detection based on the file extension.
  static String inferMimeType(String path) {
    final lower = path.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (lower.endsWith('.doc')) return 'application/msword';
    if (lower.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (lower.endsWith('.xls')) return 'application/vnd.ms-excel';
    if (lower.endsWith('.pptx')) {
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    }
    if (lower.endsWith('.ppt')) return 'application/vnd.ms-powerpoint';
    if (lower.endsWith('.txt')) return 'text/plain';
    if (lower.endsWith('.csv')) return 'text/csv';
    if (lower.endsWith('.md')) return 'text/markdown';
    if (lower.endsWith('.rtf')) return 'application/rtf';
    if (lower.endsWith('.html')) return 'text/html';
    if (lower.endsWith('.json')) return 'application/json';
    if (lower.endsWith('.zip')) return 'application/zip';
    if (lower.endsWith('.odt')) return 'application/vnd.oasis.opendocument.text';
    if (lower.endsWith('.ods')) return 'application/vnd.oasis.opendocument.spreadsheet';
    if (lower.endsWith('.odp')) return 'application/vnd.oasis.opendocument.presentation';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.svg')) return 'image/svg+xml';
    return 'application/octet-stream';
  }

  /// Returns true when the native bridge is available on this platform.
  static bool get isNativeBridgeSupported =>
      !kIsWeb && Platform.isAndroid;

  static const String debugChannelName = _downloadsChannel;
}

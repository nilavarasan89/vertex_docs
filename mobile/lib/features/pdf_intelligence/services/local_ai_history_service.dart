import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/storage/local_storage_service.dart';
import '../../../core/storage/preference_storage.dart';
import '../models/ai_document_history_model.dart';

/// Persists all VertexAI chatbot and PDF tool document operations per authenticated user
/// using SharedPreferences so history survives app restarts without temporary paths.
class LocalAiHistoryService {
  static const String _keyPrefix = 'ai_document_history_v1_';
  static const int _maxEntriesPerUser = 250;

  static Future<String> _resolveUserKey([String? userId]) async {
    final uid = userId ??
        LocalStorageService.activeUserId ??
        await PreferenceStorage.getCachedUserId() ??
        'default';
    return '$_keyPrefix$uid';
  }

  static Future<void> recordOperation({
    required String toolId,
    required String toolName,
    required String originalFileName,
    required String generatedFileName,
    required String outputFilePath,
    required int fileSizeBytes,
    String status = 'COMPLETED',
    String? textPreview,
    String? storageTarget,
    String? userId,
  }) async {
    try {
      final key = await _resolveUserKey(userId);
      final prefs = await SharedPreferences.getInstance();
      final existing = await getHistory(userId: userId);

      final jobType = _mapToolIdToJobType(toolId);
      final entry = AiHistoryEntry(
        id: 'local_hist_${DateTime.now().microsecondsSinceEpoch}',
        jobType: jobType,
        status: status,
        createdAt: DateTime.now(),
        metadata: {
          'title': generatedFileName,
          'toolId': toolId,
          'toolName': toolName,
          'originalFileName': originalFileName,
          'generatedFileName': generatedFileName,
          'outputFilePath': outputFilePath,
          'fileSizeBytes': fileSizeBytes,
          'storageLocation': storageTarget ?? 'Local Vault',
          if (textPreview != null && textPreview.trim().isNotEmpty)
            'summary': textPreview.length > 400
                ? '${textPreview.substring(0, 397)}...'
                : textPreview,
        },
      );

      final updated = [entry, ...existing].take(_maxEntriesPerUser).toList();
      final encoded = jsonEncode(updated.map((e) => e.toJson()).toList());
      await prefs.setString(key, encoded);
    } catch (_) {
      // Best-effort persistence; never block tool completion
    }
  }

  static Future<List<AiHistoryEntry>> getHistory({
    String? type,
    String? userId,
  }) async {
    try {
      final key = await _resolveUserKey(userId);
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      final items = decoded
          .whereType<Map<String, dynamic>>()
          .map(AiHistoryEntry.fromJson)
          .toList();
      if (type != null && type != 'ALL' && type.isNotEmpty) {
        return items.where((e) => e.jobType == type).toList();
      }
      return items;
    } catch (_) {
      return [];
    }
  }

  static Future<void> deleteEntry(String id, {String? userId}) async {
    final key = await _resolveUserKey(userId);
    final prefs = await SharedPreferences.getInstance();
    final existing = await getHistory(userId: userId);
    final updated = existing.where((e) => e.id != id).toList();
    await prefs.setString(
      key,
      jsonEncode(updated.map((e) => e.toJson()).toList()),
    );
  }

  static String _mapToolIdToJobType(String toolId) {
    switch (toolId) {
      case 'pdf_summarize':
      case 'ai_pdf_summarizer':
        return 'SUMMARIZATION';
      case 'pdf_translate':
      case 'pdf_translator':
        return 'TRANSLATION';
      case 'pdf_to_markdown':
        return 'CONVERSION';
      case 'ai_question_generator':
      case 'pdf_question_generator':
        return 'QUESTION_GENERATION';
      default:
        return 'PDF_TOOL';
    }
  }
}

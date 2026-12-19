import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/storage/local_storage_service.dart';
import '../../../core/storage/preference_storage.dart';
import '../models/ai_conversation_model.dart';

/// Persists VertexAI chatbot conversations and messages per authenticated user
/// in SharedPreferences so local PDF tool chats, attachments, and cloud AI
/// conversations survive app restarts and offline usage.
class LocalAiConversationService {
  static const String _keyPrefix = 'ai_conversations_v1_';
  static const int _maxConversationsPerUser = 100;

  static Future<String> _resolveUserKey([String? userId]) async {
    final uid = userId ??
        LocalStorageService.activeUserId ??
        await PreferenceStorage.getCachedUserId() ??
        'default';
    return '$_keyPrefix$uid';
  }

  static Future<List<AiConversationModel>> getConversations({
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
          .map(AiConversationModel.fromJson)
          .toList();
      items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return items;
    } catch (_) {
      return [];
    }
  }

  static Future<AiConversationModel?> getConversation(
    String conversationId, {
    String? userId,
  }) async {
    final items = await getConversations(userId: userId);
    for (final item in items) {
      if (item.id == conversationId) return item;
    }
    return null;
  }

  static Future<void> saveConversation(
    AiConversationModel conversation, {
    String? userId,
  }) async {
    try {
      final key = await _resolveUserKey(userId);
      final prefs = await SharedPreferences.getInstance();
      final existing = await getConversations(userId: userId);

      final filtered = existing.where((c) => c.id != conversation.id).toList();
      final updated = [conversation, ...filtered]
          .take(_maxConversationsPerUser)
          .toList();
      await prefs.setString(
        key,
        jsonEncode(updated.map((c) => c.toJson()).toList()),
      );
    } catch (_) {
      // Best-effort persistence; never block chat flow
    }
  }

  static Future<void> deleteConversation(
    String conversationId, {
    String? userId,
  }) async {
    try {
      final key = await _resolveUserKey(userId);
      final prefs = await SharedPreferences.getInstance();
      final existing = await getConversations(userId: userId);
      final updated = existing.where((c) => c.id != conversationId).toList();
      await prefs.setString(
        key,
        jsonEncode(updated.map((c) => c.toJson()).toList()),
      );
    } catch (_) {
      // Ignore storage error
    }
  }
}

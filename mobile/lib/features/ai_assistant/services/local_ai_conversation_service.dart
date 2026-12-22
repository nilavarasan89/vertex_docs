import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/storage/local_storage_service.dart';
import '../../../core/storage/preference_storage.dart';
import '../models/ai_conversation_model.dart';

List<Map<String, dynamic>> _decodeConversationsJson(String raw) {
  final decoded = jsonDecode(raw) as List<dynamic>;
  return decoded.whereType<Map<String, dynamic>>().toList();
}

String _encodeConversationsJson(List<Map<String, dynamic>> payload) {
  return jsonEncode(payload);
}

/// Persists VertexAI chatbot conversations and messages per authenticated user
/// in SharedPreferences so local PDF tool chats, attachments, and cloud AI
/// conversations survive app restarts and offline usage.
class LocalAiConversationService {
  static const String _keyPrefix = 'ai_conversations_v1_';
  static const String _deletedKeyPrefix = 'ai_deleted_conversations_v1_';
  static const int _maxConversationsPerUser = 100;
  static final Map<String, List<AiConversationModel>> _memoryCache = {};
  static Future<void> _writeChain = Future<void>.value();

  static Future<String> _resolveUserKey([String? userId]) async {
    final uid = userId ??
        LocalStorageService.activeUserId ??
        await PreferenceStorage.getCachedUserId() ??
        'default';
    return '$_keyPrefix$uid';
  }

  static Future<String> _resolveDeletedKey([String? userId]) async {
    final uid = userId ??
        LocalStorageService.activeUserId ??
        await PreferenceStorage.getCachedUserId() ??
        'default';
    return '$_deletedKeyPrefix$uid';
  }

  static Future<T> _enqueueWrite<T>(Future<T> Function() action) {
    final completer = _writeChain.then((_) => action(), onError: (_) => action());
    _writeChain = completer.then((_) {}, onError: (_) {});
    return completer;
  }

  static Future<Set<String>> getDeletedIds({String? userId}) async {
    try {
      final key = await _resolveDeletedKey(userId);
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(key) ?? const <String>[]).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  static Future<void> markDeletedIds(
    Iterable<String> ids, {
    String? userId,
  }) async {
    final cleanIds = ids.where((e) => e.trim().isNotEmpty).toList();
    if (cleanIds.isEmpty) return;
    try {
      final key = await _resolveDeletedKey(userId);
      final prefs = await SharedPreferences.getInstance();
      final existing = (prefs.getStringList(key) ?? const <String>[]).toSet();
      existing.addAll(cleanIds);
      await prefs.setStringList(key, existing.take(500).toList());
    } catch (_) {}
  }

  static Future<void> unmarkDeletedId(String id, {String? userId}) async {
    if (id.trim().isEmpty) return;
    try {
      final key = await _resolveDeletedKey(userId);
      final prefs = await SharedPreferences.getInstance();
      final existing = (prefs.getStringList(key) ?? const <String>[]).toSet();
      if (existing.remove(id)) {
        await prefs.setStringList(key, existing.toList());
      }
    } catch (_) {}
  }

  static Future<List<AiConversationModel>> getConversations({
    String? userId,
  }) async {
    try {
      final key = await _resolveUserKey(userId);
      final cached = _memoryCache[key];
      if (cached != null) {
        return List<AiConversationModel>.from(cached);
      }
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) {
        _memoryCache[key] = const [];
        return [];
      }
      final List<Map<String, dynamic>> rawMaps = raw.length > 16384
          ? await compute(_decodeConversationsJson, raw)
          : _decodeConversationsJson(raw);
      final items = rawMaps.map(AiConversationModel.fromJson).toList();
      items.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      _memoryCache[key] = items;
      return List<AiConversationModel>.from(items);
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

  static Future<void> _persistList(
    String key,
    List<AiConversationModel> items,
  ) async {
    _memoryCache[key] = List<AiConversationModel>.from(items);
    final prefs = await SharedPreferences.getInstance();
    final payload = items.map((c) => c.toJson()).toList();
    final encoded = payload.length > 8
        ? await compute(_encodeConversationsJson, payload)
        : _encodeConversationsJson(payload);
    await prefs.setString(key, encoded);
  }

  static Future<void> saveConversation(
    AiConversationModel conversation, {
    String? userId,
  }) async {
    await _enqueueWrite(() async {
      try {
        final key = await _resolveUserKey(userId);
        final existing = await getConversations(userId: userId);
        await unmarkDeletedId(conversation.id, userId: userId);

        final filtered =
            existing.where((c) => c.id != conversation.id).toList();
        final updated = [conversation, ...filtered]
            .take(_maxConversationsPerUser)
            .toList();
        await _persistList(key, updated);
      } catch (_) {
        // Best-effort persistence; never block chat flow
      }
    });
  }

  static Future<void> deleteConversation(
    String conversationId, {
    String? userId,
  }) async {
    await deleteConversations([conversationId], userId: userId);
  }

  static Future<void> deleteConversations(
    Iterable<String> conversationIds, {
    String? userId,
  }) async {
    final idSet = conversationIds.where((e) => e.trim().isNotEmpty).toSet();
    if (idSet.isEmpty) return;
    await _enqueueWrite(() async {
      try {
        final key = await _resolveUserKey(userId);
        await markDeletedIds(idSet, userId: userId);
        final existing = await getConversations(userId: userId);
        final updated =
            existing.where((c) => !idSet.contains(c.id)).toList();
        await _persistList(key, updated);
      } catch (_) {
        // Ignore storage error
      }
    });
  }

  static Future<void> deleteAllConversations({String? userId}) async {
    await _enqueueWrite(() async {
      try {
        final key = await _resolveUserKey(userId);
        final existing = await getConversations(userId: userId);
        await markDeletedIds(existing.map((c) => c.id), userId: userId);
        await _persistList(key, const []);
      } catch (_) {
        // Ignore storage error
      }
    });
  }
}

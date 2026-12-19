import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class SavedPromptItem {
  final String id;
  final String title;
  final String prompt;
  final bool isFavorite;
  final DateTime createdAt;

  const SavedPromptItem({
    required this.id,
    required this.title,
    required this.prompt,
    this.isFavorite = false,
    required this.createdAt,
  });

  SavedPromptItem copyWith({
    String? id,
    String? title,
    String? prompt,
    bool? isFavorite,
    DateTime? createdAt,
  }) {
    return SavedPromptItem(
      id: id ?? this.id,
      title: title ?? this.title,
      prompt: prompt ?? this.prompt,
      isFavorite: isFavorite ?? this.isFavorite,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'prompt': prompt,
        'isFavorite': isFavorite,
        'createdAt': createdAt.toIso8601String(),
      };

  factory SavedPromptItem.fromJson(Map<String, dynamic> json) {
    return SavedPromptItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      prompt: json['prompt']?.toString() ?? '',
      isFavorite: json['isFavorite'] == true,
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now(),
    );
  }
}

class SavedPromptsService {
  static const String _storageKey = 'vertex_ai_saved_prompts_v1';

  static List<SavedPromptItem> _defaultPrompts() {
    final now = DateTime.now();
    return [
      SavedPromptItem(
        id: 'default_1',
        title: 'Summarize a document',
        prompt: 'Get a short and clear summary.',
        isFavorite: true,
        createdAt: now,
      ),
      SavedPromptItem(
        id: 'default_2',
        title: 'Extract key information',
        prompt: 'Pull out important details, dates, and action items.',
        isFavorite: true,
        createdAt: now.subtract(const Duration(minutes: 1)),
      ),
      SavedPromptItem(
        id: 'default_3',
        title: 'Rewrite this text',
        prompt: 'Make it clear, concise, and professional.',
        isFavorite: false,
        createdAt: now.subtract(const Duration(minutes: 2)),
      ),
      SavedPromptItem(
        id: 'default_4',
        title: 'Generate presentation ideas',
        prompt: 'Create a topic-wise slides outline for this document.',
        isFavorite: false,
        createdAt: now.subtract(const Duration(minutes: 3)),
      ),
      SavedPromptItem(
        id: 'default_5',
        title: 'Analyze an image',
        prompt: 'Describe the image and extract text (OCR).',
        isFavorite: false,
        createdAt: now.subtract(const Duration(minutes: 4)),
      ),
    ];
  }

  Future<List<SavedPromptItem>> getPrompts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) {
      final defaults = _defaultPrompts();
      await _savePrompts(defaults);
      return defaults;
    }
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(SavedPromptItem.fromJson)
          .toList();
    } catch (_) {
      return _defaultPrompts();
    }
  }

  Future<void> _savePrompts(List<SavedPromptItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<SavedPromptItem> addPrompt({
    required String title,
    required String prompt,
    bool isFavorite = false,
  }) async {
    final items = await getPrompts();
    final item = SavedPromptItem(
      id: 'prompt_${DateTime.now().millisecondsSinceEpoch}',
      title: title.trim(),
      prompt: prompt.trim(),
      isFavorite: isFavorite,
      createdAt: DateTime.now(),
    );
    items.insert(0, item);
    await _savePrompts(items);
    return item;
  }

  Future<void> updatePrompt(SavedPromptItem updated) async {
    final items = await getPrompts();
    final idx = items.indexWhere((e) => e.id == updated.id);
    if (idx != -1) {
      items[idx] = updated;
      await _savePrompts(items);
    }
  }

  Future<void> deletePrompt(String id) async {
    final items = await getPrompts();
    items.removeWhere((e) => e.id == id);
    await _savePrompts(items);
  }

  Future<void> toggleFavorite(String id) async {
    final items = await getPrompts();
    final idx = items.indexWhere((e) => e.id == id);
    if (idx != -1) {
      items[idx] = items[idx].copyWith(isFavorite: !items[idx].isFavorite);
      await _savePrompts(items);
    }
  }
}

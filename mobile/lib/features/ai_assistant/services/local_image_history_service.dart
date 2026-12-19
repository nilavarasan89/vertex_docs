import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

class ImageHistoryItem {
  final String id;
  final String title;
  final String filePath;
  final String category; // 'generated', 'analyzed', 'edited', 'document'
  final DateTime createdAt;
  final String? extractedText;
  final String? prompt;

  const ImageHistoryItem({
    required this.id,
    required this.title,
    required this.filePath,
    required this.category,
    required this.createdAt,
    this.extractedText,
    this.prompt,
  });

  ImageHistoryItem copyWith({
    String? id,
    String? title,
    String? filePath,
    String? category,
    DateTime? createdAt,
    String? extractedText,
    String? prompt,
  }) {
    return ImageHistoryItem(
      id: id ?? this.id,
      title: title ?? this.title,
      filePath: filePath ?? this.filePath,
      category: category ?? this.category,
      createdAt: createdAt ?? this.createdAt,
      extractedText: extractedText ?? this.extractedText,
      prompt: prompt ?? this.prompt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'filePath': filePath,
        'category': category,
        'createdAt': createdAt.toIso8601String(),
        if (extractedText != null) 'extractedText': extractedText,
        if (prompt != null) 'prompt': prompt,
      };

  factory ImageHistoryItem.fromJson(Map<String, dynamic> json) {
    return ImageHistoryItem(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'image.png',
      filePath: json['filePath']?.toString() ?? '',
      category: json['category']?.toString() ?? 'analyzed',
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      extractedText: json['extractedText']?.toString(),
      prompt: json['prompt']?.toString(),
    );
  }
}

class LocalImageHistoryService {
  static const String _storageKey = 'vertex_ai_image_history_v1';

  Future<List<ImageHistoryItem>> getItems() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_storageKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final items = list
          .whereType<Map<String, dynamic>>()
          .map(ImageHistoryItem.fromJson)
          .toList();
      items.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return items;
    } catch (_) {
      return [];
    }
  }

  Future<void> _saveItems(List<ImageHistoryItem> items) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }

  Future<ImageHistoryItem> addItem({
    required String title,
    required String filePath,
    required String category,
    String? extractedText,
    String? prompt,
  }) async {
    final items = await getItems();
    final item = ImageHistoryItem(
      id: 'img_${DateTime.now().millisecondsSinceEpoch}',
      title: title,
      filePath: filePath,
      category: category,
      createdAt: DateTime.now(),
      extractedText: extractedText,
      prompt: prompt,
    );
    items.removeWhere((e) => e.filePath == filePath && e.category == category);
    items.insert(0, item);
    await _saveItems(items);
    return item;
  }

  Future<void> renameItem(String id, String newTitle) async {
    final items = await getItems();
    final idx = items.indexWhere((e) => e.id == id);
    if (idx != -1) {
      items[idx] = items[idx].copyWith(title: newTitle.trim());
      await _saveItems(items);
    }
  }

  Future<void> deleteItem(String id) async {
    final items = await getItems();
    items.removeWhere((e) => e.id == id);
    await _saveItems(items);
  }

  Future<void> clearAll() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_storageKey);
  }
}

class AiHistoryEntry {
  final String id;
  final String jobType; // "SUMMARIZATION" | "TRANSLATION" | "CONVERSION" | "MARKDOWN_CONVERSION"
  final String status;
  final String? documentId;
  final DateTime createdAt;
  final Map<String, dynamic> metadata;

  const AiHistoryEntry({
    required this.id,
    required this.jobType,
    required this.status,
    this.documentId,
    required this.createdAt,
    required this.metadata,
  });

  String get title =>
      metadata['generatedFileName'] as String? ??
      metadata['title'] as String? ??
      'Document AI Task';

  String? get toolId => metadata['toolId'] as String?;
  String get toolName => metadata['toolName'] as String? ?? operationLabel;
  String? get originalFileName => metadata['originalFileName'] as String?;
  String? get generatedFileName =>
      metadata['generatedFileName'] as String? ?? metadata['title'] as String?;
  String? get outputFilePath => metadata['outputFilePath'] as String?;
  int? get fileSizeBytes => (metadata['fileSizeBytes'] as num?)?.toInt();

  String get previewSnippet {
    if (metadata['summary'] != null) {
      final s = metadata['summary'].toString();
      return s.length > 120 ? '${s.substring(0, 117)}...' : s;
    }
    if (metadata['translatedPreview'] != null) {
      return metadata['translatedPreview'].toString();
    }
    if (metadata['markdownPreview'] != null) {
      return metadata['markdownPreview'].toString();
    }
    if (metadata['questionCount'] != null) {
      return 'Generated ${metadata['questionCount']} grounded questions (${metadata['difficulty'] ?? 'Medium'}).';
    }
    if (originalFileName != null && generatedFileName != null) {
      return '$originalFileName → $generatedFileName';
    }
    return 'Operation completed successfully.';
  }

  String get operationLabel {
    if (metadata['toolName'] != null && metadata['toolName'].toString().isNotEmpty) {
      return metadata['toolName'].toString();
    }
    switch (jobType) {
      case 'SUMMARIZATION':
        return 'Summarizer';
      case 'TRANSLATION':
        return 'Translator';
      case 'CONVERSION':
      case 'MARKDOWN_CONVERSION':
        return 'PDF to Markdown';
      case 'QUESTION_GENERATION':
        return 'AI Question Generator';
      case 'PDF_TOOL':
        return 'PDF Tool';
      default:
        return jobType;
    }
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'jobType': jobType,
        'status': status,
        if (documentId != null) 'documentId': documentId,
        'createdAt': createdAt.toIso8601String(),
        'metadata': metadata,
      };

  factory AiHistoryEntry.fromJson(Map<String, dynamic> json) {
    DateTime parsedDate = DateTime.now();
    if (json['createdAt'] != null) {
      parsedDate = DateTime.tryParse(json['createdAt'].toString()) ?? DateTime.now();
    }

    return AiHistoryEntry(
      id: json['id'] as String? ?? '',
      jobType: json['jobType'] as String? ?? 'UNKNOWN',
      status: json['status'] as String? ?? 'COMPLETED',
      documentId: json['documentId'] as String?,
      createdAt: parsedDate,
      metadata: json['metadata'] as Map<String, dynamic>? ?? {},
    );
  }
}

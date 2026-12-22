import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../documents/services/document_api_service.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../models/ai_conversation_model.dart';
import '../models/ai_message_model.dart';
import '../models/assistant_usage_model.dart';
import '../services/ai_api_service.dart';
import '../services/ai_tool_orchestrator.dart';
import '../services/speech_recognition_service.dart';
import '../services/local_ai_conversation_service.dart';
import '../../pdf_intelligence/models/pdf_translation_model.dart';
import '../../pdf_intelligence/services/local_ai_history_service.dart';
import '../../pdf_intelligence/services/translation/translation_model_manager.dart';

enum AiProviderType {
  gemini,
  openai,
  ollama,
}

extension AiProviderTypeExtension on AiProviderType {
  String get displayName {
    switch (this) {
      case AiProviderType.gemini:
        return 'VertexAI';
      case AiProviderType.openai:
        return 'VertexAI';
      case AiProviderType.ollama:
        return 'VertexAI';
    }
  }

  bool get isLocal => false;
}

class AiAssistantProvider extends ChangeNotifier {
  List<AiConversationModel> _conversations = [];
  AiConversationModel? _currentConversation;
  List<AiMessageModel> _messages = [];

  // Attached document metadata (supports single & multiple files for Merge / Image-to-PDF)
  final List<Map<String, dynamic>> _attachedFiles = [];
  String? _attachedDocumentId;
  String? _attachedDocumentTitle;
  bool _attachedDocumentIsLocal = false;
  String? _attachedDocumentLocalPath;
  int? _attachedDocumentSizeBytes;
  String? _attachedDocumentMimeType;

  // Pending tool awaiting missing files or parameters (e.g. page ranges, password)
  DiscoveredToolIntent? _pendingToolIntent;

  // Operation-scoped state management for Compress PDF & Split PDF
  int _operationSeq = 0;
  final Map<String, Map<String, dynamic>> _activeOperations = {};
  final Set<String> _inFlightToolKeys = {};
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _inFlightToolKeys.clear();
    super.dispose();
  }

  String _nextOperationId(String toolId) {
    _operationSeq++;
    return 'op_${toolId}_${DateTime.now().microsecondsSinceEpoch}_$_operationSeq';
  }

  static const Set<String> vertexWorkspaceToolIds = {};

  static const Set<String> _interactiveToolIds = {
    'pdf_merge',
    'pdf_organize',
    'pdf_rotate',
    'pdf_scan_to_pdf',
    'pdf_page_numbers',
    'pdf_watermark',
    'pdf_crop',
    'pdf_edit',
    'pdf_forms',
    'pdf_split_by_size',
    'pdf_split_by_text',
    'pdf_split_in_half',
    'pdf_split_by_bookmarks',
    'pdf_extract_images',
    'pdf_grayscale',
    'pdf_resize',
    'pdf_remove_annotations',
    'pdf_deskew',
    'pdf_flip',
    'pdf_header_footer',
    'pdf_nup',
    'pdf_rename',
    'request_signatures',
    'pdf_sign',
    'pdf_bates_numbering',
    'pdf_create_bookmarks',
    'pdf_edit_metadata',
    'pdf_flatten',
    'pages_to_pdf',
    'ai_question_generator',
    'pdf_summarize',
    'pdf_remove_pages',
    'pdf_extract_pages',
    'pdf_repair',
    'pdf_ocr',
    'pdf_compare',
    'pdf_redact',
    'pdf_alternate_mix',
    'automated_workflows',
    'add-shapes',
    'pdf_add_shapes',
  };

  Map<String, dynamic>? _pendingWorkspaceLaunch;
  Map<String, dynamic>? get pendingWorkspaceLaunch => _pendingWorkspaceLaunch;

  void consumePendingWorkspaceLaunch() {
    _pendingWorkspaceLaunch = null;
  }

  /// Clears pending interactive operations when attachments change.
  /// When [clearPendingIntent] is false, preserves `_pendingToolIntent` so
  /// attaching a file in response to WAITING_FOR_ATTACHMENT can resume it.
  void _invalidatePendingOperations({
    String? reason,
    bool clearPendingIntent = true,
  }) {
    _activeOperations.clear();
    if (clearPendingIntent) {
      _pendingToolIntent = null;
    }
    for (int i = 0; i < _messages.length; i++) {
      final m = _messages[i];
      if (m.status == 'AWAITING_COMPRESS_PARAMS' ||
          m.status == 'AWAITING_COMPRESS_CONFIRMATION' ||
          m.status == 'AWAITING_SPLIT_PARAMS' ||
          m.status == 'AWAITING_TRANSLATE_PARAMS' ||
          m.status == 'AWAITING_TOOL_PARAMS') {
        final tc = m.toolCall;
        final pendingPath = tc?['pendingOutputPath']?.toString();
        if (pendingPath != null) {
          final f = File(pendingPath);
          if (f.existsSync()) {
            try {
              f.deleteSync();
            } catch (_) {}
          }
        }
        _messages[i] = m.copyWith(
          content: reason ?? 'Operation cancelled because the selected document changed.',
          status: 'CANCELLED',
          clearExecutionStage: true,
          clearConvertedFilePath: true,
          toolCall: {
            ...?tc,
            'status': 'CANCELLED',
          },
        );
      }
    }
  }

  bool _isLoading = false;
  bool _isSending = false;
  String? _errorMessage;
  String? _pendingNotice;

  // Phase 2: Usage limits & quota tracking
  AssistantUsageModel? _usage;
  UsageLimitReachedException? _quotaLimitError;

  // VertexAI (Gemini-backed) active provider state
  AiProviderType _selectedProvider = AiProviderType.gemini;
  bool _useStreaming = false;
  bool _isAiOnline = false;

  // Phase 2: Speech Recognition
  final SpeechRecognitionService _speechService = SpeechRecognitionService();
  bool _isListening = false;
  String _selectedLocale = 'en_US';
  int _lastVoiceDurationSeconds = 0;

  // Getters
  List<AiConversationModel> get conversations => _conversations;
  AiConversationModel? get currentConversation => _currentConversation;
  List<AiMessageModel> get messages => _messages;

  String? get attachedDocumentId => _attachedDocumentId;
  String? get attachedDocumentTitle => _attachedFiles.length > 1
      ? '${_attachedFiles.length} files attached (${_attachedFiles.map((f) => f['title']).join(', ')})'
      : _attachedDocumentTitle;
  bool get attachedDocumentIsLocal => _attachedDocumentIsLocal;
  String? get attachedDocumentLocalPath => _attachedDocumentLocalPath;
  int? get attachedDocumentSizeBytes => _attachedDocumentSizeBytes;
  List<Map<String, dynamic>> get attachedFiles => List.unmodifiable(_attachedFiles);
  int get attachedFileCount => _attachedFiles.length;
  List<File> get attachedLocalFiles => _attachedFiles
      .map((f) => f['localPath']?.toString())
      .where((p) => p != null && p.isNotEmpty && File(p).existsSync())
      .map((p) => File(p!))
      .toList();
  bool get hasAttachedDocument =>
      _attachedFiles.isNotEmpty ||
      (_attachedDocumentTitle != null && _attachedDocumentTitle!.isNotEmpty);

  bool get isLoading => _isLoading;
  bool get isSending => _isSending;
  String? get errorMessage => _errorMessage;
  String? get pendingNotice => _pendingNotice;

  AssistantUsageModel? get usage => _usage;
  UsageLimitReachedException? get quotaLimitError => _quotaLimitError;
  bool get isLimitReached =>
      _quotaLimitError != null || (_usage != null && _usage!.messageLimitReached);
  bool get isVoiceLimitReached =>
      _usage != null && _usage!.voiceLimitReached;

  // VertexAI Provider Getters
  AiProviderType get selectedProvider => _selectedProvider;
  String get activeModelName => 'VertexAI';
  bool get isLocalAi => false;
  bool get useStreaming => _useStreaming;
  bool get isAiOnline => _isAiOnline;
  bool get isOllamaOnline => _isAiOnline;
  int get remainingQuota => _usage?.messagesRemaining ?? 20;
  int get dailyMessageLimit => _usage?.dailyMessageLimit ?? 20;

  void setSelectedProvider(AiProviderType provider) {
    // Always keep Gemini-backed VertexAI active; never switch to Qwen/Ollama
    _selectedProvider = provider == AiProviderType.ollama
        ? AiProviderType.gemini
        : provider;
    notifyListeners();
  }

  void setUseStreaming(bool value) {
    _useStreaming = value;
    notifyListeners();
  }

  bool get isListening => _isListening;
  String get selectedLocale => _selectedLocale;
  int get lastVoiceDurationSeconds => _lastVoiceDurationSeconds;

  void clearError() {
    _errorMessage = null;
    notifyListeners();
  }

  void clearPendingNotice() {
    _pendingNotice = null;
    notifyListeners();
  }

  void clearQuotaError() {
    _quotaLimitError = null;
    notifyListeners();
  }

  /// Clears in-memory AI chat conversations, messages, and quota telemetry on logout
  void clear() {
    _conversations = [];
    _currentConversation = null;
    _messages = [];
    _attachedFiles.clear();
    _attachedDocumentId = null;
    _attachedDocumentTitle = null;
    _attachedDocumentIsLocal = false;
    _attachedDocumentLocalPath = null;
    _attachedDocumentSizeBytes = null;
    _attachedDocumentMimeType = null;
    _pendingToolIntent = null;
    _isLoading = false;
    _isSending = false;
    _errorMessage = null;
    _pendingNotice = null;
    _usage = null;
    _quotaLimitError = null;
    _isListening = false;
    _lastVoiceDurationSeconds = 0;
    notifyListeners();
  }

  void setLocale(String locale) {
    _selectedLocale = locale;
    _speechService.setLocale(locale);
    notifyListeners();
  }

  static String _inferMimeType(String titleOrPath) {
    final lower = titleOrPath.toLowerCase();
    if (lower.endsWith('.pdf')) return 'application/pdf';
    if (lower.endsWith('.docx')) {
      return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
    }
    if (lower.endsWith('.doc')) return 'application/msword';
    if (lower.endsWith('.xlsx')) {
      return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
    }
    if (lower.endsWith('.pptx')) {
      return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
    }
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.txt')) return 'text/plain';
    if (lower.endsWith('.md')) return 'text/markdown';
    if (lower.endsWith('.csv')) return 'text/csv';
    if (lower.endsWith('.rtf')) return 'application/rtf';
    if (lower.endsWith('.hwp')) return 'application/x-hwp';
    if (lower.endsWith('.hwpx')) return 'application/hwp+zip';
    if (lower.endsWith('.pages')) return 'application/vnd.apple.pages';
    if (lower.endsWith('.epub')) return 'application/epub+zip';
    return 'application/octet-stream';
  }

  static bool _isMultiFileTool(String toolId) {
    return toolId == 'pdf_merge' ||
        toolId == 'pdf_alternate_mix' ||
        toolId == 'pdf_compare';
  }

  bool get pendingToolRequiresMultipleFiles =>
      _pendingToolIntent != null && _isMultiFileTool(_pendingToolIntent!.toolId);

  /// Validates a candidate attachment map (existence, readability, non-empty size).
  String? validateAttachmentCandidate(Map<String, dynamic> doc) {
    final title = doc['title']?.toString().trim() ?? '';
    if (title.isEmpty) return 'Attachment has no filename.';
    final localPath = (doc['localPath'] ?? doc['storagePath'])?.toString();
    final isLocal = doc['isLocal'] == true || (localPath != null && localPath.isNotEmpty);
    final id = doc['id']?.toString();
    if (isLocal) {
      if (localPath == null || localPath.isEmpty) {
        return 'Local file path is missing for "$title".';
      }
      final file = File(localPath);
      if (!file.existsSync()) {
        return 'File "$title" does not exist on device.';
      }
      final len = file.lengthSync();
      if (len <= 0) {
        return 'File "$title" is empty (0 bytes).';
      }
      if (len > 100 * 1024 * 1024) {
        return 'File "$title" exceeds the 100 MB limit.';
      }
    } else if (id == null || id.isEmpty) {
      return 'Document "$title" has neither a local path nor a cloud ID.';
    }
    return null;
  }

  /// Attaches a document (replaces single attachment unless [append] is true)
  void attachDocument({
    required String title,
    String? id,
    bool isLocal = false,
    String? localPath,
    int? sizeBytes,
    String? mimeType,
    bool append = false,
  }) {
    final resolvedMime = (mimeType != null && mimeType.isNotEmpty)
        ? mimeType
        : _inferMimeType(localPath ?? title);
    final candidate = <String, dynamic>{
      'title': title,
      'id': id,
      'isLocal': isLocal || (localPath != null && localPath.isNotEmpty),
      'localPath': localPath,
      'sizeBytes': sizeBytes ??
          (localPath != null && File(localPath).existsSync()
              ? File(localPath).lengthSync()
              : null),
      'mimeType': resolvedMime,
    };
    final validationError = validateAttachmentCandidate(candidate);
    if (validationError != null) {
      _errorMessage = validationError;
      notifyListeners();
      return;
    }

    if (!append) {
      _attachedFiles.clear();
    }
    _invalidatePendingOperations(clearPendingIntent: false);
    final alreadyExists = _attachedFiles.any(
      (f) =>
          (localPath != null && f['localPath'] == localPath) ||
          (id != null && id.isNotEmpty && f['id'] == id),
    );
    if (!alreadyExists) {
      _attachedFiles.add(candidate);
    }
    _syncPrimaryAttachment();
    notifyListeners();
    if (_pendingToolIntent != null) {
      unawaited(resumePendingToolIfReady());
    }
  }

  /// Attaches multiple documents at once (for Merge PDF / Compare PDF / Alternate & Mix / Images to PDF)
  void attachMultipleDocuments(List<Map<String, dynamic>> docs, {bool replace = true}) {
    final validDocs = <Map<String, dynamic>>[];
    for (final doc in docs) {
      final lp = doc['localPath']?.toString();
      final title = doc['title']?.toString() ?? 'Document';
      final normalized = <String, dynamic>{
        ...doc,
        'isLocal': doc['isLocal'] == true || (lp != null && lp.isNotEmpty),
        'mimeType': (doc['mimeType']?.toString().isNotEmpty == true)
            ? doc['mimeType']
            : _inferMimeType(lp ?? title),
      };
      final err = validateAttachmentCandidate(normalized);
      if (err == null) {
        validDocs.add(normalized);
      } else {
        _errorMessage = err;
      }
    }
    if (validDocs.isEmpty) {
      notifyListeners();
      return;
    }

    if (replace) {
      _attachedFiles.clear();
    }
    _invalidatePendingOperations(clearPendingIntent: false);
    for (final doc in validDocs) {
      final lp = doc['localPath']?.toString();
      final id = doc['id']?.toString();
      final alreadyExists = _attachedFiles.any(
        (f) =>
            (lp != null && f['localPath'] == lp) ||
            (id != null && id.isNotEmpty && f['id'] == id),
      );
      if (!alreadyExists) {
        _attachedFiles.add(doc);
      }
    }
    _syncPrimaryAttachment();
    notifyListeners();
    if (_pendingToolIntent != null) {
      unawaited(resumePendingToolIfReady());
    }
  }

  void _syncPrimaryAttachment() {
    if (_attachedFiles.isEmpty) {
      _attachedDocumentTitle = null;
      _attachedDocumentId = null;
      _attachedDocumentIsLocal = false;
      _attachedDocumentLocalPath = null;
      _attachedDocumentSizeBytes = null;
      _attachedDocumentMimeType = null;
    } else {
      final first = _attachedFiles.first;
      _attachedDocumentTitle = first['title'] as String?;
      _attachedDocumentId = first['id'] as String?;
      _attachedDocumentIsLocal = first['isLocal'] == true;
      _attachedDocumentLocalPath = first['localPath'] as String?;
      _attachedDocumentSizeBytes = first['sizeBytes'] as int?;
      _attachedDocumentMimeType = first['mimeType'] as String?;
    }
  }

  /// Removes all attached documents (or a specific index)
  void detachDocument([int? index]) {
    _invalidatePendingOperations();
    if (index != null && index >= 0 && index < _attachedFiles.length) {
      _attachedFiles.removeAt(index);
    } else {
      _attachedFiles.clear();
    }
    _syncPrimaryAttachment();
    notifyListeners();
  }

  /// Fetches real-time quota, plan usage, and VertexAI status from backend in parallel
  Future<void> loadUsage() async {
    final results = await Future.wait<Object?>([
      AiApiService.getUsage().then<Object?>((v) => v).catchError((e) {
        if (kDebugMode) {
          debugPrint('[AiAssistantProvider] Failed to load usage: $e');
        }
        return null;
      }),
      AiApiService.getStatus().then<Object?>((v) => v).catchError((e) {
        debugPrint('[AI-DIAGNOSTIC] VertexAI status check failed: $e');
        return null;
      }),
    ]);

    final usageModel = results[0] as AssistantUsageModel?;
    if (usageModel != null) {
      _usage = usageModel;
    } else {
      _usage ??= AssistantUsageModel.initialFree();
    }

    final status = results[1] as Map<String, dynamic>?;
    if (status != null) {
      _isAiOnline = status['online'] == true || status['configured'] == true;
    } else {
      _isAiOnline = false;
    }

    notifyListeners();
  }

  /// Persists the active conversation and all its messages locally per user
  /// and refreshes the in-memory `_conversations` list.
  Future<void> _persistCurrentConversation() async {
    if (_messages.isEmpty) return;

    final now = DateTime.now();
    String title = _currentConversation?.title ?? '';
    if (title.isEmpty || title == 'New Conversation') {
      final firstUserMsg = _messages.where((m) => m.isUser).firstOrNull;
      final raw = firstUserMsg?.content.trim() ??
          _attachedDocumentTitle ??
          'VertexAI Chat';
      title = raw.length > 40 ? '${raw.substring(0, 37)}...' : raw;
    }

    final convId = _currentConversation?.id ??
        'local_conv_${now.microsecondsSinceEpoch}';

    final updatedConv = AiConversationModel(
      id: convId,
      title: title,
      documentId: _currentConversation?.documentId ?? _attachedDocumentId,
      documentTitle:
          _currentConversation?.documentTitle ?? _attachedDocumentTitle,
      documentFileName:
          _currentConversation?.documentFileName ?? _attachedDocumentTitle,
      messageCount: _messages.length,
      createdAt: _currentConversation?.createdAt ?? now,
      updatedAt: now,
      messages: List<AiMessageModel>.from(_messages),
    );

    _currentConversation = updatedConv;
    _conversations = [
      updatedConv,
      ..._conversations.where((c) => c.id != updatedConv.id),
    ];
    await LocalAiConversationService.saveConversation(updatedConv);
  }

  /// Loads all past conversations for the user (merges local + remote)
  Future<void> loadConversations() async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final deletedIds = await LocalAiConversationService.getDeletedIds();
    final localConvs = (await LocalAiConversationService.getConversations())
        .where((c) => !deletedIds.contains(c.id))
        .toList();
    List<AiConversationModel> remoteConvs = [];
    String? remoteError;

    try {
      remoteConvs = (await AiApiService.getConversations())
          .where((c) => !deletedIds.contains(c.id))
          .toList();
    } catch (e) {
      remoteError = e.toString().replaceFirst('Exception: ', '');
    }

    final merged = <String, AiConversationModel>{};
    for (final c in localConvs) {
      merged[c.id] = c;
    }
    for (final rc in remoteConvs) {
      final existing = merged[rc.id];
      if (existing == null) {
        merged[rc.id] = rc;
      } else {
        merged[rc.id] = existing.copyWith(
          title: rc.title.isNotEmpty ? rc.title : existing.title,
          messageCount: rc.messageCount > existing.messageCount
              ? rc.messageCount
              : existing.messageCount,
          updatedAt: rc.updatedAt.isAfter(existing.updatedAt)
              ? rc.updatedAt
              : existing.updatedAt,
        );
      }
    }

    final list = merged.values.toList()
      ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    _conversations = list;

    if (list.isEmpty && remoteError != null) {
      _errorMessage = remoteError;
    }

    _isLoading = false;
    notifyListeners();
  }

  /// Selects an existing conversation and loads its message history
  Future<void> selectConversation(String conversationId) async {
    _isLoading = true;
    _errorMessage = null;
    _activeOperations.clear();
    _pendingToolIntent = null;
    _attachedFiles.clear();
    _syncPrimaryAttachment();
    notifyListeners();

    try {
      final localConv =
          await LocalAiConversationService.getConversation(conversationId);
      AiConversationModel? conv;

      if (conversationId.startsWith('local_conv_')) {
        conv = localConv;
      } else {
        try {
          final remoteConv = await AiApiService.getConversation(conversationId);
          if (localConv != null && localConv.messages.isNotEmpty) {
            final mergedMsgs = remoteConv.messages.length >= localConv.messages.length
                ? remoteConv.messages.map((rm) {
                    final match = localConv.messages
                        .where((lm) =>
                            lm.id == rm.id ||
                            (lm.sender == rm.sender && lm.content == rm.content))
                        .firstOrNull;
                    return match ?? rm;
                  }).toList()
                : localConv.messages;
            conv = remoteConv.copyWith(messages: mergedMsgs);
          } else {
            conv = remoteConv;
          }
        } catch (e) {
          if (localConv != null) {
            conv = localConv;
          } else {
            rethrow;
          }
        }
      }

      if (conv == null) {
        throw Exception('Conversation not found.');
      }

      _currentConversation = conv;
      _messages = List.from(conv.messages);

      // Auto-populate attached document if conversation was tied to one
      if (conv.documentId != null && conv.documentId!.isNotEmpty) {
        final title = conv.documentTitle ?? conv.documentFileName ?? 'Document';
        _attachedFiles.add({
          'title': title,
          'id': conv.documentId,
          'isLocal': false,
          'localPath': null,
          'sizeBytes': null,
          'mimeType': _inferMimeType(title),
        });
        _syncPrimaryAttachment();
      } else {
        for (int i = _messages.length - 1; i >= 0; i--) {
          final af = _messages[i].attachedFiles;
          if (af != null && af.isNotEmpty) {
            for (final f in af) {
              _attachedFiles.add(Map<String, dynamic>.from(f));
            }
            _syncPrimaryAttachment();
            break;
          }
        }
      }
    } catch (e) {
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Starts a fresh conversation, optionally pre-binding a document
  Future<void> startNewConversation({
    String? documentId,
    String? documentTitle,
    bool isLocal = false,
    String? localPath,
  }) async {
    _currentConversation = null;
    _messages = [];
    _errorMessage = null;
    _pendingNotice = null;
    _quotaLimitError = null;
    _activeOperations.clear();
    _pendingToolIntent = null;
    _attachedFiles.clear();
    _syncPrimaryAttachment();

    if (documentTitle != null) {
      attachDocument(
        title: documentTitle,
        id: documentId,
        isLocal: isLocal,
        localPath: localPath,
      );
    }

    notifyListeners();
  }

  // ==================== VOICE RECOGNITION ====================

  /// Starts voice recording with explicit permission check
  Future<bool> startVoiceRecording({
    required Function(String words, bool isFinal) onResult,
    Function(String error)? onError,
  }) async {
    if (isVoiceLimitReached) {
      final err = UsageLimitReachedException(
        message: 'Daily voice input limit reached. Upgrade to Pro for 60 minutes/day.',
        limitType: 'VOICE_MINUTES',
        used: _usage?.voiceMinutesUsed ?? 5.0,
        limit: _usage?.dailyVoiceMinutes ?? 5.0,
      );
      _quotaLimitError = err;
      onError?.call(err.message);
      notifyListeners();
      return false;
    }

    final success = await _speechService.startListening(
      onResult: (words, isFinal) {
        onResult(words, isFinal);
      },
      localeId: _selectedLocale,
      onError: (err) {
        _isListening = false;
        notifyListeners();
        onError?.call(err);
      },
      onStatus: (status) {
        if (status == 'notListening' || status == 'done') {
          _isListening = false;
          notifyListeners();
        }
      },
    );

    _isListening = success;
    notifyListeners();
    return success;
  }

  /// Stops voice recording and returns elapsed seconds
  Future<int> stopVoiceRecording() async {
    final seconds = await _speechService.stopListening();
    _lastVoiceDurationSeconds = seconds;
    _isListening = false;
    notifyListeners();
    return seconds;
  }

  /// Cancels voice recording without saving duration
  Future<void> cancelVoiceRecording() async {
    await _speechService.cancelListening();
    _lastVoiceDurationSeconds = 0;
    _isListening = false;
    notifyListeners();
  }

  // ==================== SEND MESSAGE & VERTEXAI (GEMINI) ROUTING ====================

  /// Returns true only when the prompt requires transmitting data to Cloud AI.
  /// Local PDF tools and local follow-up actions do not require Cloud AI consent.
  bool requiresCloudAiConsentForPrompt(String prompt) {
    if (isLocalAi) return false;
    final clean = prompt.trim();
    if (clean.isEmpty) return false;

    final resolvedPending = _resolvePendingToolWithReply(clean);
    if (resolvedPending != null &&
        !AiToolOrchestrator.isCloudAiTool(resolvedPending.toolId)) {
      return false;
    }

    if (_isFollowUpProceedCommand(clean)) {
      final recovered = _recoverPendingToolIntent();
      if (recovered != null &&
          !AiToolOrchestrator.isCloudAiTool(recovered.toolId)) {
        return false;
      }
    }

    if (!_isExploratoryQuestion(clean)) {
      final directIntent = AiToolOrchestrator.detectIntent(clean);
      if (directIntent != null &&
          !AiToolOrchestrator.isCloudAiTool(directIntent.toolId)) {
        return false;
      }
    }

    return true;
  }

  /// Sends a message inside the active conversation via Gemini-backed VertexAI
  Future<void> sendMessage(
    String text, {
    int? voiceDurationSeconds,
    String? inputType,
  }) async {
    final cleanText = text.trim();
    if (cleanText.isEmpty || _isSending) return;

    await _sendVertexAiMessage(
      cleanText,
      voiceDurationSeconds: voiceDurationSeconds,
      inputType: inputType,
    );
  }

  bool _isExploratoryQuestion(String prompt) {
    final lower = prompt.toLowerCase().trim();
    return lower.startsWith('explain') ||
        lower.startsWith('what is') ||
        lower.startsWith('what are') ||
        lower.startsWith('how do i') ||
        lower.startsWith('how can i') ||
        lower.startsWith('how does') ||
        lower.startsWith('how to') ||
        lower.startsWith('tell me about') ||
        lower.startsWith('why ') ||
        lower.startsWith('help') ||
        lower.contains('can you explain') ||
        lower.contains('meaning of') ||
        lower.contains('definition of');
  }

  static final RegExp _followUpProceedRegex = RegExp(
    r'^(proceed|convert|start|do it|process(\s+this|\s+the)?(\s+pdf|\s+file|\s+document)?|run(\s+it|\s+this)?|go|yes|continue|execute|begin|ok|okay|let\x27s go)[.!]?$',
    caseSensitive: false,
  );

  bool _isFollowUpProceedCommand(String text) =>
      _followUpProceedRegex.hasMatch(text.trim());

  /// Resolves all attached documents to readable local [File]s, downloading
  /// cloud documents on demand via the authenticated DocumentApiService.
  Future<List<File>> resolveAttachedFilesForExecution() async {
    final resolved = <File>[];
    for (int i = 0; i < _attachedFiles.length; i++) {
      final entry = _attachedFiles[i];
      final lp = entry['localPath']?.toString();
      if (lp != null && lp.isNotEmpty) {
        final f = File(lp);
        if (f.existsSync() && f.lengthSync() > 0) {
          resolved.add(f);
          continue;
        }
      }
      final docId = entry['id']?.toString();
      if (docId != null && docId.isNotEmpty && entry['isLocal'] != true) {
        try {
          final vaultDir = await LocalPdfService.getLocalVaultDirectory();
          final rawTitle = (entry['title']?.toString() ?? 'document.pdf')
              .replaceAll(RegExp(r'[^\w.\-]+'), '_');
          final cachePath = '${vaultDir.path}/cloud_${docId}_$rawTitle';
          final downloaded = await DocumentApiService.downloadDocumentToFile(
            documentId: docId,
            targetFilePath: cachePath,
          );
          if (downloaded.existsSync() && downloaded.lengthSync() > 0) {
            _attachedFiles[i] = {
              ...entry,
              'localPath': downloaded.path,
              'sizeBytes': downloaded.lengthSync(),
            };
            _syncPrimaryAttachment();
            resolved.add(downloaded);
          }
        } catch (e) {
          _errorMessage = 'Could not download attached cloud document: $e';
        }
      }
    }
    return resolved;
  }

  /// Recovers a pending tool intent from `_pendingToolIntent` or the most recent
  /// `WAITING_FOR_ATTACHMENT` assistant message.
  DiscoveredToolIntent? _recoverPendingToolIntent() {
    if (_pendingToolIntent != null) return _pendingToolIntent;
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      if (m.sender == 'ASSISTANT' &&
          m.status == 'WAITING_FOR_ATTACHMENT' &&
          m.toolCall != null) {
        final toolId = m.toolCall!['toolId']?.toString() ?? '';
        if (toolId.isNotEmpty) {
          return AiToolOrchestrator.intentFromFeatureId(toolId, toolId);
        }
      }
      if (m.sender == 'ASSISTANT' &&
          (m.status == 'COMPLETED' || m.status == 'CANCELLED')) {
        break;
      }
    }
    return null;
  }

  void _markWaitingAttachmentResolved() {
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      if (m.status == 'WAITING_FOR_ATTACHMENT') {
        _messages[i] = m.copyWith(
          status: 'RESOLVED',
          toolCall: {
            ...?m.toolCall,
            'status': 'RESOLVED',
          },
        );
      }
    }
  }

  /// Resumes a pending tool operation once the user attaches the required file(s).
  Future<void> resumePendingToolIfReady() async {
    final pending = _recoverPendingToolIntent();
    if (pending == null || _isSending) return;

    final files = await resolveAttachedFilesForExecution();
    final minRequired = _isMultiFileTool(pending.toolId) ? 2 : 1;
    if (files.length < minRequired) {
      if (files.length == 1 && minRequired == 2) {
        _messages.add(
          AiMessageModel(
            id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
            conversationId: _currentConversation?.id ?? '',
            sender: 'ASSISTANT',
            content:
                '1 file attached ("${files.first.path.split(RegExp(r'[/\\]')).last}"). Please attach 1 more PDF file using the "+" button to continue ${pending.toolName}.',
            status: 'WAITING_FOR_ATTACHMENT',
            modelName: 'VertexAI',
            toolCall: {
              'toolId': pending.toolId,
              'toolName': pending.toolName,
              'label': pending.label,
              'category': pending.category,
              'status': 'WAITING_FOR_ATTACHMENT',
            },
            createdAt: DateTime.now(),
          ),
        );
        notifyListeners();
      }
      return;
    }

    _pendingToolIntent = null;
    _markWaitingAttachmentResolved();
    await _dispatchToolIntentWithFiles(
      pending,
      files,
      convId: _currentConversation?.id,
    );
    notifyListeners();
  }

  /// Dispatches a matched tool intent with validated local files, showing
  /// interactive configuration cards or executing directly.
  Future<bool> _dispatchToolIntentWithFiles(
    DiscoveredToolIntent toolIntent,
    List<File> files, {
    String? convId,
    bool releaseUsageOnFailure = false,
    int voiceSecondsCharged = 0,
  }) async {
    if (_isMultiFileTool(toolIntent.toolId) && files.length < 2) {
      _pendingToolIntent = toolIntent;
      final actionLabel = toolIntent.toolId == 'pdf_alternate_mix'
          ? 'interleave them with Alternate & Mix'
          : toolIntent.toolId == 'pdf_compare'
              ? 'compare them for differences'
              : 'merge them for you';
      _messages.add(
        AiMessageModel(
          id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
          conversationId: convId ?? _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content: files.isEmpty
              ? 'Please attach at least 2 PDF files using the "+" button below so I can $actionLabel.'
              : 'You have 1 file attached. Please attach at least 1 more PDF file using the "+" button below to $actionLabel.',
          status: 'WAITING_FOR_ATTACHMENT',
          modelName: 'VertexAI',
          toolCall: {
            'toolId': toolIntent.toolId,
            'toolName': toolIntent.toolName,
            'label': toolIntent.label,
            'category': toolIntent.category,
            'status': 'WAITING_FOR_ATTACHMENT',
          },
          createdAt: DateTime.now(),
        ),
      );
      return false;
    }

    if (files.isEmpty &&
        toolIntent.toolId == 'txt_to_pdf' &&
        (toolIntent.params['inlineText']?.toString().trim().isNotEmpty ?? false)) {
      final inlineText = toolIntent.params['inlineText'].toString().trim();
      final vaultDir = await LocalPdfService.getLocalVaultDirectory();
      final tmpTxt = File(
        '${vaultDir.path}/text_input_${DateTime.now().millisecondsSinceEpoch}.txt',
      );
      await tmpTxt.writeAsString(inlineText, flush: true);
      await _executeToolInChat(
        toolIntent,
        [tmpTxt],
        releaseUsageOnFailure: releaseUsageOnFailure,
        voiceSecondsCharged: voiceSecondsCharged,
      );
      return true;
    }

    if (files.isEmpty && toolIntent.toolId != 'pdf_scan_to_pdf') {
      _pendingToolIntent = toolIntent;
      _messages.add(
        AiMessageModel(
          id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
          conversationId: convId ?? _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              "I'll be happy to ${toolIntent.toolName.toLowerCase()} for you! Please attach your document using the '+' button below so I can process it.",
          status: 'WAITING_FOR_ATTACHMENT',
          modelName: 'VertexAI',
          toolCall: {
            'toolId': toolIntent.toolId,
            'toolName': toolIntent.toolName,
            'label': toolIntent.label,
            'category': toolIntent.category,
            'status': 'WAITING_FOR_ATTACHMENT',
          },
          createdAt: DateTime.now(),
        ),
      );
      return false;
    }

    if (toolIntent.toolId == 'pdf_compress') {
      final firstFile = files.first;
      final prefillBytes = (toolIntent.params['prefillTargetSizeBytes'] as num?)?.toInt();
      final operationId = _nextOperationId('pdf_compress');
      final msgId = 'msg_${DateTime.now().millisecondsSinceEpoch}_$_operationSeq';
      _activeOperations[operationId] = {
        'toolId': 'pdf_compress',
        'filePath': firstFile.path,
        'messageId': msgId,
      };
      _messages.add(
        AiMessageModel(
          id: msgId,
          conversationId: convId ?? _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              'Choose a target file size for "${firstFile.path.split(RegExp(r'[/\\]')).last}" and tap Compress PDF.',
          status: 'AWAITING_COMPRESS_PARAMS',
          modelName: 'VertexAI',
          toolCall: {
            'operationId': operationId,
            'toolId': 'pdf_compress',
            'toolName': 'Compress PDF',
            'label': 'Compress PDF Document',
            'inputFilePath': firstFile.path,
            'originalSizeBytes': firstFile.lengthSync(),
            'fileName': firstFile.path.split(RegExp(r'[/\\]')).last,
            if (prefillBytes != null) 'prefillTargetSizeBytes': prefillBytes,
            'status': 'AWAITING_COMPRESS_PARAMS',
          },
          createdAt: DateTime.now(),
        ),
      );
      return true;
    }

    if (toolIntent.toolId == 'pdf_split') {
      final firstFile = files.first;
      final prefillRange = toolIntent.params['prefillRange']?.toString();
      final operationId = _nextOperationId('pdf_split');
      final msgId = 'msg_${DateTime.now().millisecondsSinceEpoch}_$_operationSeq';
      _activeOperations[operationId] = {
        'toolId': 'pdf_split',
        'filePath': firstFile.path,
        'messageId': msgId,
      };
      _messages.add(
        AiMessageModel(
          id: msgId,
          conversationId: convId ?? _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              'Select how you want to split "${firstFile.path.split(RegExp(r'[/\\]')).last}" and tap Split PDF.',
          status: 'AWAITING_SPLIT_PARAMS',
          modelName: 'VertexAI',
          toolCall: {
            'operationId': operationId,
            'toolId': 'pdf_split',
            'toolName': 'Split PDF',
            'label': 'Split PDF Document',
            'inputFilePath': firstFile.path,
            'fileName': firstFile.path.split(RegExp(r'[/\\]')).last,
            if (prefillRange != null && prefillRange.isNotEmpty)
              'prefillRange': prefillRange,
            'status': 'AWAITING_SPLIT_PARAMS',
          },
          createdAt: DateTime.now(),
        ),
      );
      return true;
    }

    if (toolIntent.toolId == 'pdf_translate') {
      final firstFile = files.first;
      final operationId = _nextOperationId('pdf_translate');
      final msgId = 'msg_${DateTime.now().millisecondsSinceEpoch}_$_operationSeq';
      _activeOperations[operationId] = {
        'toolId': 'pdf_translate',
        'filePath': firstFile.path,
        'messageId': msgId,
      };
      _messages.add(
        AiMessageModel(
          id: msgId,
          conversationId: convId ?? _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              'Configure translation options for "${firstFile.path.split(RegExp(r'[/\\]')).last}" and confirm.',
          status: 'AWAITING_TRANSLATE_PARAMS',
          modelName: 'VertexAI',
          toolCall: {
            'operationId': operationId,
            'toolId': 'pdf_translate',
            'toolName': 'PDF Translator',
            'label': 'Translate PDF Document',
            'inputFilePath': firstFile.path,
            'fileName': firstFile.path.split(RegExp(r'[/\\]')).last,
            'originalSizeBytes': firstFile.lengthSync(),
            if (toolIntent.params['targetLanguage'] != null)
              'prefillTargetLanguage': toolIntent.params['targetLanguage'],
            if (toolIntent.params['prefillPageRange'] != null)
              'prefillPageRange': toolIntent.params['prefillPageRange'],
            if (toolIntent.params['exportFormat'] != null)
              'prefillExportFormat': toolIntent.params['exportFormat'],
            'status': 'AWAITING_TRANSLATE_PARAMS',
          },
          createdAt: DateTime.now(),
        ),
      );
      return true;
    }

    if (_interactiveToolIds.contains(toolIntent.toolId)) {
      _addInteractiveToolPrompt(
        toolId: toolIntent.toolId,
        toolName: toolIntent.toolName,
        label: toolIntent.label,
        files: files,
        convId: convId,
        prefillParams: toolIntent.params,
      );
      return true;
    }

    if (toolIntent.toolId == 'pdf_protect' &&
        (toolIntent.params['password'] == null ||
            toolIntent.params['password'].toString().trim().isEmpty)) {
      _pendingToolIntent = toolIntent;
      _messages.add(
        AiMessageModel(
          id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
          conversationId: convId ?? _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              'Please enter the password you want to use to encrypt "${attachedDocumentTitle ?? 'your PDF'}".',
          modelName: 'VertexAI',
          createdAt: DateTime.now(),
        ),
      );
      return false;
    }

    await _executeToolInChat(
      toolIntent,
      files,
      releaseUsageOnFailure: releaseUsageOnFailure,
      voiceSecondsCharged: voiceSecondsCharged,
    );
    return true;
  }

  /// Resolves a pending parameter prompt (e.g. PDF password) or follow-up proceed command.
  /// Note: Compress PDF and Split PDF always use their interactive configuration cards.
  DiscoveredToolIntent? _resolvePendingToolWithReply(String reply) {
    final pending = _pendingToolIntent;
    if (pending == null) return null;

    if (pending.toolId == 'pdf_protect' || pending.toolId == 'pdf_unlock') {
      if (!reply.contains(' ') && reply.length >= 2) {
        return DiscoveredToolIntent(
          toolId: pending.toolId,
          toolName: pending.toolName,
          label: pending.label,
          category: pending.category,
          params: {'password': reply.trim()},
          targetFormat: pending.targetFormat,
          acknowledgment: pending.acknowledgment,
        );
      }
    }

    return null;
  }

  /// Sends a message via Gemini-backed /api/assistant/chat and orchestrates document tools
  Future<void> _sendVertexAiMessage(
    String cleanText, {
    int? voiceDurationSeconds,
    String? inputType,
  }) async {
    // Check client-side quota guard
    if (_usage != null && _usage!.messageLimitReached) {
      _quotaLimitError = UsageLimitReachedException(
        message:
            'Daily AI message quota exceeded (${_usage!.messagesUsed}/${_usage!.dailyMessageLimit}). Upgrade to Pro for 200 messages/day.',
        limitType: 'MESSAGES',
        used: _usage!.messagesUsed,
        limit: _usage!.dailyMessageLimit,
        resetAt: _usage!.resetAt,
        upgradeAvailable: _usage!.upgradeAvailable,
      );
      notifyListeners();
      return;
    }

    _isSending = true;
    _errorMessage = null;
    _pendingNotice = null;
    _quotaLimitError = null;

    final attachedSnapshot = _attachedFiles.isNotEmpty
        ? _attachedFiles.map((f) => Map<String, dynamic>.from(f)).toList()
        : (hasAttachedDocument
            ? [
                {
                  'title': attachedDocumentTitle ?? 'Document',
                  'sizeBytes': _attachedDocumentSizeBytes,
                  'mimeType': _attachedDocumentMimeType,
                  'localPath': _attachedDocumentLocalPath,
                }
              ]
            : null);

    final userMsg = AiMessageModel(
      id: 'local_${DateTime.now().millisecondsSinceEpoch}',
      conversationId: _currentConversation?.id ?? '',
      sender: 'USER',
      content: cleanText,
      attachedFiles: attachedSnapshot,
      createdAt: DateTime.now(),
    );
    _messages.add(userMsg);
    notifyListeners();

    // 1. Check if user is answering a pending parameter question (e.g. password)
    // or issuing a follow-up proceed command ("Convert", "Proceed", "Start", "Do it", "Process this PDF").
    final resolvedPending = _resolvePendingToolWithReply(cleanText);
    if (resolvedPending != null) {
      final resolvedFiles = await resolveAttachedFilesForExecution();
      if (resolvedFiles.isNotEmpty) {
        _pendingToolIntent = null;
        _markWaitingAttachmentResolved();
        await _dispatchToolIntentWithFiles(resolvedPending, resolvedFiles);
        _isSending = false;
        notifyListeners();
        return;
      }
    }

    if (_isFollowUpProceedCommand(cleanText)) {
      final recovered = _recoverPendingToolIntent();
      if (recovered != null) {
        final resolvedFiles = await resolveAttachedFilesForExecution();
        _pendingToolIntent = null;
        if (resolvedFiles.isNotEmpty) {
          _markWaitingAttachmentResolved();
        }
        await _dispatchToolIntentWithFiles(recovered, resolvedFiles);
        _isSending = false;
        notifyListeners();
        return;
      }
    }
    _pendingToolIntent = null;

    // Fast path: dispatch deterministic local PDF tools immediately without
    // waiting on a Gemini LLM round-trip or triggering Cloud AI transmission.
    if (!_isExploratoryQuestion(cleanText)) {
      final localToolIntent = AiToolOrchestrator.detectIntent(cleanText);
      if (localToolIntent != null &&
          localToolIntent.toolId == 'ai_document_history') {
        _pendingWorkspaceLaunch = {
          'toolId': localToolIntent.toolId,
        };
        _messages.add(
          AiMessageModel(
            id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
            conversationId: _currentConversation?.id ?? '',
            sender: 'ASSISTANT',
            content:
                'Opening AI Document History so you can view, search, preview, download, and share your processed documents.',
            status: 'COMPLETED',
            modelName: 'VertexAI',
            navigationRoute: '/ai/document-history',
            createdAt: DateTime.now(),
          ),
        );
        await _persistCurrentConversation();
        _isSending = false;
        notifyListeners();
        return;
      }
      if (localToolIntent != null &&
          !AiToolOrchestrator.isCloudAiTool(localToolIntent.toolId)) {
        try {
          final files = await resolveAttachedFilesForExecution();
          await _dispatchToolIntentWithFiles(
            localToolIntent,
            files,
            convId: _currentConversation?.id,
          );
        } finally {
          await _persistCurrentConversation();
          _isSending = false;
          notifyListeners();
        }
        return;
      }
    }

    final int usedVoiceSeconds = voiceDurationSeconds ?? _lastVoiceDurationSeconds;
    bool usageChargedForThisTurn = false;

    try {
      // Prepare document context if attached
      Map<String, dynamic>? docContext;
      if (hasAttachedDocument) {
        docContext = {
          if (_attachedDocumentId != null && _attachedDocumentId!.isNotEmpty)
            'id': _attachedDocumentId,
          if (attachedDocumentTitle != null)
            'fileName': attachedDocumentTitle,
          if (_attachedDocumentMimeType != null)
            'mimeType': _attachedDocumentMimeType,
          if (_attachedDocumentSizeBytes != null)
            'sizeBytes': _attachedDocumentSizeBytes,
        };
        if (docContext.isEmpty) {
          docContext = null;
        }
      }

      // 2. Call Gemini-backed /api/assistant/chat for real NLU & response
      final data = await AiApiService.sendAssistantChat(
        message: cleanText,
        conversationId: _currentConversation?.id,
        documentContext: docContext,
        voiceDurationSeconds: usedVoiceSeconds,
        inputType: inputType ??
            (usedVoiceSeconds > 0
                ? 'voice'
                : 'text'),
        language: _selectedLocale,
      );

      usageChargedForThisTurn = true;
      _lastVoiceDurationSeconds = 0;
      _isAiOnline = true;

      // Extract conversation ID if newly assigned
      final convId = data['conversationId'] as String?;
      if (_currentConversation == null && convId != null) {
        _currentConversation = AiConversationModel(
          id: convId,
          title: cleanText.length > 40
              ? '${cleanText.substring(0, 37)}...'
              : cleanText,
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
      }

      // Extract updated usage directly from authoritative backend response
      if (data['usage'] is Map<String, dynamic>) {
        final usageMap = data['usage'] as Map<String, dynamic>;
        _usage = AssistantUsageModel.fromJson(usageMap);
      } else if (_usage != null) {
        _usage = AssistantUsageModel(
          plan: _usage!.plan,
          tierName: _usage!.tierName,
          date: _usage!.date,
          messagesUsed: _usage!.messagesUsed + 1,
          messagesRemaining: (_usage!.messagesRemaining - 1).clamp(0, 9999),
          dailyMessageLimit: _usage!.dailyMessageLimit,
          messageLimitReached: _usage!.messagesRemaining - 1 <= 0,
          voiceMinutesUsed: _usage!.voiceMinutesUsed,
          voiceMinutesRemaining: _usage!.voiceMinutesRemaining,
          dailyVoiceMinutes: _usage!.dailyVoiceMinutes,
          voiceLimitReached: _usage!.voiceLimitReached,
          recommendationsUsed: _usage!.recommendationsUsed + 1,
          dailyRecommendations: _usage!.dailyRecommendations,
          summariesUsed: _usage!.summariesUsed,
          dailySummaries: _usage!.dailySummaries,
          workflowsUsed: _usage!.workflowsUsed,
          dailyWorkflows: _usage!.dailyWorkflows,
          resetAt: _usage!.resetAt,
          upgradeAvailable: _usage!.upgradeAvailable,
        );
      }

      // Extract Gemini's genuine response
      String assistantContent = '';
      if (data['explanation'] is String &&
          (data['explanation'] as String).trim().isNotEmpty) {
        assistantContent = (data['explanation'] as String).trim();
      } else if (data['content'] is String &&
          (data['content'] as String).trim().isNotEmpty) {
        assistantContent = (data['content'] as String).trim();
      } else if (data['reply'] is String &&
          (data['reply'] as String).trim().isNotEmpty) {
        assistantContent = (data['reply'] as String).trim();
      } else if (data['message'] is String &&
          (data['message'] as String).trim().isNotEmpty &&
          (data['message'] as String).trim() != cleanText) {
        assistantContent = (data['message'] as String).trim();
      } else {
        assistantContent =
            'I received your request. How can I assist you with your documents?';
      }

      // 3. Identify conversion / PDF tool intent via prompt + Gemini recommendation
      DiscoveredToolIntent? toolIntent = AiToolOrchestrator.detectIntent(cleanText);
      if (toolIntent == null && !_isExploratoryQuestion(cleanText)) {
        final recFeature = data['recommendedFeature'];
        final featureId = recFeature is Map<String, dynamic>
            ? recFeature['id']?.toString()
            : null;
        if (featureId != null && featureId.isNotEmpty) {
          toolIntent = AiToolOrchestrator.intentFromFeatureId(featureId, cleanText);
        }
      }

      if (toolIntent != null) {
        final files = await resolveAttachedFilesForExecution();
        final isInteractiveOrPrompt = toolIntent.toolId == 'pdf_compress' ||
            toolIntent.toolId == 'pdf_split' ||
            toolIntent.toolId == 'pdf_translate' ||
            _interactiveToolIds.contains(toolIntent.toolId);
        if (isInteractiveOrPrompt && usageChargedForThisTurn) {
          await _releaseFailedOrCancelledUsage(voiceSeconds: usedVoiceSeconds);
        }
        await _dispatchToolIntentWithFiles(
          toolIntent,
          files,
          convId: convId,
          releaseUsageOnFailure: !isInteractiveOrPrompt && usageChargedForThisTurn,
          voiceSecondsCharged: usedVoiceSeconds,
        );
        return;
      }

      // 4. Normal Gemini conversational response
      final assistantMsg = AiMessageModel(
        id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
        conversationId: convId ?? _currentConversation?.id ?? '',
        sender: 'ASSISTANT',
        content: assistantContent,
        modelName: 'VertexAI',
        recommendation: data['recommendedFeature'] as Map<String, dynamic>?,
        navigationRoute: data['navigationRoute'] as String?,
        workflowSteps: (data['workflowSteps'] as List<dynamic>?)
            ?.whereType<Map<String, dynamic>>()
            .toList(),
        clarificationQuestions: (data['clarificationQuestions'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList(),
        createdAt: DateTime.now(),
      );

      _messages.add(assistantMsg);
    } on UsageLimitReachedException catch (e) {
      _quotaLimitError = e;
      _lastVoiceDurationSeconds = 0;

      _messages.add(
        AiMessageModel(
          id: 'quota_reached_${DateTime.now().millisecondsSinceEpoch}',
          conversationId: _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              '⚠️ ${e.message}\n\nYou can upgrade to Vertex Pro to unlock higher limits, voice recognition up to 60 minutes/day, and unlimited history.',
          navigationRoute: '/subscription/upgrade',
          createdAt: DateTime.now(),
        ),
      );
    } catch (e) {
      _lastVoiceDurationSeconds = 0;
      _isAiOnline = false;
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
    } finally {
      await _persistCurrentConversation();
      _isSending = false;
      notifyListeners();
    }
  }

  Future<void> _releaseFailedOrCancelledUsage({
    int voiceSeconds = 0,
  }) async {
    final released = await AiApiService.releaseUsage(
      messages: 1,
      voiceSeconds: voiceSeconds,
    );
    if (released != null) {
      _usage = released;
    } else if (_usage != null) {
      final nextUsed = (_usage!.messagesUsed - 1).clamp(0, _usage!.dailyMessageLimit);
      final nextRemaining = (_usage!.messagesRemaining + 1).clamp(0, _usage!.dailyMessageLimit);
      _usage = AssistantUsageModel(
        plan: _usage!.plan,
        tierName: _usage!.tierName,
        date: _usage!.date,
        messagesUsed: nextUsed,
        messagesRemaining: nextRemaining,
        dailyMessageLimit: _usage!.dailyMessageLimit,
        messageLimitReached: nextRemaining <= 0,
        voiceMinutesUsed: _usage!.voiceMinutesUsed,
        voiceMinutesRemaining: _usage!.voiceMinutesRemaining,
        dailyVoiceMinutes: _usage!.dailyVoiceMinutes,
        voiceLimitReached: _usage!.voiceLimitReached,
        recommendationsUsed: _usage!.recommendationsUsed,
        dailyRecommendations: _usage!.dailyRecommendations,
        summariesUsed: _usage!.summariesUsed,
        dailySummaries: _usage!.dailySummaries,
        workflowsUsed: _usage!.workflowsUsed,
        dailyWorkflows: _usage!.dailyWorkflows,
        resetAt: _usage!.resetAt,
        upgradeAvailable: _usage!.upgradeAvailable,
      );
    }
    notifyListeners();
  }

  /// Executes a matched tool with live stage progress and outputs a real file card
  Future<void> _executeToolInChat(
    DiscoveredToolIntent toolIntent,
    List<File> files, {
    bool releaseUsageOnFailure = false,
    int voiceSecondsCharged = 0,
    String? existingMessageId,
  }) async {
    final inputFile = files.first;
    final additionalFiles = files.length > 1 ? files.sublist(1) : const <File>[];
    final dedupKey = '${toolIntent.toolId}::${inputFile.path}::${existingMessageId ?? ''}';
    if (_inFlightToolKeys.contains(dedupKey)) {
      return;
    }
    _inFlightToolKeys.add(dedupKey);
    final assistantMsgId =
        existingMessageId ?? 'msg_${DateTime.now().millisecondsSinceEpoch}';

    final initialToolCall = <String, dynamic>{
      'toolId': toolIntent.toolId,
      'toolName': toolIntent.toolName,
      'label': toolIntent.label,
      'category': toolIntent.category,
      'params': toolIntent.params,
      'inputFilePath': inputFile.path,
      'additionalFilePaths': additionalFiles.map((f) => f.path).toList(),
      'status': 'PROCESSING',
    };

    if (existingMessageId != null) {
      final existingIdx = _messages.indexWhere((m) => m.id == existingMessageId);
      if (existingIdx != -1) {
        _messages[existingIdx] = _messages[existingIdx].copyWith(
          content: toolIntent.acknowledgment,
          status: 'PROCESSING',
          executionStage: 'Preparing input file',
          clearConvertedFilePath: true,
          toolCall: initialToolCall,
        );
      }
    } else {
      _messages.add(
        AiMessageModel(
          id: assistantMsgId,
          conversationId: _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content: toolIntent.acknowledgment,
          status: 'PROCESSING',
          executionStage: 'Preparing input file',
          modelName: 'VertexAI',
          toolCall: initialToolCall,
          createdAt: DateTime.now(),
        ),
      );
    }
    notifyListeners();

    try {
      final execResult = await AiToolOrchestrator.executeTool(
        toolId: toolIntent.toolId,
        inputFile: inputFile,
        additionalFiles: additionalFiles,
        params: toolIntent.params,
        onStageChange: (stage) {
          final idx = _messages.indexWhere((m) => m.id == assistantMsgId);
          if (idx != -1 && _messages[idx].executionStage != stage) {
            _messages[idx] = _messages[idx].copyWith(executionStage: stage);
            notifyListeners();
          }
        },
      );

      final idx = _messages.indexWhere((m) => m.id == assistantMsgId);
      if (idx != -1) {
        // Verify output files actually exist on disk before reporting completion
        bool outputVerified = execResult.success &&
            execResult.outputFilePath != null &&
            File(execResult.outputFilePath!).existsSync() &&
            File(execResult.outputFilePath!).lengthSync() > 0;

        const multiFileToolIds = {
          'pdf_split',
          'pdf_split_by_size',
          'pdf_split_by_text',
          'pdf_split_in_half',
          'pdf_split_by_bookmarks',
          'pdf_extract_images',
        };
        if (outputVerified && multiFileToolIds.contains(execResult.toolId)) {
          final genFiles = execResult.generatedFiles;
          if (genFiles == null || genFiles.isEmpty) {
            outputVerified = false;
          } else {
            for (final gf in genFiles) {
              final p = gf['path']?.toString() ?? '';
              if (p.isEmpty || !File(p).existsSync() || File(p).lengthSync() <= 0) {
                outputVerified = false;
                break;
              }
            }
          }
        }

        if (execResult.toolId == 'pdf_compress' &&
            execResult.success &&
            outputVerified &&
            !execResult.targetMet &&
            toolIntent.params['acceptSmallest'] != true) {
          final explanation = execResult.targetExplanation ??
              'The requested target size could not be reached without destroying readability.';
          final opId = _nextOperationId('pdf_compress');
          _activeOperations[opId] = {
            'toolId': 'pdf_compress',
            'filePath': inputFile.path,
            'messageId': assistantMsgId,
          };
          _messages[idx] = _messages[idx].copyWith(
            content: explanation,
            status: 'AWAITING_COMPRESS_CONFIRMATION',
            clearExecutionStage: true,
            clearConvertedFilePath: true,
            toolCall: {
              ...initialToolCall,
              'operationId': opId,
              'status': 'AWAITING_COMPRESS_CONFIRMATION',
              'pendingOutputPath': execResult.outputFilePath,
              'pendingOutputName': execResult.outputFileName,
              'originalSize': execResult.originalFileSize ?? inputFile.lengthSync(),
              if (execResult.requestedTargetSizeBytes != null)
                'requestedSize': execResult.requestedTargetSizeBytes,
              'outputSize': execResult.outputFileSize,
              'reductionPercentage': execResult.reductionPercentage,
              'targetExplanation': explanation,
            },
          );
        } else if (execResult.success && outputVerified) {
          final inName = inputFile.path.split(Platform.pathSeparator).last;
          final sanitizedParams = Map<String, dynamic>.from(toolIntent.params)
            ..remove('password')
            ..remove('confirmPassword');
          _messages[idx] = _messages[idx].copyWith(
            content:
                '🎉 ${execResult.completionMessage}\n\nProcessed "$inName" with ${execResult.toolName}.',
            status: 'COMPLETED',
            clearExecutionStage: true,
            convertedFilePath: execResult.outputFilePath,
            fileSizeBytes: execResult.outputFileSize,
            fileMimeType: execResult.outputMimeType,
            toolCall: {
              'toolId': execResult.toolId,
              'toolName': execResult.toolName,
              'originalSize':
                  execResult.originalFileSize ?? inputFile.lengthSync(),
              'outputSize': execResult.outputFileSize,
              if (execResult.requestedTargetSizeBytes != null)
                'requestedSize': execResult.requestedTargetSizeBytes,
              if (execResult.generatedFiles != null)
                'generatedFiles': execResult.generatedFiles,
              if (execResult.textContent != null)
                'textContent': execResult.textContent,
              if (execResult.detectedSourceLanguage != null)
                'detectedSourceLanguage': execResult.detectedSourceLanguage,
              if (execResult.stepResults != null)
                'stepResults': execResult.stepResults,
              if (execResult.zipFilePath != null)
                'zipFilePath': execResult.zipFilePath,
              if (execResult.extraData != null)
                'extraData': execResult.extraData,
              'inputFilePath': inputFile.path,
              'params': sanitizedParams,
              'reductionPercentage': execResult.reductionPercentage,
              'status': 'COMPLETED',
            },
          );
          if (execResult.toolId == 'pdf_reader' && execResult.outputFilePath != null) {
            _pendingWorkspaceLaunch = {
              'toolId': 'pdf_reader',
              'filePath': execResult.outputFilePath,
              'fileName': execResult.outputFileName,
            };
          }
          if (execResult.outputFilePath != null) {
            unawaited(
              LocalAiHistoryService.recordOperation(
                toolId: execResult.toolId,
                toolName: execResult.toolName,
                originalFileName: inName,
                generatedFileName: execResult.outputFileName ??
                    execResult.outputFilePath!.split(RegExp(r'[/\\]')).last,
                outputFilePath: execResult.outputFilePath!,
                fileSizeBytes: execResult.outputFileSize ?? 0,
                textPreview: execResult.textContent ?? execResult.completionMessage,
                storageTarget: 'Local Vault',
              ),
            );
          }
          const skipAutoAttach = {
            'pdf_merge',
            'pdf_split',
            'pdf_compress',
            'pdf_split_by_size',
            'pdf_split_by_text',
            'pdf_split_in_half',
            'pdf_split_by_bookmarks',
            'pdf_extract_images',
            'pdf_grayscale',
            'pdf_resize',
            'pdf_remove_annotations',
            'pdf_deskew',
            'pdf_summarize',
            'pdf_translate',
            'pdf_alternate_mix',
            'automated_workflows',
            'pdf_remove_pages',
            'pdf_extract_pages',
            'pdf_repair',
            'pdf_ocr',
          };
          if (execResult.outputFilePath != null &&
              !skipAutoAttach.contains(execResult.toolId)) {
            attachDocument(
              title: execResult.outputFileName ?? 'Converted Document',
              isLocal: true,
              localPath: execResult.outputFilePath,
              sizeBytes: execResult.outputFileSize,
              mimeType: execResult.outputMimeType,
            );
          }
        } else {
          final errMsg = !execResult.success
              ? (execResult.errorMessage ?? 'Operation failed.')
              : 'Output file verification failed. No valid output file was generated.';
          _messages[idx] = _messages[idx].copyWith(
            content: '❌ $errMsg',
            status: 'FAILED',
            clearExecutionStage: true,
            clearConvertedFilePath: true,
            toolCall: {
              ...initialToolCall,
              'status': 'FAILED',
              'errorMessage': errMsg,
              if (execResult.stepResults != null)
                'stepResults': execResult.stepResults,
            },
          );
          if (releaseUsageOnFailure) {
            await _releaseFailedOrCancelledUsage(
              voiceSeconds: voiceSecondsCharged,
            );
          }
        }
      }
    } catch (e) {
      final errMsg = e.toString().replaceFirst('Exception: ', '');
      final idx = _messages.indexWhere((m) => m.id == assistantMsgId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(
          content: '❌ Tool execution error: $errMsg',
          status: 'FAILED',
          clearExecutionStage: true,
          clearConvertedFilePath: true,
          toolCall: {
            ...initialToolCall,
            'status': 'FAILED',
            'errorMessage': errMsg,
          },
        );
      }
      if (releaseUsageOnFailure) {
        await _releaseFailedOrCancelledUsage(
          voiceSeconds: voiceSecondsCharged,
        );
      }
    } finally {
      _inFlightToolKeys.remove(dedupKey);
      await _persistCurrentConversation();
    }
  }

  /// Retries a failed tool execution message in-place without counting extra usage.
  Future<void> retryToolExecution(AiMessageModel failedMessage) async {
    if (_isSending) return;
    final toolCall = failedMessage.toolCall;
    if (toolCall == null) return;

    final toolId = toolCall['toolId']?.toString() ?? '';
    if (toolId.isEmpty) return;

    final inputPath = toolCall['inputFilePath']?.toString() ?? _attachedDocumentLocalPath;
    if (inputPath == null || inputPath.isEmpty || !File(inputPath).existsSync()) {
      final idx = _messages.indexWhere((m) => m.id == failedMessage.id);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(
          content: '❌ Input file is no longer available. Please attach the file again.',
          status: 'FAILED',
          clearExecutionStage: true,
        );
        notifyListeners();
      }
      return;
    }

    // Never reuse stale parameters for Compress PDF or Split PDF on retry; open a fresh configuration card
    if (toolId == 'pdf_compress' || toolId == 'pdf_split') {
      await executeConversion(toolId: toolId, file: File(inputPath));
      return;
    }

    final paramsRaw = toolCall['params'];
    final params = paramsRaw is Map<String, dynamic>
        ? paramsRaw
        : (paramsRaw is Map
            ? Map<String, dynamic>.from(paramsRaw)
            : const <String, dynamic>{});

    if (toolId == 'add-shapes' || toolId == 'pdf_add_shapes') {
      _addInteractiveToolPrompt(
        toolId: 'add-shapes',
        toolName: 'Add Shapes',
        label: 'Add Vector Shapes to PDF',
        files: [File(inputPath)],
        prefillParams: params,
      );
      notifyListeners();
      return;
    }

    final files = <File>[File(inputPath)];
    final extraPaths = toolCall['additionalFilePaths'];
    if (extraPaths is List) {
      for (final p in extraPaths) {
        final f = File(p.toString());
        if (f.existsSync()) files.add(f);
      }
    }

    final intent = DiscoveredToolIntent(
      toolId: toolId,
      toolName: toolCall['toolName']?.toString() ?? toolId,
      label: toolCall['label']?.toString() ?? toolId,
      category: toolCall['category']?.toString() ?? 'pdf',
      params: params,
      acknowledgment: 'Retrying ${toolCall['toolName'] ?? toolId}...',
    );

    _isSending = true;
    notifyListeners();
    try {
      await _executeToolInChat(
        intent,
        files,
        existingMessageId: failedMessage.id,
      );
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  /// Starts PDF compression from the interactive CompressPromptCard.
  Future<void> startCompressionFromCard({
    required String messageId,
    required String filePath,
    required String preset,
    int? targetSizeBytes,
    String? operationId,
  }) async {
    if (_isSending) return;
    final msgIdx = _messages.indexWhere((m) => m.id == messageId);
    if (msgIdx == -1 || _messages[msgIdx].status != 'AWAITING_COMPRESS_PARAMS') {
      return;
    }

    final expectedOpId = _messages[msgIdx].toolCall?['operationId']?.toString();
    final resolvedOpId = operationId ?? expectedOpId;
    if (expectedOpId != null &&
        (resolvedOpId != expectedOpId || !_activeOperations.containsKey(expectedOpId))) {
      return;
    }
    final activeOp = expectedOpId != null ? _activeOperations[expectedOpId] : null;
    if (activeOp != null && activeOp['filePath'] != filePath) {
      return;
    }

    final file = File(filePath);
    if (!file.existsSync()) return;

    if (targetSizeBytes == null ||
        targetSizeBytes <= 0 ||
        targetSizeBytes >= file.lengthSync()) {
      return;
    }

    if (expectedOpId != null) {
      _activeOperations.remove(expectedOpId);
    }

    final intent = DiscoveredToolIntent(
      toolId: 'pdf_compress',
      toolName: 'Compress PDF',
      label: 'Compress PDF Document',
      category: 'optimize',
      params: {
        'confirmed': true,
        'operationId': expectedOpId ?? messageId,
        'level': preset,
        'targetSizeBytes': targetSizeBytes,
      },
      targetFormat: 'pdf',
      acknowledgment: 'Compressing your PDF document...',
    );

    _isSending = true;
    _pendingToolIntent = null;
    notifyListeners();
    try {
      await _executeToolInChat(
        intent,
        [file],
        existingMessageId: messageId,
      );
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  /// Starts PDF splitting from the interactive SplitPromptCard.
  Future<void> startSplitFromCard({
    required String messageId,
    required String filePath,
    required String splitMode,
    required String rangeString,
    required List<int> selectedPages,
    String? operationId,
  }) async {
    if (_isSending) return;
    final msgIdx = _messages.indexWhere((m) => m.id == messageId);
    if (msgIdx == -1 || _messages[msgIdx].status != 'AWAITING_SPLIT_PARAMS') {
      return;
    }

    final expectedOpId = _messages[msgIdx].toolCall?['operationId']?.toString();
    final resolvedOpId = operationId ?? expectedOpId;
    if (expectedOpId != null &&
        (resolvedOpId != expectedOpId || !_activeOperations.containsKey(expectedOpId))) {
      return;
    }
    final activeOp = expectedOpId != null ? _activeOperations[expectedOpId] : null;
    if (activeOp != null && activeOp['filePath'] != filePath) {
      return;
    }

    final file = File(filePath);
    if (!file.existsSync()) return;

    if ((splitMode == 'by_range' || splitMode == 'custom_ranges') &&
        rangeString.trim().isEmpty &&
        selectedPages.isEmpty) {
      return;
    }

    if (expectedOpId != null) {
      _activeOperations.remove(expectedOpId);
    }

    final intent = DiscoveredToolIntent(
      toolId: 'pdf_split',
      toolName: 'Split PDF',
      label: 'Split PDF Document',
      category: 'organize',
      params: {
        'confirmed': true,
        'operationId': expectedOpId ?? messageId,
        'splitMode': splitMode,
        'rangeString': rangeString,
        'selectedPages': selectedPages,
      },
      targetFormat: 'pdf',
      acknowledgment: 'Splitting your PDF document...',
    );

    _isSending = true;
    _pendingToolIntent = null;
    notifyListeners();
    try {
      await _executeToolInChat(
        intent,
        [file],
        existingMessageId: messageId,
      );
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  void _addInteractiveToolPrompt({
    required String toolId,
    required String toolName,
    required String label,
    required List<File> files,
    String? convId,
    Map<String, dynamic> prefillParams = const {},
  }) {
    final firstFile = files.isNotEmpty ? files.first : null;
    final firstPath = firstFile?.path ?? '';
    final firstName = firstFile != null
        ? firstPath.split(RegExp(r'[/\\]')).last
        : 'New Scan';
    final firstSize = firstFile != null && firstFile.existsSync()
        ? firstFile.lengthSync()
        : 0;
    final operationId = _nextOperationId(toolId);
    final msgId = 'msg_${DateTime.now().millisecondsSinceEpoch}_$_operationSeq';
    _activeOperations[operationId] = {
      'toolId': toolId,
      'filePath': firstPath,
      'messageId': msgId,
    };
    _messages.add(
      AiMessageModel(
        id: msgId,
        conversationId: convId ?? _currentConversation?.id ?? '',
        sender: 'ASSISTANT',
        content: firstFile != null
            ? 'Configure options for $toolName on "$firstName" and confirm.'
            : 'Capture or select pages for $toolName and tap Generate PDF.',
        status: 'AWAITING_TOOL_PARAMS',
        modelName: 'VertexAI',
        toolCall: {
          'operationId': operationId,
          'toolId': toolId,
          'toolName': toolName,
          'label': label,
          'inputFilePath': firstPath,
          'inputFilePaths': files.map((f) => f.path).toList(),
          'fileName': firstName,
          'originalSizeBytes': firstSize,
          if (prefillParams.isNotEmpty) 'prefillParams': prefillParams,
          'status': 'AWAITING_TOOL_PARAMS',
        },
        createdAt: DateTime.now(),
      ),
    );
    if (vertexWorkspaceToolIds.contains(toolId) && firstFile != null) {
      _pendingWorkspaceLaunch = {
        'operationId': operationId,
        'messageId': msgId,
        'toolId': toolId,
        'toolName': toolName,
        'label': label,
        'inputFilePath': firstPath,
        'fileName': firstName,
        'originalSizeBytes': firstSize,
        'prefillParams': prefillParams,
      };
    }
  }

  /// Requests reopening a VertexAI workspace tool screen from an existing chat message.
  void requestWorkspaceLaunchFromMessage(AiMessageModel message) {
    final tc = message.toolCall;
    if (tc == null) return;
    final toolId = tc['toolId']?.toString() ?? '';
    if (!vertexWorkspaceToolIds.contains(toolId)) return;
    _pendingWorkspaceLaunch = {
      'operationId': tc['operationId']?.toString() ?? _nextOperationId(toolId),
      'messageId': message.id,
      'toolId': toolId,
      'toolName': tc['toolName']?.toString() ?? toolId,
      'label': tc['label']?.toString() ?? toolId,
      'inputFilePath': tc['inputFilePath']?.toString() ?? _attachedDocumentLocalPath ?? '',
      'fileName': tc['fileName']?.toString() ?? _attachedDocumentTitle ?? 'Document.pdf',
      'originalSizeBytes': tc['originalSizeBytes'] ?? _attachedDocumentSizeBytes ?? 0,
      'prefillParams': tc['prefillParams'] is Map
          ? Map<String, dynamic>.from(tc['prefillParams'] as Map)
          : const <String, dynamic>{},
    };
    notifyListeners();
  }

  /// Records the result of a VertexAI workspace tool execution back into the chat timeline.
  Future<void> recordWorkspaceToolResult({
    required String messageId,
    required String toolId,
    required String toolName,
    required bool success,
    String? outputFilePath,
    String? outputFileName,
    int? outputFileSize,
    int? originalFileSize,
    String? outputMimeType,
    String? completionMessage,
    String? errorMessage,
    String? textContent,
  }) async {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    final convId = _currentConversation?.id ?? '';
    final updated = AiMessageModel(
      id: idx != -1 ? _messages[idx].id : 'msg_${DateTime.now().millisecondsSinceEpoch}',
      conversationId: convId,
      sender: 'ASSISTANT',
      content: success
          ? '🎉 ${completionMessage ?? "$toolName completed successfully."}'
          : '❌ ${errorMessage ?? "$toolName failed."}',
      status: success ? 'COMPLETED' : 'FAILED',
      convertedFilePath: success ? outputFilePath : null,
      fileSizeBytes: success ? outputFileSize : null,
      fileMimeType: success ? outputMimeType : null,
      modelName: 'VertexAI',
      toolCall: {
        'toolId': toolId,
        'toolName': toolName,
        'originalSize': originalFileSize,
        'outputSize': outputFileSize,
        if (textContent != null) 'textContent': textContent,
        if (!success && errorMessage != null) 'errorMessage': errorMessage,
        'status': success ? 'COMPLETED' : 'FAILED',
      },
      createdAt: DateTime.now(),
    );
    if (idx != -1) {
      _messages[idx] = updated;
    } else {
      _messages.add(updated);
    }
    await _persistCurrentConversation();
    notifyListeners();
  }

  /// Submits user-configured parameters and fresh confirmation for any interactive tool.
  Future<void> submitToolConfiguration({
    required String messageId,
    required String filePath,
    required String toolId,
    required String toolName,
    required Map<String, dynamic> params,
    List<String>? filePaths,
    String? operationId,
  }) async {
    if (_isSending) return;
    final msgIdx = _messages.indexWhere((m) => m.id == messageId);
    if (msgIdx == -1 || _messages[msgIdx].status != 'AWAITING_TOOL_PARAMS') {
      return;
    }

    final expectedOpId = _messages[msgIdx].toolCall?['operationId']?.toString();
    final resolvedOpId = operationId ?? expectedOpId;
    if (expectedOpId != null &&
        (resolvedOpId != expectedOpId || !_activeOperations.containsKey(expectedOpId))) {
      return;
    }
    final activeOp = expectedOpId != null ? _activeOperations[expectedOpId] : null;
    final isMultiFile = _isMultiFileTool(toolId);
    if (!isMultiFile &&
        toolId != 'pdf_scan_to_pdf' &&
        activeOp != null &&
        activeOp['filePath'] != filePath) {
      return;
    }

    final resolvedFiles = <File>[];
    if (filePaths != null && filePaths.isNotEmpty) {
      for (final p in filePaths) {
        if (p.isEmpty) continue;
        final f = File(p);
        if (f.existsSync()) resolvedFiles.add(f);
      }
    } else if (filePath.isNotEmpty) {
      final f = File(filePath);
      if (f.existsSync()) resolvedFiles.add(f);
      for (final af in attachedLocalFiles) {
        if (af.path != filePath) resolvedFiles.add(af);
      }
    }
    if (resolvedFiles.isEmpty && toolId == 'pdf_scan_to_pdf') {
      final genPath = params['generatedFilePath']?.toString();
      if (genPath != null && genPath.isNotEmpty && File(genPath).existsSync()) {
        resolvedFiles.add(File(genPath));
      } else if (params['imagePaths'] is List) {
        for (final p in (params['imagePaths'] as List)) {
          final f = File(p.toString());
          if (f.existsSync()) resolvedFiles.add(f);
        }
      }
    }
    if (resolvedFiles.isEmpty) return;

    if (expectedOpId != null) {
      _activeOperations.remove(expectedOpId);
    }

    final intent = DiscoveredToolIntent(
      toolId: toolId,
      toolName: toolName,
      label: toolName,
      category: 'tool',
      params: {
        ...params,
        'confirmed': true,
        'operationId': expectedOpId ?? messageId,
      },
      acknowledgment: 'Running $toolName...',
    );

    _isSending = true;
    _pendingToolIntent = null;
    notifyListeners();
    try {
      await _executeToolInChat(
        intent,
        resolvedFiles,
        existingMessageId: messageId,
      );
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  /// Starts PDF translation from the interactive TranslatePromptCard.
  Future<void> startTranslationFromCard({
    required String messageId,
    required String filePath,
    required String targetLanguageCode,
    required String languageName,
    String translationMode = 'full',
    String? pageRange,
    String exportFormat = 'pdf',
    String? operationId,
  }) async {
    if (_isSending) return;
    final msgIdx = _messages.indexWhere((m) => m.id == messageId);
    if (msgIdx == -1 || _messages[msgIdx].status != 'AWAITING_TRANSLATE_PARAMS') {
      return;
    }
    final expectedOpId = _messages[msgIdx].toolCall?['operationId']?.toString();
    final resolvedOpId = operationId ?? expectedOpId;
    if (expectedOpId != null &&
        (resolvedOpId != expectedOpId || !_activeOperations.containsKey(expectedOpId))) {
      return;
    }
    final file = File(filePath);
    if (!file.existsSync()) return;

    if (expectedOpId != null) {
      _activeOperations.remove(expectedOpId);
    }

    final intent = DiscoveredToolIntent(
      toolId: 'pdf_translate',
      toolName: 'PDF Translator',
      label: 'Translate to $languageName',
      category: 'intelligence',
      params: {
        'confirmed': true,
        'operationId': expectedOpId ?? messageId,
        'targetLanguage': targetLanguageCode,
        'languageName': languageName,
        'translationMode': translationMode,
        if (pageRange != null && pageRange.trim().isNotEmpty)
          'pageRange': pageRange.trim(),
        'exportFormat': exportFormat,
      },
      targetFormat: exportFormat,
      acknowledgment: "Translating your PDF into $languageName...",
    );

    _isSending = true;
    notifyListeners();
    try {
      await _executeToolInChat(
        intent,
        [file],
        existingMessageId: messageId,
      );
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  /// Accepts the smallest achievable compressed file when target size could not be met.
  void confirmSmallestCompression(AiMessageModel msg) {
    final tc = msg.toolCall;
    if (tc == null) return;
    final outPath = tc['pendingOutputPath']?.toString();
    if (outPath == null || !File(outPath).existsSync()) return;

    final origSize = (tc['originalSize'] as num?)?.toInt() ?? 0;
    final requestedSize = (tc['requestedSize'] as num?)?.toInt();
    final outSize = (tc['outputSize'] as num?)?.toInt() ?? File(outPath).lengthSync();
    final reduction = (tc['reductionPercentage'] as num?)?.toDouble() ?? 0.0;

    final opId = tc['operationId']?.toString();
    if (opId != null) {
      _activeOperations.remove(opId);
    }

    final idx = _messages.indexWhere((m) => m.id == msg.id);
    if (idx != -1) {
      _messages[idx] = _messages[idx].copyWith(
        content: '🎉 Saved smallest achievable compressed PDF.',
        status: 'COMPLETED',
        clearExecutionStage: true,
        convertedFilePath: outPath,
        fileSizeBytes: outSize,
        fileMimeType: 'application/pdf',
        toolCall: {
          'toolId': 'pdf_compress',
          'toolName': 'Compress PDF',
          'originalSize': origSize,
          if (requestedSize != null) 'requestedSize': requestedSize,
          'outputSize': outSize,
          'reductionPercentage': reduction,
          'status': 'COMPLETED',
        },
      );
      notifyListeners();
    }
  }

  /// Cancels an interactive tool prompt or unachievable compression confirmation.
  void switchPendingTool(AiMessageModel msg, String targetToolId, String filePath) {
    final opId = msg.toolCall?['operationId']?.toString();
    if (opId != null) _activeOperations.remove(opId);
    final idx = _messages.indexWhere((m) => m.id == msg.id);
    if (idx != -1) {
      _messages[idx] = _messages[idx].copyWith(
        status: 'COMPLETED',
        content: 'Switched to Split PDF.',
      );
    }
    final file = File(filePath);
    final toolName = targetToolId == 'pdf_split' ? 'Split PDF' : targetToolId;
    _addInteractiveToolPrompt(
      toolId: targetToolId,
      toolName: toolName,
      label: toolName,
      files: file.existsSync() ? [file] : const [],
    );
    notifyListeners();
  }

  void cancelPendingToolMessage(AiMessageModel msg) {
    final tc = msg.toolCall;
    final opId = tc?['operationId']?.toString();
    if (opId != null) {
      _activeOperations.remove(opId);
    }
    final pendingPath = tc?['pendingOutputPath']?.toString();
    if (pendingPath != null) {
      final f = File(pendingPath);
      if (f.existsSync()) {
        try {
          f.deleteSync();
        } catch (_) {}
      }
    }
    final idx = _messages.indexWhere((m) => m.id == msg.id);
    if (idx != -1) {
      _messages[idx] = _messages[idx].copyWith(
        content: 'Operation cancelled.',
        status: 'CANCELLED',
        clearExecutionStage: true,
        clearConvertedFilePath: true,
        toolCall: {
          ...?tc,
          'status': 'CANCELLED',
        },
      );
      notifyListeners();
    }
  }

  /// Executes any of the 74 PDF tools using AiToolOrchestrator
  Future<void> executeConversion({
    required String toolId,
    File? file,
    Map<String, dynamic>? params,
  }) async {
    _isSending = true;
    _errorMessage = null;
    notifyListeners();

    List<File> resolvedFiles = [];
    if (file != null) {
      if (file.existsSync() && file.lengthSync() > 0) {
        resolvedFiles.add(file);
      }
    } else {
      resolvedFiles = await resolveAttachedFilesForExecution();
    }

    if (resolvedFiles.isEmpty) {
      _isSending = false;
      final mapped = AiToolOrchestrator.intentFromFeatureId(toolId, toolId);
      if (mapped != null) {
        _pendingToolIntent = mapped;
      }
      _messages.add(
        AiMessageModel(
          id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
          conversationId: _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              'Please attach a document first using the "+" button below to perform ${mapped?.toolName ?? 'this operation'}.',
          status: 'WAITING_FOR_ATTACHMENT',
          modelName: 'VertexAI',
          toolCall: {
            'toolId': toolId,
            'toolName': mapped?.toolName ?? toolId,
            'label': mapped?.label ?? toolId,
            'status': 'WAITING_FOR_ATTACHMENT',
          },
          createdAt: DateTime.now(),
        ),
      );
      notifyListeners();
      return;
    }

    final File targetFile = resolvedFiles.first;

    // Compress PDF and Split PDF must always show their fresh configuration cards first
    final hasValidCompressTarget = (params?['targetSizeBytes'] as num?)?.toInt() != null &&
        (params?['targetSizeBytes'] as num?)!.toInt() > 0;
    if (toolId == 'pdf_compress' &&
        (params?['confirmed'] != true || !hasValidCompressTarget)) {
      _isSending = false;
      _pendingToolIntent = null;
      final opId = _nextOperationId('pdf_compress');
      final msgId = 'msg_${DateTime.now().millisecondsSinceEpoch}_$_operationSeq';
      _activeOperations[opId] = {
        'toolId': 'pdf_compress',
        'filePath': targetFile.path,
        'messageId': msgId,
      };
      _messages.add(
        AiMessageModel(
          id: msgId,
          conversationId: _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              'Choose a target file size for "${targetFile.path.split(RegExp(r'[/\\]')).last}" and tap Compress PDF.',
          status: 'AWAITING_COMPRESS_PARAMS',
          modelName: 'VertexAI',
          toolCall: {
            'operationId': opId,
            'toolId': 'pdf_compress',
            'toolName': 'Compress PDF',
            'label': 'Compress PDF Document',
            'inputFilePath': targetFile.path,
            'originalSizeBytes': targetFile.lengthSync(),
            'fileName': targetFile.path.split(RegExp(r'[/\\]')).last,
            'status': 'AWAITING_COMPRESS_PARAMS',
          },
          createdAt: DateTime.now(),
        ),
      );
      notifyListeners();
      return;
    }

    final splitModeParam = params?['splitMode']?.toString() ?? '';
    final hasValidSplitMode = splitModeParam == 'every_page' ||
        splitModeParam == 'two_halves' ||
        ((splitModeParam == 'by_range' || splitModeParam == 'custom_ranges') &&
            ((params?['rangeString']?.toString().trim().isNotEmpty ?? false) ||
                (params?['selectedPages'] is List &&
                    (params?['selectedPages'] as List).isNotEmpty)));
    if (toolId == 'pdf_split' &&
        (params?['confirmed'] != true || !hasValidSplitMode)) {
      _isSending = false;
      _pendingToolIntent = null;
      final opId = _nextOperationId('pdf_split');
      final msgId = 'msg_${DateTime.now().millisecondsSinceEpoch}_$_operationSeq';
      _activeOperations[opId] = {
        'toolId': 'pdf_split',
        'filePath': targetFile.path,
        'messageId': msgId,
      };
      _messages.add(
        AiMessageModel(
          id: msgId,
          conversationId: _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              'Select how you want to split "${targetFile.path.split(RegExp(r'[/\\]')).last}" and tap Split PDF.',
          status: 'AWAITING_SPLIT_PARAMS',
          modelName: 'VertexAI',
          toolCall: {
            'operationId': opId,
            'toolId': 'pdf_split',
            'toolName': 'Split PDF',
            'label': 'Split PDF Document',
            'inputFilePath': targetFile.path,
            'fileName': targetFile.path.split(RegExp(r'[/\\]')).last,
            'status': 'AWAITING_SPLIT_PARAMS',
          },
          createdAt: DateTime.now(),
        ),
      );
      notifyListeners();
      return;
    }

    // All interactive tools & PDF Translator must show fresh configuration cards when unconfirmed
    if (toolId == 'pdf_translate' && params?['confirmed'] != true) {
      _isSending = false;
      _pendingToolIntent = null;
      final opId = _nextOperationId('pdf_translate');
      final msgId = 'msg_${DateTime.now().millisecondsSinceEpoch}_$_operationSeq';
      _activeOperations[opId] = {
        'toolId': 'pdf_translate',
        'filePath': targetFile.path,
        'messageId': msgId,
      };
      _messages.add(
        AiMessageModel(
          id: msgId,
          conversationId: _currentConversation?.id ?? '',
          sender: 'ASSISTANT',
          content:
              'Configure translation options for "${targetFile.path.split(RegExp(r'[/\\]')).last}" and confirm.',
          status: 'AWAITING_TRANSLATE_PARAMS',
          modelName: 'VertexAI',
          toolCall: {
            'operationId': opId,
            'toolId': 'pdf_translate',
            'toolName': 'PDF Translator',
            'label': 'Translate PDF Document',
            'inputFilePath': targetFile.path,
            'fileName': targetFile.path.split(RegExp(r'[/\\]')).last,
            'originalSizeBytes': targetFile.lengthSync(),
            'status': 'AWAITING_TRANSLATE_PARAMS',
          },
          createdAt: DateTime.now(),
        ),
      );
      notifyListeners();
      return;
    }

    if (_interactiveToolIds.contains(toolId) && params?['confirmed'] != true) {
      _isSending = false;
      _pendingToolIntent = null;
      final filesForOp = <File>[
        targetFile,
        ...resolvedFiles.where((f) => f.path != targetFile.path),
      ];
      if (_isMultiFileTool(toolId) && filesForOp.length < 2) {
        final mapped = AiToolOrchestrator.intentFromFeatureId(toolId, toolId);
        if (mapped != null) {
          _pendingToolIntent = mapped;
        }
        _messages.add(
          AiMessageModel(
            id: 'msg_${DateTime.now().millisecondsSinceEpoch}',
            conversationId: _currentConversation?.id ?? '',
            sender: 'ASSISTANT',
            content:
                'You have 1 file attached. Please attach 1 more PDF file using the "+" button below for ${mapped?.toolName ?? toolId}.',
            status: 'WAITING_FOR_ATTACHMENT',
            modelName: 'VertexAI',
            toolCall: {
              'toolId': toolId,
              'toolName': mapped?.toolName ?? toolId,
              'status': 'WAITING_FOR_ATTACHMENT',
            },
            createdAt: DateTime.now(),
          ),
        );
        notifyListeners();
        return;
      }
      final mapped = AiToolOrchestrator.intentFromFeatureId(toolId, toolId);
      _addInteractiveToolPrompt(
        toolId: toolId,
        toolName: mapped?.toolName ?? toolId,
        label: mapped?.label ?? toolId,
        files: filesForOp,
        prefillParams: params ?? const {},
      );
      notifyListeners();
      return;
    }

    final originalName = targetFile.path.split(Platform.pathSeparator).last;
    final assistantMsgId = 'msg_${DateTime.now().millisecondsSinceEpoch}';

    // Add live execution progress card
    final progressMsg = AiMessageModel(
      id: assistantMsgId,
      conversationId: _currentConversation?.id ?? '',
      sender: 'ASSISTANT',
      content: 'Executing operation on "$originalName"...',
      status: 'PROCESSING',
      executionStage: 'Preparing input file',
      toolCall: {'toolId': toolId, 'label': toolId},
      createdAt: DateTime.now(),
    );
    _messages.add(progressMsg);
    notifyListeners();

    try {
      final additionalFiles = file == null
          ? attachedLocalFiles.where((f) => f.path != targetFile!.path).toList()
          : const <File>[];
      final execResult = await AiToolOrchestrator.executeTool(
        toolId: toolId,
        inputFile: targetFile,
        additionalFiles: additionalFiles,
        params: params ?? const {},
        onStageChange: (stage) {
          final idx = _messages.indexWhere((m) => m.id == assistantMsgId);
          if (idx != -1) {
            _messages[idx] = _messages[idx].copyWith(
              executionStage: stage,
            );
            notifyListeners();
          }
        },
      );

      final idx = _messages.indexWhere((m) => m.id == assistantMsgId);
      if (idx != -1) {
        if (execResult.success) {
          _messages[idx] = _messages[idx].copyWith(
            content:
                '🎉 ${execResult.completionMessage}\n\nOperation completed successfully on "$originalName".',
            status: 'COMPLETED',
            clearExecutionStage: true,
            convertedFilePath: execResult.outputFilePath,
            fileSizeBytes: execResult.outputFileSize,
            fileMimeType: execResult.outputMimeType,
            modelName: 'VertexAI',
            toolCall: {
              'toolId': execResult.toolId,
              'toolName': execResult.toolName,
              'originalSize': execResult.originalFileSize ?? targetFile.lengthSync(),
              'outputSize': execResult.outputFileSize,
              'reductionPercentage': execResult.reductionPercentage,
              'status': 'COMPLETED',
            },
          );
          // Context chaining:
          if (execResult.toolId == 'pdf_reader' && execResult.outputFilePath != null) {
            _pendingWorkspaceLaunch = {
              'toolId': 'pdf_reader',
              'filePath': execResult.outputFilePath,
              'fileName': execResult.outputFileName,
            };
          }
          if (execResult.outputFilePath != null) {
            unawaited(
              LocalAiHistoryService.recordOperation(
                toolId: execResult.toolId,
                toolName: execResult.toolName,
                originalFileName: originalName,
                generatedFileName: execResult.outputFileName ??
                    execResult.outputFilePath!.split(RegExp(r'[/\\]')).last,
                outputFilePath: execResult.outputFilePath!,
                fileSizeBytes: execResult.outputFileSize ?? 0,
                textPreview: execResult.textContent ?? execResult.completionMessage,
                storageTarget: 'Local Vault',
              ),
            );
            attachDocument(
              title: execResult.outputFileName ?? 'Converted Document',
              isLocal: true,
              localPath: execResult.outputFilePath,
              sizeBytes: execResult.outputFileSize,
              mimeType: execResult.outputMimeType,
            );
          }
        } else {
          final errMsg = execResult.errorMessage ?? 'Operation failed.';
          _messages[idx] = _messages[idx].copyWith(
            content: '❌ Operation failed: $errMsg',
            status: 'FAILED',
            clearExecutionStage: true,
            clearConvertedFilePath: true,
            toolCall: {
              'toolId': toolId,
              'toolName': toolId,
              'params': params ?? const <String, dynamic>{},
              'inputFilePath': targetFile.path,
              'additionalFilePaths': additionalFiles.map((f) => f.path).toList(),
              'status': 'FAILED',
              'errorMessage': errMsg,
              if (execResult.extraData != null) ...execResult.extraData!,
            },
          );
        }
      }
    } catch (e) {
      final errMsg = e.toString().replaceFirst('Exception: ', '');
      final idx = _messages.indexWhere((m) => m.id == assistantMsgId);
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(
          content: '❌ Operation encountered an error: $errMsg',
          status: 'FAILED',
          clearExecutionStage: true,
          clearConvertedFilePath: true,
          toolCall: {
            'toolId': toolId,
            'toolName': toolId,
            'params': params ?? const <String, dynamic>{},
            'inputFilePath': targetFile.path,
            'status': 'FAILED',
            'errorMessage': errMsg,
          },
        );
      }
    } finally {
      _isSending = false;
      notifyListeners();
    }
  }

  /// Regenerates the last assistant response
  Future<void> regenerateLastResponse() async {
    if (_isSending || _messages.isEmpty) return;

    // Find the last user message
    int lastUserIdx = -1;
    for (int i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i].isUser) {
        lastUserIdx = i;
        break;
      }
    }

    if (lastUserIdx == -1) return;

    final lastUserText = _messages[lastUserIdx].content;

    // Remove any assistant responses after that user message
    while (_messages.length > lastUserIdx + 1) {
      _messages.removeLast();
    }
    // Remove the user message itself as sendMessage will re-add it
    _messages.removeAt(lastUserIdx);
    notifyListeners();

    await sendMessage(lastUserText);
  }

  /// Deletes a single conversation locally and on the backend
  Future<void> deleteConversation(String conversationId) async {
    await deleteConversations([conversationId]);
  }

  /// Bulk-deletes selected conversations locally and on the backend.
  /// Returns `(deletedCount, failedRemoteCount)` so UI can report partial/full status.
  Future<({int deletedCount, int failedRemoteCount})> deleteConversations(
    List<String> conversationIds,
  ) async {
    final ids = conversationIds.where((id) => id.trim().isNotEmpty).toSet().toList();
    if (ids.isEmpty) {
      return (deletedCount: 0, failedRemoteCount: 0);
    }

    _errorMessage = null;
    int failedRemoteCount = 0;

    // 1. Delete from local storage and mark tombstones immediately
    await LocalAiConversationService.deleteConversations(ids);

    // 2. Sync remote deletions in bounded batches
    final remoteIds = ids.where((id) => !id.startsWith('local_conv_')).toList();
    for (int i = 0; i < remoteIds.length; i += 5) {
      final batch = remoteIds.sublist(i, (i + 5).clamp(0, remoteIds.length));
      await Future.wait(
        batch.map((id) async {
          try {
            await AiApiService.deleteConversation(id);
          } catch (_) {
            failedRemoteCount++;
          }
        }),
      );
    }

    final idSet = ids.toSet();
    _conversations.removeWhere((c) => idSet.contains(c.id));

    if (_currentConversation != null && idSet.contains(_currentConversation!.id)) {
      _currentConversation = null;
      _messages = [];
    }

    if (failedRemoteCount > 0) {
      _errorMessage =
          '$failedRemoteCount conversation(s) removed locally; cloud sync will retry.';
    }
    notifyListeners();
    return (deletedCount: ids.length, failedRemoteCount: failedRemoteCount);
  }

  /// Downloads a missing offline ML Kit translation model and retries the failed translation.
  Future<void> downloadTranslationModelAndRetry(AiMessageModel failedMessage) async {
    if (_isSending) return;
    final toolCall = failedMessage.toolCall;
    if (toolCall == null) return;
    final langCode = toolCall['missingOfflineLanguageCode']?.toString() ?? '';
    final langName = toolCall['missingOfflineLanguageName']?.toString() ?? langCode;
    if (langCode.isEmpty) return;

    final lang = findLanguageByCode(langCode);
    final idx = _messages.indexWhere((m) => m.id == failedMessage.id);

    _isSending = true;
    if (idx != -1) {
      _messages[idx] = _messages[idx].copyWith(
        status: 'PROCESSING',
        executionStage: 'Downloading $langName offline model...',
      );
    }
    notifyListeners();

    try {
      final ok = await TranslationModelManager().downloadModel(
        lang,
        isWifiRequired: false,
      );
      _isSending = false;
      if (!ok) {
        if (idx != -1) {
          _messages[idx] = _messages[idx].copyWith(
            content: '❌ Could not download the offline model for $langName. Please check your connection and storage.',
            status: 'FAILED',
            clearExecutionStage: true,
          );
          notifyListeners();
        }
        return;
      }
      await retryToolExecution(failedMessage);
    } catch (e) {
      _isSending = false;
      if (idx != -1) {
        _messages[idx] = _messages[idx].copyWith(
          content: '❌ Offline model download failed: $e',
          status: 'FAILED',
          clearExecutionStage: true,
        );
        notifyListeners();
      }
    }
  }

  /// Renames an existing conversation locally and in memory
  Future<void> renameConversation(String conversationId, String newTitle) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    final idx = _conversations.indexWhere((c) => c.id == conversationId);
    if (idx != -1) {
      final updated = _conversations[idx].copyWith(
        title: trimmed,
        updatedAt: DateTime.now(),
      );
      _conversations[idx] = updated;
      await LocalAiConversationService.saveConversation(updated);
      if (_currentConversation?.id == conversationId) {
        _currentConversation = updated;
      }
      notifyListeners();
    }
  }

  /// Clears all conversations locally and on the backend
  Future<({int deletedCount, int failedRemoteCount})> clearAllConversations() async {
    final ids = _conversations.map((c) => c.id).toList();
    final res = await deleteConversations(ids);
    await LocalAiConversationService.deleteAllConversations();
    _conversations.clear();
    _currentConversation = null;
    _messages = [];
    notifyListeners();
    return res;
  }

  /// Explicitly requests indexing/ingestion of a document for AI chat
  Future<bool> ingestDocument(String documentId) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      await AiApiService.ingestDocument(documentId);
      return true;
    } catch (e) {
      _errorMessage = e.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }
}

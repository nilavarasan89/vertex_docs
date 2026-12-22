import 'dart:typed_data';
import 'dart:ui' show Rect;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import '../../../documents/models/document_model.dart';
import '../../../pdf_tools/services/unicode_pdf_font_helper.dart';
import '../../models/pdf_translation_model.dart';
import '../local_pdf_intelligence_service.dart';
import 'cloud_translation_provider.dart';
import 'offline_translation_provider.dart';
import 'pdf_text_extraction_service.dart';
import 'translated_pdf_generator.dart';
import 'translation_model_manager.dart';
import 'translation_provider.dart';

class HybridTranslationOutput {
  final PdfTranslationResult result;
  final DocumentModel outputDocument;
  final bool usedOcr;

  const HybridTranslationOutput({
    required this.result,
    required this.outputDocument,
    required this.usedOcr,
  });
}

class PdfTranslationService {
  final CloudTranslationProvider cloudProvider;
  final OfflineTranslationProvider offlineProvider;
  final TranslationModelManager modelManager;

  PdfTranslationService({
    CloudTranslationProvider? cloudProvider,
    OfflineTranslationProvider? offlineProvider,
    TranslationModelManager? modelManager,
  })  : modelManager = modelManager ?? TranslationModelManager(),
        cloudProvider = cloudProvider ?? CloudTranslationProvider(),
        offlineProvider = offlineProvider ??
            OfflineTranslationProvider(modelManager: modelManager);

  Future<HybridTranslationOutput> translateDocument({
    Uint8List? fileBytes,
    required String fileName,
    String? documentId,
    SupportedLanguage? sourceLanguage,
    required SupportedLanguage targetLanguage,
    HybridTranslationMode hybridMode = HybridTranslationMode.automatic,
    TranslationMode translationMode = TranslationMode.full,
    List<int>? selectedPages,
    String? selectedText,
    bool autoDownloadOfflineModel = false,
    void Function(TranslationProgressStage stage, String detail, double progress)?
        onProgress,
  }) async {
    final overallStart = DateTime.now();

    void emit(TranslationProgressStage stage, [String? detail]) {
      onProgress?.call(stage, detail ?? stage.message, stage.progress);
    }

    // 1. Reading PDF
    emit(TranslationProgressStage.readingPdf);
    if (translationMode != TranslationMode.selectedText &&
        (fileBytes == null || fileBytes.isEmpty) &&
        documentId == null) {
      throw const ProviderTranslationException('Please select a valid PDF document.');
    }

    // 2. Extracting text
    emit(TranslationProgressStage.extractingText);
    String extractedText = '';
    List<int> pageRefs = const [1];
    bool usedOcr = false;
    TranslationMode effectiveMode = translationMode;
    String? effectiveSelectedText =
        translationMode == TranslationMode.selectedText ? selectedText?.trim() : null;

    if (translationMode == TranslationMode.selectedText) {
      extractedText = (selectedText ?? '').trim();
      if (extractedText.isEmpty) {
        throw const ProviderTranslationException('Please enter text to translate.');
      }
    } else if (fileBytes != null) {
      final inspection = await PdfTextExtractionService.extract(
        pdfBytes: fileBytes,
        selectedPages: selectedPages,
      );
      extractedText = inspection.combinedText;
      pageRefs = inspection.pagesText.keys.toList();
      usedOcr = inspection.usedOcr;
      if (usedOcr) {
        effectiveMode = TranslationMode.selectedText;
        effectiveSelectedText = extractedText;
      }
      // Deduplicate extracted text before language detection & chunking
      extractedText = LocalPdfIntelligenceService.deduplicateExtractedText(extractedText);
    }

    // 3. Detecting language
    emit(TranslationProgressStage.detectingLanguage);
    final detectedSource = sourceLanguage ??
        (extractedText.isNotEmpty
            ? PdfTextExtractionService.detectLanguage(extractedText)
            : findLanguageByCode('en'));

    // 4. Checking translation provider
    emit(TranslationProgressStage.checkingProvider);
    late PdfTranslationResult translationResult;

    if (hybridMode == HybridTranslationMode.online) {
      emit(TranslationProgressStage.translatingContent,
          'Translating via ${cloudProvider.displayName}...');
      translationResult = await _translateWithChunking(
        provider: cloudProvider,
        fileBytes: fileBytes,
        fileName: fileName,
        documentId: documentId,
        extractedText: extractedText,
        pageReferences: pageRefs,
        sourceLanguage: detectedSource,
        targetLanguage: targetLanguage,
        mode: effectiveMode,
        selectedPages: selectedPages,
        selectedText: effectiveSelectedText,
        onChunkProgress: (idx, total) => emit(
          TranslationProgressStage.translatingContent,
          'Translating chunk $idx of $total via ${cloudProvider.displayName}...',
        ),
      );
    } else if (hybridMode == HybridTranslationMode.offline) {
      if (!offlineProvider.supportsLanguagePair(detectedSource, targetLanguage)) {
        throw UnsupportedOfflineLanguageException(
          targetLanguage,
          '${targetLanguage.name} is not supported for offline ML Kit translation. Switch to Online or Automatic mode.',
        );
      }

      emit(TranslationProgressStage.downloadingModel,
          'Checking offline models for ${detectedSource.name} → ${targetLanguage.name}...');
      await offlineProvider.ensureModelsReady(
        detectedSource,
        targetLanguage,
        downloadIfMissing: autoDownloadOfflineModel,
        onStatus: (status) =>
            emit(TranslationProgressStage.downloadingModel, status),
      );

      emit(TranslationProgressStage.translatingContent,
          'Translating offline via ${offlineProvider.displayName}...');
      translationResult = await offlineProvider.translate(
        fileBytes: fileBytes,
        fileName: fileName,
        documentId: documentId,
        extractedText: extractedText,
        pageReferences: pageRefs,
        sourceLanguage: detectedSource,
        targetLanguage: targetLanguage,
        mode: effectiveMode,
        selectedPages: selectedPages,
        selectedText: effectiveSelectedText,
      );
    } else {
      // Automatic mode: prefer Cloud when online; fall back to Offline ONLY if supported & model installed
      final hasInternet = await cloudProvider.isAvailable();
      Object? cloudError;

      if (hasInternet) {
        try {
          emit(TranslationProgressStage.translatingContent,
              'Translating via ${cloudProvider.displayName}...');
          translationResult = await _translateWithChunking(
            provider: cloudProvider,
            fileBytes: fileBytes,
            fileName: fileName,
            documentId: documentId,
            extractedText: extractedText,
            pageReferences: pageRefs,
            sourceLanguage: detectedSource,
            targetLanguage: targetLanguage,
            mode: effectiveMode,
            selectedPages: selectedPages,
            selectedText: effectiveSelectedText,
            onChunkProgress: (idx, total) => emit(
              TranslationProgressStage.translatingContent,
              'Translating chunk $idx of $total via ${cloudProvider.displayName}...',
            ),
          );
          cloudError = null;
        } catch (e) {
          cloudError = e;
        }
      } else {
        cloudError = const NetworkUnavailableException();
      }

      if (cloudError != null) {
        // Attempt offline fallback only if supported and models are installed
        if (!offlineProvider.supportsLanguagePair(detectedSource, targetLanguage)) {
          throw ProviderTranslationException(
            'Online translation failed ($cloudError) and ${targetLanguage.name} is not supported offline.',
          );
        }

        final srcReady = await modelManager.isModelDownloaded(detectedSource);
        final tgtReady = await modelManager.isModelDownloaded(targetLanguage);
        if (!srcReady || !tgtReady) {
          final missing = !tgtReady ? targetLanguage : detectedSource;
          throw MissingOfflineModelException(
            missing,
            'Online translation unavailable ($cloudError), and the offline model for ${missing.name} is not installed.',
          );
        }

        emit(TranslationProgressStage.translatingContent,
            'Cloud unavailable — translating offline via ${offlineProvider.displayName}...');
        translationResult = await offlineProvider.translate(
          fileBytes: fileBytes,
          fileName: fileName,
          documentId: documentId,
          extractedText: extractedText,
          pageReferences: pageRefs,
          sourceLanguage: detectedSource,
          targetLanguage: targetLanguage,
          mode: effectiveMode,
          selectedPages: selectedPages,
          selectedText: effectiveSelectedText,
        );
      }
    }

    if (translationResult.translatedText.trim().isEmpty) {
      throw const ProviderTranslationException('Translation returned empty output.');
    }

    // 7. Generating PDF
    emit(TranslationProgressStage.generatingPdf);
    final docModel = await TranslatedPdfGenerator.generateAndSave(
      result: translationResult,
      targetLanguage: targetLanguage,
      mode: translationMode,
    );

    // 8. Verifying translated output
    emit(TranslationProgressStage.verifyingOutput);
    final verified = await TranslatedPdfGenerator.verifyTranslatedPdf(docModel);
    if (!verified) {
      throw const ProviderTranslationException(
        'Generated PDF verification failed: output file is missing or unreadable.',
      );
    }

    // 9. Saving to Local Vault
    emit(TranslationProgressStage.savingToVault);
    final totalDurationMs = DateTime.now().difference(overallStart).inMilliseconds;

    return HybridTranslationOutput(
      result: translationResult.copyWith(
        outputPdfPath: docModel.storagePath,
        durationMs: totalDurationMs,
      ),
      outputDocument: docModel,
      usedOcr: usedOcr,
    );
  }

  static const int _maxDirectUploadBytes = 15 * 1024 * 1024;

  /// Builds a lightweight, valid single-page PDF containing [text] so chunked or
  /// large Local Vault translation requests always include a valid multipart PDF
  /// upload without hitting the backend's 25 MB Multer limit.
  static Future<Uint8List> buildCompactChunkPdfBytes(String text) async {
    final doc = sf.PdfDocument();
    try {
      final page = doc.pages.add();
      final pageSize = page.getClientSize();
      final safeText = text.trim().isEmpty ? 'Document' : text.trim();
      await UnicodePdfFontHelper.ensureLoaded();
      final font = UnicodePdfFontHelper.selectFont(text: safeText, size: 11);
      final element = sf.PdfTextElement(text: safeText, font: font);
      element.draw(
        page: page,
        bounds: Rect.fromLTWH(24, 24, pageSize.width - 48, pageSize.height - 48),
      );
      return Uint8List.fromList(doc.saveSync());
    } finally {
      doc.dispose();
    }
  }

  static const int _cloudChunkMaxChars = 1800;

  static bool _isTransientTranslationError(Object error) {
    final lower = error.toString().toLowerCase();
    return lower.contains('timed out') ||
        lower.contains('timeout') ||
        lower.contains('504') ||
        lower.contains('503') ||
        lower.contains('502') ||
        lower.contains('socketexception') ||
        lower.contains('connection reset');
  }

  Future<PdfTranslationResult> _executeWithRetry(
    Future<PdfTranslationResult> Function() action, {
    int maxAttempts = 3,
  }) async {
    Object? lastError;
    for (int attempt = 1; attempt <= maxAttempts; attempt++) {
      try {
        return await action();
      } catch (e) {
        lastError = e;
        if (attempt >= maxAttempts || !_isTransientTranslationError(e)) {
          rethrow;
        }
        await Future<void>.delayed(Duration(seconds: attempt));
      }
    }
    throw lastError!;
  }

  void _ensureNotUntranslatedSource({
    required String source,
    required String translated,
    required SupportedLanguage sourceLanguage,
    required SupportedLanguage targetLanguage,
  }) {
    if (sourceLanguage.code != targetLanguage.code &&
        source.trim().length > 20 &&
        translated.trim() == source.trim()) {
      throw ProviderTranslationException(
        'Translation provider returned untranslated ${sourceLanguage.name} text instead of ${targetLanguage.name}.',
      );
    }
  }

  /// Splits large extracted text into <=1800-char page/paragraph chunks and translates sequentially,
  /// preserving document structure and page order.
  Future<PdfTranslationResult> _translateWithChunking({
    required PdfTranslationProvider provider,
    Uint8List? fileBytes,
    required String fileName,
    String? documentId,
    required String extractedText,
    required List<int> pageReferences,
    required SupportedLanguage sourceLanguage,
    required SupportedLanguage targetLanguage,
    required TranslationMode mode,
    List<int>? selectedPages,
    String? selectedText,
    void Function(int index, int total)? onChunkProgress,
  }) async {
    final textToTranslate = (selectedText != null && selectedText.trim().isNotEmpty)
        ? selectedText.trim()
        : extractedText.trim();

    final hasValidDocId = documentId != null && documentId.trim().isNotEmpty;

    if (textToTranslate.length <= _cloudChunkMaxChars) {
      Uint8List? uploadBytes = fileBytes;
      if (!hasValidDocId &&
          (uploadBytes == null ||
              uploadBytes.isEmpty ||
              uploadBytes.length > _maxDirectUploadBytes)) {
        uploadBytes = await buildCompactChunkPdfBytes(textToTranslate);
      }
      final res = await _executeWithRetry(
        () => provider.translate(
          fileBytes: uploadBytes,
          fileName: fileName,
          documentId: documentId,
          extractedText: extractedText,
          pageReferences: pageReferences,
          sourceLanguage: sourceLanguage,
          targetLanguage: targetLanguage,
          mode: mode,
          selectedPages: selectedPages,
          selectedText: selectedText,
        ),
      );
      _ensureNotUntranslatedSource(
        source: textToTranslate,
        translated: res.translatedText,
        sourceLanguage: sourceLanguage,
        targetLanguage: targetLanguage,
      );
      return res;
    }

    final chunks = splitTextIntoChunks(
      textToTranslate,
      maxChunkLength: _cloudChunkMaxChars,
    );
    final translatedParts = <String>[];
    PdfTranslationResult? firstResult;

    for (int i = 0; i < chunks.length; i++) {
      onChunkProgress?.call(i + 1, chunks.length);
      final chunkUploadBytes = !hasValidDocId
          ? await buildCompactChunkPdfBytes(chunks[i])
          : null;
      final res = await _executeWithRetry(
        () => provider.translate(
          fileBytes: chunkUploadBytes,
          fileName: fileName,
          documentId: documentId,
          extractedText: chunks[i],
          pageReferences: pageReferences,
          sourceLanguage: sourceLanguage,
          targetLanguage: targetLanguage,
          mode: TranslationMode.selectedText,
          selectedText: chunks[i],
        ),
      );
      _ensureNotUntranslatedSource(
        source: chunks[i],
        translated: res.translatedText,
        sourceLanguage: sourceLanguage,
        targetLanguage: targetLanguage,
      );
      firstResult ??= res;
      translatedParts.add(res.translatedText.trim());
    }

    return firstResult!.copyWith(
      translatedText: LocalPdfIntelligenceService.deduplicateExtractedText(
        translatedParts.join('\n\n'),
      ),
      pageReferences: pageReferences,
      mode: mode,
    );
  }

  /// Splits text into chunks at paragraph/newline boundaries without exceeding [maxChunkLength].
  static List<String> splitTextIntoChunks(String text, {int maxChunkLength = 3500}) {
    if (text.length <= maxChunkLength) return [text];
    final paragraphs = text.split(RegExp(r'\n{2,}'));
    final chunks = <String>[];
    final current = StringBuffer();

    for (final para in paragraphs) {
      final p = para.trim();
      if (p.isEmpty) continue;
      if (current.length + p.length + 2 > maxChunkLength && current.isNotEmpty) {
        chunks.add(current.toString().trim());
        current.clear();
      }
      if (p.length > maxChunkLength) {
        for (int start = 0; start < p.length; start += maxChunkLength) {
          final end = (start + maxChunkLength < p.length) ? start + maxChunkLength : p.length;
          chunks.add(p.substring(start, end));
        }
      } else {
        if (current.isNotEmpty) current.write('\n\n');
        current.write(p);
      }
    }
    if (current.isNotEmpty) {
      chunks.add(current.toString().trim());
    }
    return chunks.isEmpty ? [text] : chunks;
  }
}

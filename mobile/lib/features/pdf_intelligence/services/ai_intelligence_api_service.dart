import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import '../../../core/constants/api_endpoints.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/api_exceptions.dart';
import '../../../core/services/tool_activity_tracker.dart';
import '../../pdf_tools/services/pdf_conversion_api_service.dart';
import '../../pdf_tools/services/unicode_pdf_font_helper.dart';
import '../models/ai_document_history_model.dart';
import '../models/ai_summary_model.dart';
import '../models/markdown_conversion_model.dart';
import '../models/pdf_translation_model.dart';
import 'local_pdf_intelligence_service.dart';

class AiIntelligenceApiService {
  @visibleForTesting
  static Future<PdfTranslationResult> Function({
    Uint8List? fileBytes,
    String? fileName,
    String? documentId,
    required String targetLanguage,
    String sourceLanguage,
    required TranslationMode mode,
    List<int>? selectedPages,
    String? selectedText,
  })? translateOverride;
  @visibleForTesting
  static Future<AiSummaryResult> Function({
    Uint8List? fileBytes,
    String? fileName,
    String? documentId,
    required SummaryMode mode,
    String? customInstruction,
    String? language,
  })? summarizeOverride;

  /// Calls the backend AI PDF Summarizer endpoint.
  static Future<AiSummaryResult> summarize({
    Uint8List? fileBytes,
    String? fileName,
    String? documentId,
    required SummaryMode mode,
    String? customInstruction,
    String? language,
    String? summaryLength,
  }) async {
    if (summarizeOverride != null) {
      return summarizeOverride!(
        fileBytes: fileBytes,
        fileName: fileName,
        documentId: documentId,
        mode: mode,
        customInstruction: customInstruction,
        language: language,
      );
    }
    return ToolActivityTracker.trackOperation(
      toolId: 'ai-summarize',
      toolName: 'AI PDF Summary',
      metadata: {'mode': mode.apiValue},
      action: () async {
    final fields = <String, String>{
      'mode': mode.apiValue,
    };
    if (customInstruction != null && customInstruction.trim().isNotEmpty) {
      fields['customInstruction'] = customInstruction.trim();
    }
    if (language != null && language.trim().isNotEmpty) {
      fields['language'] = language.trim();
    }
    if (summaryLength != null && summaryLength.trim().isNotEmpty) {
      fields['summaryLength'] = summaryLength.trim();
    }
    if (documentId != null) {
      fields['documentId'] = documentId;
    }

    final List<http.MultipartFile> files = [];
    if (fileBytes != null && fileBytes.isNotEmpty) {
      files.add(
        http.MultipartFile.fromBytes(
          'file',
          fileBytes,
          filename: fileName ?? 'document.pdf',
        ),
      );
    }

    final response = await ApiClient.multipartPost(
      ApiEndpoints.pdfAiSummarize,
      files: files,
      fields: fields,
      requiresAuth: true,
    );

    final rawData = response is Map && response['data'] is Map
        ? response['data'] as Map
        : (response is Map ? response : <String, dynamic>{});
    final data = Map<String, dynamic>.from(rawData);
    return AiSummaryResult.fromJson(data);
      },
    );
  }

  /// Threshold above which we extract text locally and send compact text-only PDF chunks
  /// instead of uploading a massive binary PDF (avoids the 25 MB upload middleware limit).
  static const int _largePdfThresholdBytes = 15 * 1024 * 1024;
  static const int _maxChunkChars = 28000;
  static const int _maxChunks = 6;

  static Future<Map<String, dynamic>> _extractPagesTextInIsolate(String filePath) async {
    return Isolate.run<Map<String, dynamic>>(() {
      sf.PdfDocument? doc;
      try {
        final bytes = File(filePath).readAsBytesSync();
        doc = sf.PdfDocument(inputBytes: bytes);
        final count = doc.pages.count;
        final extractor = sf.PdfTextExtractor(doc);
        final pages = <String>[];
        for (int i = 0; i < count; i++) {
          pages.add(extractor.extractText(startPageIndex: i, endPageIndex: i).trim());
        }
        return {'pageCount': count, 'pages': pages};
      } finally {
        doc?.dispose();
      }
    });
  }

  static Future<Uint8List> _buildCompactTextPdfBytes(String text) async {
    await UnicodePdfFontHelper.ensureLoaded();
    final doc = sf.PdfDocument();
    try {
      doc.pageSettings.margins.all = 36;
      final font = UnicodePdfFontHelper.selectFont(text: text, size: 10);
      final page = doc.pages.add();
      final clientSize = page.getClientSize();
      final element = sf.PdfTextElement(
        text: text,
        font: font,
        brush: sf.PdfSolidBrush(sf.PdfColor(15, 23, 42)),
      );
      element.draw(
        page: page,
        bounds: Rect.fromLTWH(0, 0, clientSize.width, clientSize.height),
        format: sf.PdfLayoutFormat(layoutType: sf.PdfLayoutType.paginate),
      );
      final saved = await doc.save();
      return Uint8List.fromList(saved);
    } finally {
      doc.dispose();
    }
  }

  static Future<AiSummaryResult> _summarizeViaLocalExtraction({
    required File file,
    required String fileName,
    required SummaryMode mode,
    String? customInstruction,
    String? language,
    String? summaryLength,
    void Function(String stage)? onStageChange,
  }) async {
    onStageChange?.call('Extracting text locally from large PDF');
    final extracted = await _extractPagesTextInIsolate(file.path);
    final totalPages = extracted['pageCount'] as int;
    final pages = List<String>.from(extracted['pages'] as List);

    final nonEmptyPages = <MapEntry<int, String>>[];
    for (int i = 0; i < pages.length; i++) {
      if (pages[i].trim().isNotEmpty) {
        nonEmptyPages.add(MapEntry(i + 1, pages[i].trim()));
      }
    }

    if (nonEmptyPages.isEmpty) {
      final sizeMb = (await file.length() / (1024 * 1024)).toStringAsFixed(1);
      throw Exception(
        'This $sizeMb MB PDF contains no selectable text (image-only/scanned) and exceeds the 25 MB upload limit. Please split it into smaller page ranges or run OCR first.',
      );
    }

    // Build bounded text chunks preserving page markers
    final chunks = <String>[];
    final buf = StringBuffer();
    for (final entry in nonEmptyPages) {
      final section = '--- Page ${entry.key} ---\n${entry.value}\n\n';
      if (buf.length + section.length > _maxChunkChars && buf.isNotEmpty) {
        chunks.add(buf.toString());
        buf.clear();
        if (chunks.length >= _maxChunks) break;
      }
      if (section.length > _maxChunkChars) {
        buf.write(section.substring(0, _maxChunkChars));
      } else {
        buf.write(section);
      }
    }
    if (buf.isNotEmpty && chunks.length < _maxChunks) {
      chunks.add(buf.toString());
    }

    final chunkResults = <AiSummaryResult>[];
    for (int i = 0; i < chunks.length; i++) {
      onStageChange?.call(
        chunks.length == 1
            ? 'Summarizing extracted PDF text with Gemini AI'
            : 'Summarizing section ${i + 1} of ${chunks.length} with Gemini AI',
      );
      final compactPdf = await _buildCompactTextPdfBytes(chunks[i]);
      AiSummaryResult? res;
      Object? lastErr;
      for (int attempt = 1; attempt <= 2; attempt++) {
        try {
          res = await summarize(
            fileBytes: compactPdf,
            fileName: '${fileName}_part${i + 1}.pdf',
            mode: mode,
            customInstruction: customInstruction,
            language: language,
            summaryLength: summaryLength,
          );
          break;
        } catch (err) {
          lastErr = err;
          final low = err.toString().toLowerCase();
          final isTransient = low.contains('timeout') ||
              low.contains('timed out') ||
              low.contains('504') ||
              low.contains('503') ||
              low.contains('502');
          if (!isTransient || attempt == 2) rethrow;
          await Future<void>.delayed(const Duration(seconds: 2));
        }
      }
      if (res == null) throw lastErr!;
      chunkResults.add(res);
    }

    if (chunkResults.length == 1) {
      final single = chunkResults.first;
      return AiSummaryResult(
        documentTitle: fileName,
        totalPages: totalPages,
        summary: single.summary,
        keyTopics: single.keyTopics,
        importantFindings: single.importantFindings,
        conclusion: single.conclusion,
        pageReferences: single.pageReferences,
        durationMs: single.durationMs,
        jobId: single.jobId,
      );
    }

    // Combine chunk summaries coherently
    final combinedSummary = StringBuffer();
    final topics = <String>{};
    final findings = <String>{};
    final conclusions = <String>[];
    final refs = <PageReference>[];
    int totalDuration = 0;
    for (int i = 0; i < chunkResults.length; i++) {
      final r = chunkResults[i];
      if (r.summary.trim().isNotEmpty) {
        combinedSummary.writeln('### Section ${i + 1}\n${r.summary.trim()}\n');
      }
      topics.addAll(r.keyTopics.where((t) => t.trim().isNotEmpty));
      findings.addAll(r.importantFindings.where((f) => f.trim().isNotEmpty));
      if (r.conclusion.trim().isNotEmpty) {
        conclusions.add(r.conclusion.trim());
      }
      refs.addAll(r.pageReferences);
      totalDuration += r.durationMs;
    }

    return AiSummaryResult(
      documentTitle: fileName,
      totalPages: totalPages,
      summary: combinedSummary.toString().trim(),
      keyTopics: topics.take(12).toList(),
      importantFindings: findings.take(12).toList(),
      conclusion: conclusions.isNotEmpty ? conclusions.last : '',
      pageReferences: refs.take(20).toList(),
      durationMs: totalDuration,
    );
  }

  /// Summarizes a PDF and falls back to local extraction/OCR if the file is large (>15 MB)
  /// or if the backend reports an image-only/scanned PDF.
  static Future<AiSummaryResult> summarizeWithOcrFallback({
    required File file,
    required String fileName,
    required SummaryMode mode,
    String? customInstruction,
    String? language,
    String? summaryLength,
    void Function(String stage)? onStageChange,
  }) async {
    final fileSize = await file.length();
    if (fileSize > _largePdfThresholdBytes && summarizeOverride == null) {
      return _summarizeViaLocalExtraction(
        file: file,
        fileName: fileName,
        mode: mode,
        customInstruction: customInstruction,
        language: language,
        summaryLength: summaryLength,
        onStageChange: onStageChange,
      );
    }

    final bytes = await file.readAsBytes();
    try {
      return await summarize(
        fileBytes: bytes,
        fileName: fileName,
        mode: mode,
        customInstruction: customInstruction,
        language: language,
        summaryLength: summaryLength,
      );
    } on ApiException catch (e) {
      final lower = e.message.toLowerCase();
      final isTimeoutOrGateway = e.statusCode == 504 ||
          e.statusCode == 502 ||
          e.statusCode == 408 ||
          lower.contains('timeout') ||
          lower.contains('timed out');
      if (isTimeoutOrGateway && summarizeOverride == null) {
        onStageChange?.call('Switching to chunked summarization for large PDF');
        return _summarizeViaLocalExtraction(
          file: file,
          fileName: fileName,
          mode: mode,
          customInstruction: customInstruction,
          language: language,
          summaryLength: summaryLength,
          onStageChange: onStageChange,
        );
      }
      if (lower.contains('file size exceeds') || lower.contains('allowed limit')) {
        return _summarizeViaLocalExtraction(
          file: file,
          fileName: fileName,
          mode: mode,
          customInstruction: customInstruction,
          language: language,
          summaryLength: summaryLength,
          onStageChange: onStageChange,
        );
      }
      final isScanned = e.errorType == 'EmptyPdfError' ||
          lower.contains('no extractable text') ||
          lower.contains('image-only scan');
      if (!isScanned) rethrow;

      onStageChange?.call('Scanned PDF detected — running OCR');
      try {
        final ocrResult = await PdfConversionApiService.ocrPdf(file: file);
        final ocrPath = ocrResult.document.storagePath;
        if (ocrPath == null || ocrPath.isEmpty || !File(ocrPath).existsSync()) {
          throw Exception('OCR could not extract readable text from this scanned PDF.');
        }
        final ocrBytes = await File(ocrPath).readAsBytes();
        onStageChange?.call('Summarizing extracted OCR text');
        return await summarize(
          fileBytes: ocrBytes,
          fileName: fileName,
          mode: mode,
          customInstruction: customInstruction,
          language: language,
          summaryLength: summaryLength,
        );
      } catch (ocrErr) {
        final msg = ocrErr.toString().replaceFirst('Exception: ', '');
        throw Exception(
          'This appears to be a scanned PDF and OCR could not extract readable text ($msg).',
        );
      }
    }
  }

  /// Calls the backend PDF Translator endpoint (/api/pdf/ai/translate) with authentication.
  /// Never falls back to fake dictionary replacements; surfaces provider/network/validation errors.
  static Future<PdfTranslationResult> translate({
    Uint8List? fileBytes,
    String? fileName,
    String? documentId,
    required String targetLanguage,
    String sourceLanguage = 'auto',
    required TranslationMode mode,
    List<int>? selectedPages,
    String? selectedText,
  }) {
    return ToolActivityTracker.trackOperation(
      toolId: 'ai-translate',
      toolName: 'Translate PDF',
      metadata: {'targetLanguage': targetLanguage, 'mode': mode.apiValue},
      action: () async {
    if (!isSupportedLanguage(targetLanguage)) {
      throw Exception(
        'Target language "$targetLanguage" is not supported. '
        'Supported languages: ${kSupportedLanguages.map((l) => l.name).join(", ")}.',
      );
    }

    if (translateOverride != null) {
      final result = await translateOverride!(
        fileBytes: fileBytes,
        fileName: fileName,
        documentId: documentId,
        targetLanguage: targetLanguage,
        sourceLanguage: sourceLanguage,
        mode: mode,
        selectedPages: selectedPages,
        selectedText: selectedText,
      );
      if (result.translatedText.trim().isEmpty) {
        throw Exception('Translation provider returned empty output.');
      }
      return result;
    }

    final fields = <String, String>{
      'targetLanguage': targetLanguage,
      'sourceLanguage': sourceLanguage,
      'mode': mode.apiValue,
    };
    final hasFileBytes = fileBytes != null && fileBytes.isNotEmpty;
    if (!hasFileBytes &&
        documentId != null &&
        documentId.trim().isNotEmpty &&
        !documentId.startsWith('doc_') &&
        !documentId.startsWith('local_')) {
      fields['documentId'] = documentId;
    }
    if (selectedPages != null && selectedPages.isNotEmpty) {
      fields['selectedPages'] = selectedPages.join(',');
    }
    if (selectedText != null && selectedText.trim().isNotEmpty) {
      fields['selectedText'] = selectedText.trim();
    }

    final List<http.MultipartFile> files = [];
    if (hasFileBytes) {
      files.add(
        http.MultipartFile.fromBytes(
          'file',
          fileBytes,
          filename: fileName ?? 'document.pdf',
        ),
      );
    }

    final response = await ApiClient.multipartPost(
      ApiEndpoints.pdfAiTranslate,
      files: files,
      fields: fields,
      requiresAuth: true,
    );

    final data = response['data'] as Map<String, dynamic>?;
    if (data == null) {
      throw Exception('Invalid response from translation server.');
    }

    final result = PdfTranslationResult.fromJson(data);
    if (result.translatedText.trim().isEmpty) {
      throw Exception('Translation server returned empty translated text.');
    }
    return result;
      },
    );
  }

  /// Detects the language of given text or document.
  static Future<SupportedLanguage> detectLanguage({
    String? text,
    Uint8List? fileBytes,
    String? fileName,
  }) async {
    try {
      if (text != null && text.trim().isNotEmpty) {
        final response = await ApiClient.post(
          ApiEndpoints.translationDetectLanguage,
          body: {'text': text.trim()},
          requiresAuth: false,
        );
        final data = response['data'] as Map<String, dynamic>;
        return findLanguageByCode(data['code'] as String? ?? 'en');
      }
    } catch (_) {
      // Local fallback
    }

    if (text != null && text.isNotEmpty) {
      return LocalPdfIntelligenceService.detectLanguage(text);
    }
    return kSupportedLanguages.first;
  }


  /// Calls the backend PDF to Markdown converter endpoint.
  static Future<MarkdownConversionResult> convertToMarkdown({
    Uint8List? fileBytes,
    String? fileName,
    String? documentId,
    bool includePageBreaks = true,
    bool detectTables = true,
  }) {
    return ToolActivityTracker.trackOperation(
      toolId: 'pdf-to-markdown',
      toolName: 'PDF to Markdown',
      action: () async {
    final fields = <String, String>{
      'includePageBreaks': includePageBreaks.toString(),
      'detectTables': detectTables.toString(),
    };
    if (documentId != null) {
      fields['documentId'] = documentId;
    }

    final List<http.MultipartFile> files = [];
    if (fileBytes != null && fileBytes.isNotEmpty) {
      files.add(
        http.MultipartFile.fromBytes(
          'file',
          fileBytes,
          filename: fileName ?? 'document.pdf',
        ),
      );
    }

    final response = await ApiClient.multipartPost(
      ApiEndpoints.pdfAiMarkdown,
      files: files,
      fields: fields,
      requiresAuth: true,
    );

    final data = response['data'] as Map<String, dynamic>;
    return MarkdownConversionResult.fromJson(data);
      },
    );
  }

  /// Retrieves user AI document history.
  static Future<List<AiHistoryEntry>> getHistory({String? type}) async {
    final query = (type != null && type.isNotEmpty && type != 'ALL')
        ? '?type=$type'
        : '';
    final path = '${ApiEndpoints.pdfAiHistory}$query';

    final response = await ApiClient.get(
      path,
      requiresAuth: true,
    );

    final list = response['data'] as List<dynamic>? ?? [];
    return list
        .whereType<Map<String, dynamic>>()
        .map((e) => AiHistoryEntry.fromJson(e))
        .toList();
  }

  /// Deletes a specific history record.
  static Future<void> deleteHistory(String id) async {
    await ApiClient.delete(
      ApiEndpoints.pdfAiHistoryItem(id),
      requiresAuth: true,
    );
  }

  /// Polls the status of an asynchronous background AI job.
  static Future<Map<String, dynamic>> getJobStatus(String jobId) async {
    final response = await ApiClient.get(
      ApiEndpoints.pdfAiJob(jobId),
      requiresAuth: true,
    );
    return response['data'] as Map<String, dynamic>;
  }
}

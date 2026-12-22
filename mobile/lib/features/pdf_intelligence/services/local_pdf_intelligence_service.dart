import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import '../../documents/models/document_model.dart';
import '../../pdf_tools/services/local_pdf_service.dart';
import '../../pdf_tools/services/unicode_pdf_font_helper.dart';
import '../models/markdown_conversion_model.dart';
import '../models/pdf_translation_model.dart';
import 'ocr_service.dart';
import 'translation/pdf_text_extraction_service.dart';

class PdfTranslationException implements Exception {
  final String message;
  const PdfTranslationException(this.message);
  @override
  String toString() => message;
}

class PdfExtractionInspection {
  final int totalPages;
  final Map<int, String> pagesText;
  final String combinedText;
  final bool usedOcr;

  const PdfExtractionInspection({
    required this.totalPages,
    required this.pagesText,
    required this.combinedText,
    this.usedOcr = false,
  });
}

class LocalPdfIntelligenceService {
  /// Detects the script and natural language of the input text.
  static SupportedLanguage detectLanguage(String text) {
    final sample = text.length > 2000 ? text.substring(0, 2000) : text;

    // Unicode Script Range Checking
    if (RegExp(r'[\u0600-\u06FF]').hasMatch(sample)) {
      return findLanguageByCode('ar');
    }
    if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(sample)) {
      return findLanguageByCode('ta');
    }
    if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(sample)) {
      return findLanguageByCode('te');
    }
    if (RegExp(r'[\u0D00-\u0D7F]').hasMatch(sample)) {
      return findLanguageByCode('ml');
    }
    if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(sample)) {
      return findLanguageByCode('kn');
    }
    if (RegExp(r'[\u0980-\u09FF]').hasMatch(sample)) {
      return findLanguageByCode('bn');
    }
    if (RegExp(r'[\u0900-\u097F]').hasMatch(sample)) {
      const marathiMarkers = ['आणि', 'आहे', 'झाला', 'केला', 'नाही', 'म्हणून', 'शासकीय', 'दस्तऐवज'];
      for (final m in marathiMarkers) {
        if (sample.contains(m)) {
          return findLanguageByCode('mr');
        }
      }
      return findLanguageByCode('hi');
    }
    if (RegExp(r'[àâçéèêëîïôûùüÿœæ]').hasMatch(sample) ||
        RegExp(r'\b(le|la|les|des|du|dans|pour|avec|sont|est)\b', caseSensitive: false).hasMatch(sample)) {
      return findLanguageByCode('fr');
    }
    return findLanguageByCode('en');
  }

  /// Extracts page-by-page text directly on device using Syncfusion.
  static Future<Map<int, String>> extractPagesText(List<int> pdfBytes) async {
    final document = sf.PdfDocument(inputBytes: pdfBytes);
    final extractor = sf.PdfTextExtractor(document);
    final Map<int, String> pagesMap = {};

    try {
      for (int i = 0; i < document.pages.count; i++) {
        final pageText = extractor.extractText(startPageIndex: i, endPageIndex: i);
        pagesMap[i + 1] = pageText.trim();
      }
    } finally {
      document.dispose();
    }

    return pagesMap;
  }

  /// Extracts combined full text from PDF bytes.
  static Future<String> extractFullText(List<int> pdfBytes) async {
    final pagesMap = await extractPagesText(pdfBytes);
    final buffer = StringBuffer();
    pagesMap.forEach((pageNum, text) {
      if (text.isNotEmpty) {
        buffer.writeln('<!-- Page $pageNum -->');
        buffer.writeln(text);
        buffer.writeln();
      }
    });
    return buffer.toString().trim();
  }

  /// Inspects and extracts text from PDF bytes, handling encrypted, empty, and scanned PDFs.
  static Future<PdfExtractionInspection> inspectPdfForTranslation(
    List<int> pdfBytes, {
    List<int>? selectedPages,
    bool attemptOcrIfEmpty = true,
  }) async {
    if (pdfBytes.isEmpty) {
      throw const PdfTranslationException('Selected PDF file is empty (0 bytes).');
    }

    final headerSlice = pdfBytes.take(min(pdfBytes.length, 1024)).toList();
    final header = latin1.decode(headerSlice, allowInvalid: true);
    if (!header.contains('%PDF-')) {
      throw const PdfTranslationException('Selected file is corrupted or not a valid PDF.');
    }

    late final sf.PdfDocument document;
    try {
      document = sf.PdfDocument(inputBytes: pdfBytes);
    } catch (e) {
      final err = e.toString().toLowerCase();
      if (err.contains('password') || err.contains('encrypt') || err.contains('security')) {
        throw const PdfTranslationException(
          'This PDF is password-protected. Please unlock it first using the Unlock PDF tool.',
        );
      }
      throw PdfTranslationException('Unable to open PDF document: $e');
    }

    final int totalPages;
    final Map<int, String> pagesMap = {};
    try {
      totalPages = document.pages.count;
      if (totalPages == 0) {
        throw const PdfTranslationException('This PDF contains 0 pages.');
      }

      final targetPageNumbers = (selectedPages != null && selectedPages.isNotEmpty)
          ? selectedPages.where((p) => p >= 1 && p <= totalPages).toSet().toList()
          : List<int>.generate(totalPages, (i) => i + 1);

      if (targetPageNumbers.isEmpty) {
        throw PdfTranslationException(
          'Selected page(s) are out of range. Document has $totalPages page(s).',
        );
      }

      final extractor = sf.PdfTextExtractor(document);
      for (final pageNum in targetPageNumbers) {
        String text = '';
        try {
          final lines = extractor.extractTextLines(
            startPageIndex: pageNum - 1,
            endPageIndex: pageNum - 1,
          );
          if (lines.isNotEmpty) {
            // Sort by top Y (with 3pt tolerance for same-line columns) then left X
            lines.sort((a, b) {
              final dy = a.bounds.top - b.bounds.top;
              if (dy.abs() > 3.0) return dy.compareTo(0);
              return a.bounds.left.compareTo(b.bounds.left);
            });
            // Deduplicate overlapping text/OCR layers at nearly identical bounds
            final kept = <sf.TextLine>[];
            for (final line in lines) {
              final t = line.text.trim();
              if (t.isEmpty) continue;
              final isOverlappingDup = kept.any((prev) =>
                  prev.text.trim() == t &&
                  (prev.bounds.top - line.bounds.top).abs() < 6.0 &&
                  (prev.bounds.left - line.bounds.left).abs() < 12.0);
              if (!isOverlappingDup) {
                kept.add(line);
              }
            }
            // Group lines on the same visual row
            final rowBuffers = <String>[];
            double? currentRowY;
            final currentRowParts = <String>[];
            for (final line in kept) {
              if (currentRowY == null || (line.bounds.top - currentRowY).abs() <= 4.0) {
                currentRowY ??= line.bounds.top;
                currentRowParts.add(line.text.trim());
              } else {
                rowBuffers.add(currentRowParts.join('  '));
                currentRowParts
                  ..clear()
                  ..add(line.text.trim());
                currentRowY = line.bounds.top;
              }
            }
            if (currentRowParts.isNotEmpty) {
              rowBuffers.add(currentRowParts.join('  '));
            }
            text = rowBuffers.join('\n');
          }
        } catch (_) {}

        if (text.trim().isEmpty) {
          text = extractor
              .extractText(startPageIndex: pageNum - 1, endPageIndex: pageNum - 1)
              .trim();
        }
        pagesMap[pageNum] = deduplicateExtractedText(text);
      }
    } finally {
      document.dispose();
    }

    var combined = pagesMap.values.where((t) => t.isNotEmpty).join('\n\n').trim();
    var usedOcr = false;

    if (combined.replaceAll(RegExp(r'\s+'), '').length < 10 && attemptOcrIfEmpty) {
      final ocrMap = await _extractTextViaOcr(
        Uint8List.fromList(pdfBytes),
        pagesMap.keys.toList(),
      );
      if (ocrMap.isNotEmpty) {
        pagesMap.addAll(ocrMap);
        combined = pagesMap.values.where((t) => t.isNotEmpty).join('\n\n').trim();
        usedOcr = combined.isNotEmpty;
      }
    }

    if (combined.isEmpty) {
      throw const PdfTranslationException(
        'No extractable text found in this PDF. It appears to be scanned or image-only. '
        'Please run OCR PDF first or paste text in Selected Text mode.',
      );
    }

    return PdfExtractionInspection(
      totalPages: totalPages,
      pagesText: pagesMap,
      combinedText: combined,
      usedOcr: usedOcr,
    );
  }

  /// Cleans extracted PDF text by removing overlapping-layer duplicate lines
  /// and repeated adjacent tokens/phrases (e.g., "Word Word Word" from stroke/shadow layers).
  static String deduplicateExtractedText(String rawText) {
    if (rawText.trim().isEmpty) return '';
    final lines = rawText.split(RegExp(r'\r?\n'));
    final cleanedLines = <String>[];
    String? prevLine;

    for (var line in lines) {
      var trimmed = line.replaceAll(RegExp(r'[ \t]+'), ' ').trim();
      if (trimmed.isEmpty) {
        if (cleanedLines.isNotEmpty && cleanedLines.last.isNotEmpty) {
          cleanedLines.add('');
        }
        continue;
      }

      // Collapse immediate 2x/3x+ repeated phrase on the same line (e.g., "Name Name Name")
      final words = trimmed.split(' ');
      if (words.length >= 2) {
        for (int unitLen = 1; unitLen <= words.length ~/ 2; unitLen++) {
          if (words.length % unitLen == 0) {
            final firstUnit = words.sublist(0, unitLen).join(' ');
            bool allMatch = true;
            for (int pos = unitLen; pos < words.length; pos += unitLen) {
              if (words.sublist(pos, pos + unitLen).join(' ') != firstUnit) {
                allMatch = false;
                break;
              }
            }
            if (allMatch) {
              trimmed = firstUnit;
              break;
            }
          }
        }
      }

      // Skip consecutive identical lines (duplicate OCR/text layers)
      if (prevLine != null && prevLine == trimmed) {
        continue;
      }
      cleanedLines.add(trimmed);
      prevLine = trimmed;
    }

    return cleanedLines.join('\n').trim();
  }

  static Future<Map<int, String>> _extractTextViaOcr(
    Uint8List pdfBytes,
    List<int> pageNumbers,
  ) async {
    final result = <int, String>{};
    Directory? tempDir;
    try {
      tempDir = await getTemporaryDirectory();
      final pageSet = pageNumbers.toSet();
      int currentPage = 0;
      await for (final rasterPage in Printing.raster(pdfBytes, dpi: 150)) {
        currentPage++;
        if (!pageSet.contains(currentPage)) continue;
        final pngBytes = await rasterPage.toPng();
        final imgFile = File('${tempDir.path}/trans_ocr_p$currentPage.png');
        await imgFile.writeAsBytes(pngBytes, flush: true);
        final text = await OcrService.extractTextFromImage(imgFile);
        if (text.trim().isNotEmpty) {
          result[currentPage] = text.trim();
        }
        try {
          await imgFile.delete();
        } catch (_) {}
      }
    } catch (_) {
      // Printing.raster / ML Kit OCR unavailable in headless test environments
    }
    return result;
  }

  /// On-device dictionary fallback is disabled; genuine translation requires a real provider.
  static Future<PdfTranslationResult> translateOnDevice({
    required List<int> pdfBytes,
    required String fileName,
    required SupportedLanguage targetLanguage,
    String sourceLanguage = 'auto',
    TranslationMode mode = TranslationMode.full,
    List<int>? selectedPages,
    String? selectedText,
  }) async {
    throw UnsupportedError(
      'No genuine offline translation engine is configured. '
      'Please connect to the internet and sign in to use Cloud AI Translation.',
    );
  }

  /// Converts a PDF document directly to Markdown on device without cloud dependencies.
  static Future<MarkdownConversionResult> convertToMarkdownOnDevice(
    List<int> pdfBytes,
    String fileName, {
    bool includePageBreaks = true,
    bool detectTables = true,
  }) async {
    final startTime = DateTime.now();
    final pagesMap = await extractPagesText(pdfBytes);

    // Fallback to OCR for scanned pages when embedded text is missing/minimal
    final emptyPages = pagesMap.entries
        .where((e) => e.value.trim().length < 15)
        .map((e) => e.key)
        .toList();
    if (emptyPages.isNotEmpty) {
      try {
        final ocrInspection = await PdfTextExtractionService.extract(
          pdfBytes: Uint8List.fromList(pdfBytes),
          selectedPages: emptyPages,
        );
        for (final entry in ocrInspection.pagesText.entries) {
          if (entry.value.trim().isNotEmpty) {
            pagesMap[entry.key] = entry.value.trim();
          }
        }
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[LocalPdfIntelligenceService] OCR fallback skipped: $e');
        }
      }
    }

    final buffer = StringBuffer();

    final cleanTitle = fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
    buffer.writeln('# $cleanTitle\n');

    int headingCount = 1;
    int tableCount = 0;
    final List<int> unprocessablePages = [];

    pagesMap.forEach((pageNum, pageText) {
      if (pageText.length < 15) {
        unprocessablePages.add(pageNum);
      }

      if (includePageBreaks) {
        buffer.writeln('---');
        buffer.writeln('### Page $pageNum\n');
        headingCount++;
      }

      final lines = pageText.split('\n');
      bool inTable = false;
      final List<List<String>> tableRows = [];

      for (int i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.isEmpty) {
          if (inTable && tableRows.isNotEmpty) {
            buffer.writeln(_renderTable(tableRows));
            buffer.writeln();
            tableCount++;
            inTable = false;
            tableRows.clear();
          }
          continue;
        }

        final columns = line
            .split(RegExp(r'\s{2,}|\t|\|'))
            .map((c) => c.trim())
            .where((c) => c.isNotEmpty)
            .toList();

        if (detectTables && columns.length >= 2 && columns.every((c) => c.length < 50)) {
          inTable = true;
          tableRows.add(columns);
          continue;
        } else if (inTable) {
          buffer.writeln(_renderTable(tableRows));
          buffer.writeln();
          tableCount++;
          inTable = false;
          tableRows.clear();
        }

        // Heading detection heuristic
        if (line.length < 60 &&
            !line.endsWith('.') &&
            !line.startsWith('-') &&
            !line.startsWith('*') &&
            RegExp(r'^[A-Z0-9\s:_-]+$').hasMatch(line) &&
            line.length > 3) {
          buffer.writeln('## $line\n');
          headingCount++;
        } else if (line.startsWith('•') || line.startsWith('- ') || line.startsWith('* ')) {
          buffer.writeln('- ${line.replaceFirst(RegExp(r'^[•\-\*]\s*'), '')}');
        } else if (RegExp(r'^\d+[\.\)]\s+').hasMatch(line)) {
          buffer.writeln(line);
        } else {
          buffer.writeln('$line\n');
        }
      }

      if (inTable && tableRows.isNotEmpty) {
        buffer.writeln(_renderTable(tableRows));
        buffer.writeln();
        tableCount++;
      }
    });

    final mdString = buffer.toString().trim();
    final wordCount = mdString.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    final durationMs = DateTime.now().difference(startTime).inMilliseconds;

    return MarkdownConversionResult(
      documentTitle: fileName,
      markdown: mdString,
      headingCount: headingCount,
      tableCount: tableCount,
      wordCount: wordCount,
      pageCount: pagesMap.length,
      unprocessablePages: unprocessablePages,
      durationMs: durationMs,
    );
  }

  static String _renderTable(List<List<String>> rows) {
    if (rows.isEmpty) return '';
    int colCount = 0;
    for (final r in rows) {
      if (r.length > colCount) colCount = r.length;
    }
    if (colCount < 2) return rows.map((r) => r.join(' ')).join('\n');

    final header = List<String>.from(rows.first);
    while (header.length < colCount) {
      header.add('');
    }
    final separator = List<String>.filled(colCount, '---');

    final sb = StringBuffer();
    sb.writeln('| ${header.join(' | ')} |');
    sb.writeln('| ${separator.join(' | ')} |');

    for (int i = 1; i < rows.length; i++) {
      final r = List<String>.from(rows[i]);
      while (r.length < colCount) {
        r.add('');
      }
      sb.writeln('| ${r.join(' | ')} |');
    }
    return sb.toString();
  }

  /// Resolves an optimal PDF font, loading script-specific TrueType fonts when available
  /// for native Unicode rendering of Indic/Arabic/CJK scripts.
  /// Throws [PdfTranslationException] if non-Latin Unicode text requires a TrueType font
  /// and no compatible font file is available on the device.
  static sf.PdfFont _resolvePdfFont(
    double size, {
    bool isBold = false,
    bool isItalic = false,
    String textSample = '',
  }) {
    final hasNonLatin = textSample.runes.any((r) => r > 255);
    if (!hasNonLatin) {
      if (UnicodePdfFontHelper.hasUnicodeFonts) {
        return UnicodePdfFontHelper.selectFont(
          text: textSample,
          size: size,
          bold: isBold,
        );
      }
      return sf.PdfStandardFont(
        sf.PdfFontFamily.helvetica,
        size,
        style: isBold
            ? sf.PdfFontStyle.bold
            : isItalic
                ? sf.PdfFontStyle.italic
                : sf.PdfFontStyle.regular,
      );
    }

    // Prefer bundled Unicode TrueType fonts (Tamil, Symbols, Latin) before system fonts
    if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(textSample) &&
        UnicodePdfFontHelper.hasUnicodeFonts) {
      return UnicodePdfFontHelper.selectFont(
        text: textSample,
        size: size,
        bold: isBold,
      );
    }

    final candidatePaths = <String>[];

    // Script-specific Android & Windows TrueType font candidates
    if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoSansTamil-Regular.ttf',
        '/system/fonts/NotoSansTamilUI-Regular.ttf',
        '/system/fonts/NotoSansTamil-VF.ttf',
        '/system/fonts/NotoSansTamilUI-VF.ttf',
        '/product/fonts/NotoSansTamil-Regular.ttf',
        'C:\\Windows\\Fonts\\Nirmala.ttf',
        'C:\\Windows\\Fonts\\latha.ttf',
      ]);
    } else if (RegExp(r'[\u0900-\u097F]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoSansDevanagari-Regular.ttf',
        '/system/fonts/NotoSansDevanagariUI-Regular.ttf',
        '/system/fonts/NotoSansDevanagari-VF.ttf',
        '/system/fonts/NotoSansDevanagariUI-VF.ttf',
        'C:\\Windows\\Fonts\\Nirmala.ttf',
        'C:\\Windows\\Fonts\\mangal.ttf',
      ]);
    } else if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoSansTelugu-Regular.ttf',
        '/system/fonts/NotoSansTelugu-VF.ttf',
        '/system/fonts/NotoSansTeluguUI-Regular.ttf',
        '/system/fonts/NotoSansTeluguUI-VF.ttf',
        'C:\\Windows\\Fonts\\Nirmala.ttf',
      ]);
    } else if (RegExp(r'[\u0D00-\u0D7F]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoSansMalayalam-Regular.ttf',
        '/system/fonts/NotoSansMalayalam-VF.ttf',
        '/system/fonts/NotoSansMalayalamUI-Regular.ttf',
        '/system/fonts/NotoSansMalayalamUI-VF.ttf',
        'C:\\Windows\\Fonts\\Nirmala.ttf',
      ]);
    } else if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoSansKannada-Regular.ttf',
        '/system/fonts/NotoSansKannada-VF.ttf',
        '/system/fonts/NotoSansKannadaUI-Regular.ttf',
        '/system/fonts/NotoSansKannadaUI-VF.ttf',
        'C:\\Windows\\Fonts\\Nirmala.ttf',
      ]);
    } else if (RegExp(r'[\u0980-\u09FF]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoSansBengali-Regular.ttf',
        'C:\\Windows\\Fonts\\Nirmala.ttf',
      ]);
    } else if (RegExp(r'[\u0A80-\u0AFF]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoSansGujarati-Regular.ttf',
        'C:\\Windows\\Fonts\\Nirmala.ttf',
      ]);
    } else if (RegExp(r'[\u0600-\u06FF]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoNaskhArabic-Regular.ttf',
        '/system/fonts/NotoSansArabic-Regular.ttf',
        'C:\\Windows\\Fonts\\arial.ttf',
        'C:\\Windows\\Fonts\\tahoma.ttf',
        'C:\\Windows\\Fonts\\seguihis.ttf',
      ]);
    } else if (RegExp(r'[\u4E00-\u9FFF\u3040-\u30FF]').hasMatch(textSample)) {
      candidatePaths.addAll([
        '/system/fonts/NotoSansCJK-Regular.ttc',
        '/system/fonts/NotoSansSC-Regular.otf',
        '/system/fonts/NotoSansJP-Regular.otf',
        'C:\\Windows\\Fonts\\msyh.ttc',
        'C:\\Windows\\Fonts\\msgothic.ttc',
      ]);
    }

    // General Unicode fallbacks (only for symbols/extended Latin, after script-specific fonts)
    candidatePaths.addAll([
      'C:\\Windows\\Fonts\\Nirmala.ttf',
      'C:\\Windows\\Fonts\\segoeui.ttf',
      'C:\\Windows\\Fonts\\arial.ttf',
      '/system/fonts/NotoSans-Regular.ttf',
      '/system/fonts/Roboto-Regular.ttf',
    ]);

    for (final path in candidatePaths) {
      try {
        final fontFile = File(path);
        if (fontFile.existsSync()) {
          final fontBytes = fontFile.readAsBytesSync();
          return sf.PdfTrueTypeFont(fontBytes, size);
        }
      } catch (_) {}
    }

    throw const PdfTranslationException(
      'Unable to render translated Unicode text into PDF: no compatible TrueType font found on this device.',
    );
  }

  /// Renders formatted text (summary or translation) into an official JM Doxs PDF and saves it to Local Vault.
  /// Strictly adheres to JM Doxs Green branding (#020B07, #003B20, #00A844, #39FF14).
  static Future<DocumentModel> exportTextToPdf({
    required String title,
    required String textContent,
    String? subtitle,
    List<String>? keyTopics,
    bool isRtl = false,
  }) async {
    if (textContent.trim().isEmpty) {
      throw const PdfTranslationException('Cannot export an empty translation to PDF.');
    }

    await UnicodePdfFontHelper.ensureLoaded();

    final pdfDocument = sf.PdfDocument();
    var page = pdfDocument.pages.add();
    final pageSize = page.getClientSize();

    final bool effectiveRtl = isRtl || RegExp(r'[\u0600-\u06FF]').hasMatch(textContent);
    final bool hasComplexIndic = RegExp(r'[\u0900-\u0DFF]').hasMatch(textContent) ||
        RegExp(r'[\u0900-\u0DFF]').hasMatch(title) ||
        RegExp(r'[\u0900-\u0DFF]').hasMatch(subtitle ?? '');

    if (hasComplexIndic) {
      return _exportComplexScriptPdfWithShaping(
        title: title,
        textContent: textContent,
        subtitle: subtitle,
        keyTopics: keyTopics,
        isRtl: effectiveRtl,
      );
    }

    // Fonts with dynamic Unicode TrueType detection
    final titleFont = _resolvePdfFont(18, isBold: true, textSample: title);
    final subFont = _resolvePdfFont(11, isItalic: true, textSample: subtitle ?? '');
    final bodyFont = _resolvePdfFont(10, textSample: textContent);
    final tagFont = _resolvePdfFont(9, isBold: true, textSample: keyTopics?.join(' ') ?? '');

    // Draw JM Doxs Forest Green top bar with Emerald Green border
    final headerBrush = sf.PdfSolidBrush(sf.PdfColor(0, 59, 32)); // #003B20 Forest Green
    page.graphics.drawRectangle(
      brush: headerBrush,
      bounds: Rect.fromLTWH(0, 0, pageSize.width, 5),
    );

    double currentY = 16.0;

    // Title
    page.graphics.drawString(
      title,
      titleFont,
      brush: sf.PdfSolidBrush(sf.PdfColor(2, 11, 7)), // #020B07 Deep Black
      bounds: Rect.fromLTWH(0, currentY, pageSize.width, 30),
    );
    currentY += 28.0;

    // Subtitle
    if (subtitle != null && subtitle.isNotEmpty) {
      page.graphics.drawString(
        subtitle,
        subFont,
        brush: sf.PdfSolidBrush(sf.PdfColor(0, 168, 68)), // #00A844 Emerald Green
        bounds: Rect.fromLTWH(0, currentY, pageSize.width, 20),
      );
      currentY += 22.0;
    }

    // Key topics pills
    if (keyTopics != null && keyTopics.isNotEmpty) {
      final topicText = 'SCOPE & TOPICS: ${keyTopics.join('  •  ')}';
      page.graphics.drawString(
        topicText,
        tagFont,
        brush: sf.PdfSolidBrush(sf.PdfColor(0, 59, 32)),
        bounds: Rect.fromLTWH(0, currentY, pageSize.width, 16),
      );
      currentY += 20.0;
    }

    // Divider line
    page.graphics.drawLine(
      sf.PdfPen(sf.PdfColor(226, 232, 240), width: 1),
      Offset(0, currentY),
      Offset(pageSize.width, currentY),
    );
    currentY += 14.0;

    // Body content with automatic multi-page layout, script-aware font selection,
    // and RTL support for Arabic
    final paragraphs = textContent.split(RegExp(r'\n{2,}'));
    final layoutFormat = sf.PdfLayoutFormat(
      layoutType: sf.PdfLayoutType.paginate,
      breakType: sf.PdfLayoutBreakType.fitPage,
    );
    final strFormat = effectiveRtl
        ? sf.PdfStringFormat(
            textDirection: sf.PdfTextDirection.rightToLeft,
            alignment: sf.PdfTextAlignment.right,
          )
        : null;

    if (paragraphs.length <= 1) {
      final textElement = sf.PdfTextElement(
        text: textContent,
        font: bodyFont,
        brush: sf.PdfSolidBrush(sf.PdfColor(2, 11, 7)),
        format: strFormat,
      );
      textElement.draw(
        page: page,
        bounds: Rect.fromLTWH(0, currentY, pageSize.width, pageSize.height - currentY),
        format: layoutFormat,
      );
    } else {
      for (final para in paragraphs) {
        final trimmed = para.trim();
        if (trimmed.isEmpty) continue;
        final paraFont = _resolvePdfFont(10, textSample: trimmed);
        final textElement = sf.PdfTextElement(
          text: trimmed,
          font: paraFont,
          brush: sf.PdfSolidBrush(sf.PdfColor(2, 11, 7)),
          format: strFormat,
        );
        final res = textElement.draw(
          page: page,
          bounds: Rect.fromLTWH(0, currentY, pageSize.width, pageSize.height - currentY),
          format: layoutFormat,
        );
        if (res != null) {
          page = res.page;
          currentY = res.bounds.bottom + 8.0;
          if (currentY > pageSize.height - 30) {
            page = pdfDocument.pages.add();
            currentY = 16.0;
          }
        }
      }
    }

    final List<int> savedBytes = await pdfDocument.save();
    pdfDocument.dispose();

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final safeFileName =
        '${title.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\.]'), '_')}_$timestamp.pdf';
    final targetFile = File('${vaultDir.path}/$safeFileName');
    await targetFile.writeAsBytes(savedBytes, flush: true);

    return DocumentModel(
      id: 'local-intel-$timestamp',
      title: title,
      fileName: safeFileName,
      fileSizeBytes: savedBytes.length,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      mimeType: 'application/pdf',
      syncStatus: SyncStatus.localOnly,
      storagePath: targetFile.path,
    );
  }

  static bool _shapingFontsRegistered = false;

  static Future<void> _ensureShapingFontsRegistered() async {
    if (_shapingFontsRegistered) return;
    _shapingFontsRegistered = true;
    await UnicodePdfFontHelper.ensureLoaded();
    Future<void> register(String family, Uint8List? bytes) async {
      if (bytes == null || bytes.isEmpty) return;
      try {
        final loader = FontLoader(family);
        loader.addFont(Future.value(ByteData.sublistView(bytes)));
        await loader.load();
      } catch (_) {}
    }

    await register('VertexNotoSans', UnicodePdfFontHelper.regularBytes);
    await register('VertexNotoSansBold', UnicodePdfFontHelper.boldBytes);
    await register('VertexNotoSansTamil', UnicodePdfFontHelper.tamilBytes);
  }

  /// Renders complex-script text (e.g., Tamil, Hindi, Telugu, Malayalam, Kannada)
  /// using Flutter's Skia/HarfBuzz ParagraphBuilder so vowel signs, ligatures,
  /// headings, tables, margins, and multi-page pagination render accurately,
  /// while embedding a hidden searchable Unicode text layer beneath each page.
  static Future<DocumentModel> _exportComplexScriptPdfWithShaping({
    required String title,
    required String textContent,
    String? subtitle,
    List<String>? keyTopics,
    bool isRtl = false,
  }) async {
    await _ensureShapingFontsRegistered();

    // A4 logical dimensions in PDF points (72 DPI) and 2x raster scale (144 DPI)
    const double pageWidthPt = 595.0;
    const double pageHeightPt = 842.0;
    const double marginPt = 40.0;
    const double contentWidthPt = pageWidthPt - marginPt * 2;
    const double scale = 2.0;

    final pdfDocument = sf.PdfDocument();
    pdfDocument.pageSettings.size = const ui.Size(pageWidthPt, pageHeightPt);
    pdfDocument.pageSettings.margins.all = 0;

    ui.Paragraph buildStyledParagraph(
      String text, {
      required double fontSize,
      bool bold = false,
      bool italic = false,
      ui.Color color = const ui.Color(0xFF020B07),
      ui.TextAlign align = ui.TextAlign.left,
      double heightMultiplier = 1.4,
    }) {
      final hasTamil = RegExp(r'[\u0B80-\u0BFF]').hasMatch(text);
      final primaryFamily = hasTamil
          ? 'VertexNotoSansTamil'
          : (bold ? 'VertexNotoSansBold' : 'VertexNotoSans');
      final style = ui.ParagraphStyle(
        textAlign: isRtl ? ui.TextAlign.right : align,
        textDirection: isRtl ? ui.TextDirection.rtl : ui.TextDirection.ltr,
        fontFamily: primaryFamily,
        fontSize: fontSize,
        fontWeight: bold ? ui.FontWeight.w700 : ui.FontWeight.w400,
        fontStyle: italic ? ui.FontStyle.italic : ui.FontStyle.normal,
        height: heightMultiplier,
      );
      final builder = ui.ParagraphBuilder(style)
        ..pushStyle(
          ui.TextStyle(
            color: color,
            fontFamily: primaryFamily,
            fontFamilyFallback: const [
              'VertexNotoSansTamil',
              'VertexNotoSans',
              'Noto Sans Tamil',
              'Noto Sans',
              'sans-serif',
            ],
            fontSize: fontSize,
            fontWeight: bold ? ui.FontWeight.w700 : ui.FontWeight.w400,
            fontStyle: italic ? ui.FontStyle.italic : ui.FontStyle.normal,
            height: heightMultiplier,
          ),
        )
        ..addText(text);
      final paragraph = builder.build();
      paragraph.layout(const ui.ParagraphConstraints(width: contentWidthPt));
      return paragraph;
    }

    // Build structured blocks from textContent (headings, tables, bullets, paragraphs)
    final rawLines = textContent.split('\n');
    final blocks = <({String text, double fontSize, bool bold, bool isTableRow, double spaceAfter})>[];
    for (final rawLine in rawLines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) {
        if (blocks.isNotEmpty) {
          final last = blocks.last;
          blocks[blocks.length - 1] = (
            text: last.text,
            fontSize: last.fontSize,
            bold: last.bold,
            isTableRow: last.isTableRow,
            spaceAfter: 10.0,
          );
        }
        continue;
      }

      if (trimmed.startsWith('--- Page ') && trimmed.endsWith('---')) {
        blocks.add((text: trimmed, fontSize: 10.5, bold: true, isTableRow: false, spaceAfter: 6.0));
      } else if (trimmed.startsWith('# ')) {
        blocks.add((text: trimmed.substring(2).trim(), fontSize: 14.5, bold: true, isTableRow: false, spaceAfter: 8.0));
      } else if (trimmed.startsWith('## ')) {
        blocks.add((text: trimmed.substring(3).trim(), fontSize: 12.5, bold: true, isTableRow: false, spaceAfter: 6.0));
      } else if (trimmed.startsWith('### ')) {
        blocks.add((text: trimmed.substring(4).trim(), fontSize: 11.5, bold: true, isTableRow: false, spaceAfter: 5.0));
      } else if (trimmed.contains('|') && trimmed.split('|').where((c) => c.trim().isNotEmpty).length >= 2) {
        final cells = trimmed.split('|').map((c) => c.trim()).where((c) => c.isNotEmpty).toList();
        blocks.add((text: cells.join('   |   '), fontSize: 10.0, bold: false, isTableRow: true, spaceAfter: 4.0));
      } else {
        blocks.add((text: trimmed, fontSize: 10.5, bold: false, isTableRow: false, spaceAfter: 5.0));
      }
    }

    // Paginate shaped blocks across A4 pages
    final pagesCommands = <List<({ui.Paragraph? para, double y, bool isDivider, bool isHeaderBar, String rawText})>>[];
    var currentCommands = <({ui.Paragraph? para, double y, bool isDivider, bool isHeaderBar, String rawText})>[];
    double y = marginPt;

    // Header bar
    currentCommands.add((para: null, y: 0, isDivider: false, isHeaderBar: true, rawText: ''));

    final titlePara = buildStyledParagraph(title, fontSize: 16, bold: true);
    currentCommands.add((para: titlePara, y: y, isDivider: false, isHeaderBar: false, rawText: title));
    y += titlePara.height + 6;

    if (subtitle != null && subtitle.trim().isNotEmpty) {
      final subPara = buildStyledParagraph(
        subtitle.trim(),
        fontSize: 10.5,
        italic: true,
        color: const ui.Color(0xFF00A844),
      );
      currentCommands.add((para: subPara, y: y, isDivider: false, isHeaderBar: false, rawText: subtitle.trim()));
      y += subPara.height + 6;
    }

    if (keyTopics != null && keyTopics.isNotEmpty) {
      final topicText = 'SCOPE & TOPICS: ${keyTopics.join('  •  ')}';
      final topicPara = buildStyledParagraph(
        topicText,
        fontSize: 9.0,
        bold: true,
        color: const ui.Color(0xFF003B20),
      );
      currentCommands.add((para: topicPara, y: y, isDivider: false, isHeaderBar: false, rawText: topicText));
      y += topicPara.height + 6;
    }

    currentCommands.add((para: null, y: y, isDivider: true, isHeaderBar: false, rawText: ''));
    y += 12;

    // Split any overly long paragraph at sentence boundaries so it never overflows a page
    final safeBlocks = <({String text, double fontSize, bool bold, bool isTableRow, double spaceAfter})>[];
    for (final b in blocks) {
      if (b.text.length <= 900) {
        safeBlocks.add(b);
      } else {
        final sentences = b.text.split(RegExp(r'(?<=[.!?।])\s+'));
        final buf = StringBuffer();
        for (final s in sentences) {
          if (buf.length + s.length + 1 > 800 && buf.isNotEmpty) {
            safeBlocks.add((
              text: buf.toString().trim(),
              fontSize: b.fontSize,
              bold: b.bold,
              isTableRow: b.isTableRow,
              spaceAfter: 4.0,
            ));
            buf.clear();
          }
          if (buf.isNotEmpty) buf.write(' ');
          buf.write(s);
        }
        if (buf.isNotEmpty) {
          safeBlocks.add((
            text: buf.toString().trim(),
            fontSize: b.fontSize,
            bold: b.bold,
            isTableRow: b.isTableRow,
            spaceAfter: b.spaceAfter,
          ));
        }
      }
    }

    for (final block in safeBlocks) {
      final para = buildStyledParagraph(
        block.text,
        fontSize: block.fontSize,
        bold: block.bold,
        heightMultiplier: 1.48,
        color: block.isTableRow ? const ui.Color(0xFF1E293B) : const ui.Color(0xFF020B07),
      );

      if (y + para.height > pageHeightPt - marginPt) {
        pagesCommands.add(currentCommands);
        currentCommands = [];
        y = marginPt;
      }

      currentCommands.add((para: para, y: y, isDivider: false, isHeaderBar: false, rawText: block.text));
      y += para.height + block.spaceAfter;
    }
    if (currentCommands.isNotEmpty) {
      pagesCommands.add(currentCommands);
    }

    final bodyFont = _resolvePdfFont(10, textSample: textContent);

    for (final cmds in pagesCommands) {
      final page = pdfDocument.pages.add();

      // 1. Draw hidden searchable Unicode text layer first so PDF text extraction & search work
      final pageText = cmds.map((c) => c.rawText).where((s) => s.isNotEmpty).join('\n');
      if (pageText.isNotEmpty) {
        page.graphics.save();
        page.graphics.setTransparency(0.01);
        sf.PdfTextElement(
          text: pageText,
          font: bodyFont,
          brush: sf.PdfSolidBrush(sf.PdfColor(255, 255, 255)),
        ).draw(
          page: page,
          bounds: const ui.Rect.fromLTWH(marginPt, marginPt, contentWidthPt, pageHeightPt - marginPt * 2),
        );
        page.graphics.restore();
      }

      // 2. Render HarfBuzz-shaped page image at 2x resolution
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(
        recorder,
        const ui.Rect.fromLTWH(0, 0, pageWidthPt * scale, pageHeightPt * scale),
      );
      canvas.scale(scale, scale);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, pageWidthPt, pageHeightPt),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );

      for (final cmd in cmds) {
        if (cmd.isHeaderBar) {
          canvas.drawRect(
            const ui.Rect.fromLTWH(0, 0, pageWidthPt, 5),
            ui.Paint()..color = const ui.Color(0xFF003B20),
          );
        } else if (cmd.isDivider) {
          canvas.drawLine(
            ui.Offset(marginPt, cmd.y),
            ui.Offset(pageWidthPt - marginPt, cmd.y),
            ui.Paint()
              ..color = const ui.Color(0xFFE2E8F0)
              ..strokeWidth = 1.0,
          );
        } else if (cmd.para != null) {
          canvas.drawParagraph(cmd.para!, ui.Offset(marginPt, cmd.y));
        }
      }

      final picture = recorder.endRecording();
      final uiImage = await picture.toImage(
        (pageWidthPt * scale).round(),
        (pageHeightPt * scale).round(),
      );
      final byteData = await uiImage.toByteData(format: ui.ImageByteFormat.png);
      uiImage.dispose();
      picture.dispose();

      if (byteData != null) {
        final pngBytes = byteData.buffer.asUint8List();
        page.graphics.drawImage(
          sf.PdfBitmap(pngBytes),
          const ui.Rect.fromLTWH(0, 0, pageWidthPt, pageHeightPt),
        );
      }
    }

    final List<int> savedBytes = await pdfDocument.save();
    pdfDocument.dispose();

    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final safeFileName =
        '${title.replaceAll(RegExp(r'[^a-zA-Z0-9_\-\.]'), '_')}_$timestamp.pdf';
    final targetFile = File('${vaultDir.path}/$safeFileName');
    await targetFile.writeAsBytes(savedBytes, flush: true);

    return DocumentModel(
      id: 'local-intel-$timestamp',
      title: title,
      fileName: safeFileName,
      fileSizeBytes: savedBytes.length,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      mimeType: 'application/pdf',
      syncStatus: SyncStatus.localOnly,
      storagePath: targetFile.path,
    );
  }

  /// Saves a `.md` markdown string directly into Local Vault as UTF-8.
  static Future<File> saveMarkdownFile(String markdown, String fileName) async {
    final vaultDir = await LocalPdfService.getLocalVaultDirectory();
    final cleanName = fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final file = File('${vaultDir.path}/${cleanName}_$timestamp.md');
    await file.writeAsString(markdown, encoding: utf8, flush: true);
    return file;
  }
}

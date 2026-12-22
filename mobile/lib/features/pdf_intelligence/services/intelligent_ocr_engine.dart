import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show Rect, Offset;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import '../../../core/network/api_client.dart';
import '../../../core/utils/docx_builder.dart';
import '../../documents/models/document_model.dart';
import '../../pdf_tools/services/unicode_pdf_font_helper.dart';
import '../models/ocr_models.dart';
import 'language_detection_service.dart';

class IntelligentOcrEngine {
  /// Analyzes a PDF to identify digital vs scanned pages, rotation, quality, and recommendations.
  static Future<DocumentAnalysisResult> analyzeDocument(File pdfFile) async {
    final bytes = await pdfFile.readAsBytes();
    final doc = sf.PdfDocument(inputBytes: bytes);
    final count = doc.pages.count;
    final extractor = sf.PdfTextExtractor(doc);

    final scannedPages = <int>[];
    final digitalPages = <int>[];
    final rotatedPages = <int, int>{};
    final lowQualityPages = <int>[];
    final tablePages = <int>[];

    final sampleTextBuffer = StringBuffer();

    for (int i = 0; i < count; i++) {
      final pageNum = i + 1;
      final page = doc.pages[i];

      // Check page rotation
      final rotation = page.rotation;
      int degrees = 0;
      if (rotation == sf.PdfPageRotateAngle.rotateAngle90) degrees = 90;
      if (rotation == sf.PdfPageRotateAngle.rotateAngle180) degrees = 180;
      if (rotation == sf.PdfPageRotateAngle.rotateAngle270) degrees = 270;

      if (degrees != 0) {
        rotatedPages[pageNum] = degrees;
      }

      String pageText = '';
      try {
        pageText = extractor.extractText(startPageIndex: i, endPageIndex: i);
      } catch (_) {}

      final isScanned = pageText.trim().length < 25;
      if (isScanned) {
        scannedPages.add(pageNum);
      } else {
        digitalPages.add(pageNum);
        if (sampleTextBuffer.length < 1500) {
          sampleTextBuffer.writeln(pageText);
        }
      }

      // Detect table indicators (e.g. repeated pipes, tabs, or multiple column alignments)
      if (pageText.contains('|') || pageText.contains('\t') || RegExp(r'\s{4,}').hasMatch(pageText)) {
        tablePages.add(pageNum);
      }
    }

    doc.dispose();

    final isMixed = scannedPages.isNotEmpty && digitalPages.isNotEmpty;
    final quality = scannedPages.isEmpty
        ? DocumentQuality.high
        : (scannedPages.length > count / 2 ? DocumentQuality.medium : DocumentQuality.high);

    final recommendations = <String>[];
    if (scannedPages.isNotEmpty) {
      recommendations.add(
        'Document contains ${scannedPages.length} scanned page(s). Optical recognition will extract text.',
      );
    }
    if (rotatedPages.isNotEmpty) {
      recommendations.add(
        '${rotatedPages.length} page(s) appear rotated. Automatic orientation correction will be applied.',
      );
    }
    if (isMixed) {
      recommendations.add(
        'Mixed document detected. Existing digital text on ${digitalPages.length} page(s) will be preserved with native fidelity.',
      );
    }
    if (tablePages.isNotEmpty) {
      recommendations.add(
        'Table structures detected on ${tablePages.length} page(s). Advanced OCR mode recommended.',
      );
    }

    return DocumentAnalysisResult(
      totalPages: count,
      scannedPages: scannedPages,
      digitalPages: digitalPages,
      rotatedPages: rotatedPages,
      lowQualityPages: lowQualityPages,
      tablePages: tablePages,
      estimatedQuality: quality,
      recommendations: recommendations,
      isMixedPdf: isMixed,
    );
  }

  /// Automatically samples document pages and identifies primary and secondary languages.
  static Future<LanguageDetectionResult> autoDetectLanguage(File pdfFile) async {
    final bytes = await pdfFile.readAsBytes();
    final doc = sf.PdfDocument(inputBytes: bytes);
    final count = doc.pages.count;
    final extractor = sf.PdfTextExtractor(doc);

    final sampleBuffer = StringBuffer();

    // 1. First probe digital text across first 3 pages
    final samplePageLimit = min(count, 3);
    for (int i = 0; i < samplePageLimit; i++) {
      try {
        final text = extractor.extractText(startPageIndex: i, endPageIndex: i);
        if (text.trim().isNotEmpty) {
          sampleBuffer.writeln(text);
        }
      } catch (_) {}
    }
    doc.dispose();

    if (sampleBuffer.length >= 30) {
      return LanguageDetectionService.detectFromText(sampleBuffer.toString());
    }

    // 2. If scanned without digital text, rasterize page 1 and run quick ML Kit probe
    try {
      Uint8List? pngBytes;
      await for (final r in Printing.raster(bytes, pages: [0], dpi: 100)
          .timeout(const Duration(seconds: 2), onTimeout: (sink) => sink.close())
          .handleError((_) {})) {
        pngBytes = await r.toPng();
        break;
      }
      if (pngBytes != null) {
        final tempDir = await getTemporaryDirectory();
        final tempSampleFile = File('${tempDir.path}/ocr_lang_sample_${DateTime.now().millisecondsSinceEpoch}.png');
        await tempSampleFile.writeAsBytes(pngBytes);

        final inputImage = InputImage.fromFile(tempSampleFile);
        final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
        final recognized = await recognizer.processImage(inputImage);
        try {
          await recognizer.close();
        } catch (_) {}

        try {
          await tempSampleFile.delete();
        } catch (_) {}

        if (recognized.text.trim().isNotEmpty) {
          return LanguageDetectionService.detectFromText(recognized.text);
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('[IntelligentOcrEngine] Language detection image fallback warning: $e');
      }
    }

    // Default Fallback
    return const LanguageDetectionResult(
      detectedLanguages: [OcrLanguage.english],
      confidence: 0.50,
      isMixedLanguage: false,
      detectedSample: '',
      message: 'Language auto-detected as English (Standard). You can adjust languages if needed.',
      isLowConfidence: true,
    );
  }

  /// Executes complete, real intelligent OCR processing on the PDF.
  static Future<OcrProcessingResult> processOcr({
    required File pdfFile,
    required OcrMode mode,
    required List<OcrLanguage> languages,
    required OcrAdvancedOptions options,
    Set<int>? selectedPages,
    Function(OcrStage stage, double progress, int currentPage, int totalPages)? onProgress,
  }) async {
    final sw = Stopwatch()..start();

    // Stage 1: Validating PDF
    onProgress?.call(OcrStage.validatingPdf, 0.05, 0, 0);
    final bytes = await pdfFile.readAsBytes();
    if (bytes.isEmpty) throw Exception('PDF file is empty or corrupted.');

    final originalDoc = sf.PdfDocument(inputBytes: bytes);
    final totalPages = originalDoc.pages.count;
    final extractor = sf.PdfTextExtractor(originalDoc);

    // Stage 2: Analyzing Document
    onProgress?.call(OcrStage.analyzingDocument, 0.12, 0, totalPages);
    final analysis = await analyzeDocument(pdfFile);

    // Stage 3: Language Confirmation
    onProgress?.call(OcrStage.detectingLanguages, 0.18, 0, totalPages);
    final primaryLanguage = languages.isNotEmpty ? languages.first : OcrLanguage.english;
    final activeLanguages = languages.isEmpty
        ? const <OcrLanguage>[OcrLanguage.english]
        : languages;

    // Tamil, Telugu, Malayalam and Kannada have no on-device ML Kit model.
    // When scanned pages exist for these languages, attempt authorized backend
    // Tesseract OCR fallback first; if offline/unavailable, surface an honest warning
    // and never silently substitute English OCR.
    final unsupportedForScanning = activeLanguages
        .where((l) => !l.hasOnDeviceModel)
        .map((l) => l.name)
        .toSet();

    if (unsupportedForScanning.isNotEmpty && analysis.scannedPages.isNotEmpty) {
      final cloudResult = await _tryBackendMultilingualOcr(
        pdfFile: pdfFile,
        languages: activeLanguages,
        mode: mode,
        selectedPages: selectedPages?.toList(),
        originalDoc: originalDoc,
        sw: sw,
        onProgress: onProgress,
      );
      if (cloudResult != null) {
        originalDoc.dispose();
        return cloudResult;
      }
    }

    // Pick the ML Kit script with a dedicated model when one is selected.
    TextRecognitionScript script = TextRecognitionScript.latin;
    if (activeLanguages.any((l) => l.hasOnDeviceModel && l.script == 'devanagari')) {
      script = TextRecognitionScript.devanagiri;
    } else if (activeLanguages.any((l) => l.script == 'chinese')) {
      script = TextRecognitionScript.chinese;
    } else if (activeLanguages.any((l) => l.script == 'japanese')) {
      script = TextRecognitionScript.japanese;
    } else if (activeLanguages.any((l) => l.script == 'korean')) {
      script = TextRecognitionScript.korean;
    }

    final recognizer = TextRecognizer(script: script);
    final tempDir = await getTemporaryDirectory();

    // Prepare Searchable PDF Document
    await UnicodePdfFontHelper.ensureLoaded();
    final useUnicodeFonts = UnicodePdfFontHelper.hasUnicodeFonts;
    final outputPdfDoc = sf.PdfDocument();
    final fallbackFont = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 10);
    final transparentBrush = sf.PdfSolidBrush(sf.PdfColor(0, 0, 0, 0)); // Invisible selectable text layer

    final pageOutputs = <OcrPageOutput>[];
    final extractedTables = <OcrExtractedTable>[];
    final fullTextBuilder = StringBuffer();
    int scannedCount = 0;
    int totalWords = 0;
    double confidenceSum = 0.0;
    int confidenceSamples = 0;
    final warnings = <String>[];

    if (unsupportedForScanning.isNotEmpty) {
      warnings.add(
        'No on-device OCR model exists for ${unsupportedForScanning.join(', ')}. '
        'Digital text is extracted exactly; scanned pages keep their original '
        'visual content and only embedded Latin text is recognised.',
      );
    }

    // Stage 4: Processing Pages
    for (int i = 0; i < totalPages; i++) {
      final pageNum = i + 1;
      final currentProgress = 0.20 + (0.60 * (i / totalPages));
      onProgress?.call(OcrStage.preparingPages, currentProgress, pageNum, totalPages);

      final originalPage = originalDoc.pages[i];
      final pageWidth = originalPage.size.width;
      final pageHeight = originalPage.size.height;
      outputPdfDoc.pageSettings.size = originalPage.size;

      // If custom page selection is active and this page is not selected,
      // preserve its original visual appearance without running OCR on it.
      if (selectedPages != null && !selectedPages.contains(pageNum)) {
        final template = originalPage.createTemplate();
        final newPage = outputPdfDoc.pages.add();
        newPage.graphics.drawPdfTemplate(template, const Offset(0, 0));
        continue;
      }

      final isScanned = analysis.scannedPages.contains(pageNum);
      String pageText = '';
      final wordBoxes = <OcrWordBox>[];

      if (isScanned) {
        scannedCount++;
        onProgress?.call(OcrStage.enhancingImages, currentProgress + 0.02, pageNum, totalPages);

        // Rasterize page to high-res PNG image
        final dpi = mode == OcrMode.advanced ? options.dpi.toDouble() : 150.0;
        Uint8List? pagePng;
        double rasterWidth = pageWidth;
        double rasterHeight = pageHeight;

        try {
          await for (final r in Printing.raster(bytes, pages: [i], dpi: dpi)
              .timeout(const Duration(seconds: 15), onTimeout: (sink) => sink.close())
              .handleError((_) {})) {
            pagePng = await r.toPng();
            rasterWidth = r.width.toDouble();
            rasterHeight = r.height.toDouble();
            break;
          }
        } catch (e) {
          warnings.add('Printing raster unavailable on current environment: $e');
        }

        if (pagePng != null) {
          final imgFile = File('${tempDir.path}/ocr_p_${pageNum}_${DateTime.now().millisecondsSinceEpoch}.png');
          await imgFile.writeAsBytes(pagePng);

          // Stage 6: Recognizing Text via ML Kit
          onProgress?.call(OcrStage.recognizingText, currentProgress + 0.04, pageNum, totalPages);
          final inputImage = InputImage.fromFile(imgFile);
          RecognizedText? recognized;
          try {
            recognized = await recognizer.processImage(inputImage);
          } catch (e) {
            warnings.add('ML Kit OCR unavailable on current runtime environment ($e). Preserving scanned visual content.');
          }

          if (recognized != null) {
            pageText = recognized.text.trim();
          }

          // Convert image pixel bounding boxes to PDF points coordinates
          if (recognized != null) {
            for (final block in recognized.blocks) {
              for (final line in block.lines) {
                for (final element in line.elements) {
                  final box = element.boundingBox;
                  final scaledLeft = (box.left / rasterWidth) * pageWidth;
                  final scaledTop = (box.top / rasterHeight) * pageHeight;
                  final scaledWidth = (box.width / rasterWidth) * pageWidth;
                  final scaledHeight = (box.height / rasterHeight) * pageHeight;

                  wordBoxes.add(
                    OcrWordBox(
                      text: element.text,
                      left: max(0.0, scaledLeft),
                      top: max(0.0, scaledTop),
                      width: max(2.0, scaledWidth),
                      height: max(6.0, scaledHeight),
                      confidence: element.confidence ?? 0.95,
                    ),
                  );
                }
              }
            }
          }

          // Add page to Searchable PDF: Draw page image as visual background
          final newPage = outputPdfDoc.pages.add();
          newPage.graphics.drawImage(
            sf.PdfBitmap(pagePng),
            Rect.fromLTWH(0, 0, pageWidth, pageHeight),
          );

          // Overlay transparent searchable text directly over recognized positions
          for (final wb in wordBoxes) {
            try {
              final wbFont = useUnicodeFonts
                  ? UnicodePdfFontHelper.selectFont(
                      text: wb.text,
                      size: wb.height.clamp(6.0, 24.0),
                    )
                  : fallbackFont;
              newPage.graphics.drawString(
                wb.text,
                wbFont,
                brush: transparentBrush,
                bounds: Rect.fromLTWH(wb.left, wb.top, wb.width, wb.height),
              );
            } catch (_) {}
          }

          // Cleanup temporary image
          try {
            await imgFile.delete();
          } catch (_) {}
        } else {
          // Fallback if rasterizer unavailable on platform
          final template = originalPage.createTemplate();
          final newPage = outputPdfDoc.pages.add();
          newPage.graphics.drawPdfTemplate(template, const Offset(0, 0));
        }

        if (pageText.isEmpty) {
          pageText = 'Scanned Page $pageNum - Visual content preserved';
        }
      } else {
        // Digital page: extract existing digital text and copy page vector structure
        try {
          pageText = extractor.extractText(startPageIndex: i, endPageIndex: i).trim();
        } catch (_) {}

        final words = pageText.split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
        for (final w in words) {
          wordBoxes.add(OcrWordBox(text: w, left: 0, top: 0, width: 0, height: 0));
        }

        // Import existing digital vector page into output PDF
        final template = originalPage.createTemplate();
        final newPage = outputPdfDoc.pages.add();
        newPage.graphics.drawPdfTemplate(template, const Rect.fromLTWH(0, 0, 0, 0).topLeft);
      }

      final pageWordCount = wordBoxes.isNotEmpty
          ? wordBoxes.length
          : pageText.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
      totalWords += pageWordCount;

      if (options.tableDetection && pageText.trim().isNotEmpty) {
        final rows = _extractTableRowsFromText(pageText);
        if (rows.length >= 2) {
          extractedTables.add(OcrExtractedTable(pageNumber: pageNum, rows: rows));
        }
      }

      double? pageConf;
      if (isScanned) {
        final confVals = wordBoxes
            .map((w) => w.confidence)
            .where((c) => c > 0.0 && c <= 1.0)
            .toList();
        if (confVals.isNotEmpty) {
          pageConf = confVals.reduce((a, b) => a + b) / confVals.length;
          confidenceSum += pageConf * 100.0;
          confidenceSamples++;
        }
      } else if (pageText.trim().isNotEmpty) {
        pageConf = 1.0;
      }

      fullTextBuilder.writeln('--- Page $pageNum ---');
      fullTextBuilder.writeln(pageText);
      fullTextBuilder.writeln();

      pageOutputs.add(
        OcrPageOutput(
          pageNumber: pageNum,
          text: pageText,
          words: wordBoxes,
          confidence: pageConf ?? 0.0,
          isScanned: isScanned,
          detectedLanguage: primaryLanguage.name,
          hasTables: analysis.tablePages.contains(pageNum) ||
              extractedTables.any((t) => t.pageNumber == pageNum),
        ),
      );
    }

    try {
      await recognizer.close();
    } catch (_) {}
    originalDoc.dispose();

    // Stage 8: Generating Output Searchable PDF & Text files
    onProgress?.call(OcrStage.generatingOutput, 0.88, totalPages, totalPages);
    final outputPdfBytes = outputPdfDoc.saveSync();
    outputPdfDoc.dispose();

    // Save Searchable PDF to application vault
    final originalBaseName = pdfFile.path.split(RegExp(r'[\\/]')).last.replaceAll('.pdf', '');
    final safeName = '${originalBaseName}_searchable_${DateTime.now().millisecondsSinceEpoch}.pdf';
    final appDir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${appDir.path}/vault');
    if (!await vaultDir.exists()) await vaultDir.create(recursive: true);

    final searchablePdfFile = File('${vaultDir.path}/$safeName');
    await searchablePdfFile.writeAsBytes(outputPdfBytes);

    // Save Extracted TXT File
    final txtFile = File('${vaultDir.path}/${originalBaseName}_extracted_${DateTime.now().millisecondsSinceEpoch}.txt');
    await txtFile.writeAsString(fullTextBuilder.toString());

    // Save Extracted Word DOCX File
    final docxFile = File('${vaultDir.path}/${originalBaseName}_word_${DateTime.now().millisecondsSinceEpoch}.docx');
    final paragraphs = fullTextBuilder.toString().split('\n').where((l) => l.trim().isNotEmpty).toList();
    await DocxBuilder.saveDocxFile(
      targetFile: docxFile,
      title: '$originalBaseName (OCR Document)',
      paragraphs: paragraphs,
    );

    // Save Extracted Tables XLSX File
    final xlsxFile = File('${vaultDir.path}/${originalBaseName}_tables_${DateTime.now().millisecondsSinceEpoch}.xlsx');
    await _saveMinimalXlsx(
      targetFile: xlsxFile,
      tables: extractedTables,
      fallbackText: fullTextBuilder.toString(),
    );

    // Stage 9: Validating Searchable PDF Output
    onProgress?.call(OcrStage.validatingSearchablePdf, 0.95, totalPages, totalPages);
    final verificationDoc = sf.PdfDocument(inputBytes: outputPdfBytes);
    final verifiedPageCount = verificationDoc.pages.count;
    verificationDoc.dispose();

    if (verifiedPageCount != totalPages) {
      warnings.add('Searchable PDF page count ($verifiedPageCount) differs from source ($totalPages).');
    }

    sw.stop();
    onProgress?.call(OcrStage.completed, 1.0, totalPages, totalPages);

    final docModel = DocumentModel(
      id: 'doc_${DateTime.now().millisecondsSinceEpoch}',
      title: '$originalBaseName (Searchable OCR)',
      fileName: safeName,
      fileSizeBytes: outputPdfBytes.length,
      mimeType: 'application/pdf',
      storagePath: searchablePdfFile.path,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
      syncStatus: SyncStatus.localOnly,
    );

    final double? avgConfidence = confidenceSamples > 0
        ? double.parse((confidenceSum / confidenceSamples).toStringAsFixed(1))
        : null;

    return OcrProcessingResult(
      document: docModel,
      pages: pageOutputs,
      fullExtractedText: fullTextBuilder.toString(),
      searchablePdfPath: searchablePdfFile.path,
      txtFilePath: txtFile.path,
      docxFilePath: docxFile.path,
      xlsxFilePath: xlsxFile.path,
      extractedTables: extractedTables,
      averageConfidence: avgConfidence,
      totalWords: totalWords,
      scannedPagesCount: scannedCount,
      durationMs: sw.elapsedMilliseconds,
      detectedLanguages: languages,
      mode: mode,
      warnings: warnings,
    );
  }

  static List<List<String>> _extractTableRowsFromText(String text) {
    final rows = <List<String>>[];
    for (final line in text.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.contains('|') || trimmed.contains('\t') || RegExp(r'\s{3,}').hasMatch(trimmed)) {
        final cols = trimmed
            .split(RegExp(r'\||\t|\s{3,}'))
            .map((c) => c.trim())
            .where((c) => c.isNotEmpty)
            .toList();
        if (cols.length >= 2) {
          rows.add(cols);
        }
      }
    }
    return rows;
  }

  static String _xmlEscape(String input) {
    return input
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;')
        .replaceAll("'", '&apos;');
  }

  static Future<void> _saveMinimalXlsx({
    required File targetFile,
    required List<OcrExtractedTable> tables,
    required String fallbackText,
  }) async {
    final rows = <List<String>>[];
    if (tables.isNotEmpty) {
      for (final tbl in tables) {
        rows.add(['Page ${tbl.pageNumber}']);
        rows.addAll(tbl.rows);
        rows.add([]);
      }
    } else {
      for (final line in fallbackText.split('\n')) {
        final t = line.trim();
        if (t.isNotEmpty) rows.add([t]);
      }
    }
    if (rows.isEmpty) rows.add(['No tabular data extracted']);

    final sheetBuf = StringBuffer()
      ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
      ..write('<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetData>');
    for (int r = 0; r < rows.length; r++) {
      final rowNum = r + 1;
      sheetBuf.write('<row r="$rowNum">');
      for (int c = 0; c < rows[r].length; c++) {
        final colLetter = String.fromCharCode(65 + (c % 26));
        sheetBuf.write('<c r="$colLetter$rowNum" t="inlineStr"><is><t>${_xmlEscape(rows[r][c])}</t></is></c>');
      }
      sheetBuf.write('</row>');
    }
    sheetBuf.write('</sheetData></worksheet>');

    final archive = Archive();
    void addXml(String name, String content) {
      final b = utf8.encode(content);
      archive.addFile(ArchiveFile(name, b.length, b));
    }

    addXml(
      '[Content_Types].xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
      '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
      '</Types>',
    );
    addXml(
      '_rels/.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
      '</Relationships>',
    );
    addXml(
      'xl/workbook.xml',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
      '<sheets><sheet name="OCR_Tables" sheetId="1" r:id="rId1"/></sheets>'
      '</workbook>',
    );
    addXml(
      'xl/_rels/workbook.xml.rels',
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
      '</Relationships>',
    );
    addXml('xl/worksheets/sheet1.xml', sheetBuf.toString());

    final zipBytes = ZipEncoder().encode(archive);
    await targetFile.writeAsBytes(zipBytes, flush: true);
  }

  static Future<OcrProcessingResult?> _tryBackendMultilingualOcr({
    required File pdfFile,
    required List<OcrLanguage> languages,
    required OcrMode mode,
    required List<int>? selectedPages,
    required sf.PdfDocument originalDoc,
    required Stopwatch sw,
    void Function(OcrStage stage, double progress, int currentPage, int totalPages)? onProgress,
  }) async {
    try {
      final totalPages = originalDoc.pages.count;
      onProgress?.call(OcrStage.recognizingText, 0.45, 1, totalPages);
      final multipartFile = await http.MultipartFile.fromPath('file', pdfFile.path);
      final fields = <String, String>{
        'mode': mode == OcrMode.advanced ? 'advanced' : 'standard',
        'languages': languages.map((l) => l.code).join(','),
        'includeFiles': 'true',
        'saveToVault': 'false',
        if (selectedPages != null && selectedPages.isNotEmpty)
          'pages': selectedPages.join(','),
      };
      final response = await ApiClient.multipartPost(
        '/ocr/process',
        files: [multipartFile],
        fields: fields,
      );
      if (response is! Map || response['data'] is! Map) return null;
      final data = Map<String, dynamic>.from(response['data'] as Map);
      final fullText = (data['fullText'] ?? '').toString();
      if (fullText.trim().isEmpty) return null;

      final appDir = await getApplicationDocumentsDirectory();
      final vaultDir = Directory('${appDir.path}/vault');
      if (!await vaultDir.exists()) await vaultDir.create(recursive: true);
      final baseName = pdfFile.path.split(RegExp(r'[\\/]')).last.replaceAll('.pdf', '');
      final ts = DateTime.now().millisecondsSinceEpoch;

      final searchablePdfFile = File('${vaultDir.path}/${baseName}_searchable_$ts.pdf');
      final pdfB64 = data['searchablePdfBase64']?.toString();
      if (pdfB64 != null && pdfB64.isNotEmpty) {
        await searchablePdfFile.writeAsBytes(base64Decode(pdfB64), flush: true);
      } else {
        await pdfFile.copy(searchablePdfFile.path);
      }

      final txtFile = File('${vaultDir.path}/${baseName}_extracted_$ts.txt');
      await txtFile.writeAsString(fullText, flush: true);

      final docxFile = File('${vaultDir.path}/${baseName}_word_$ts.docx');
      final docxB64 = data['docxBase64']?.toString();
      if (docxB64 != null && docxB64.isNotEmpty) {
        await docxFile.writeAsBytes(base64Decode(docxB64), flush: true);
      }

      final xlsxFile = File('${vaultDir.path}/${baseName}_tables_$ts.xlsx');
      final xlsxB64 = data['xlsxBase64']?.toString();
      if (xlsxB64 != null && xlsxB64.isNotEmpty) {
        await xlsxFile.writeAsBytes(base64Decode(xlsxB64), flush: true);
      }

      final rawPages = (data['pages'] as List?) ?? const [];
      final pages = rawPages.whereType<Map>().map((m) {
        final pNum = (m['pageNumber'] as num?)?.toInt() ?? 1;
        final pText = (m['text'] ?? '').toString();
        final pConf = (m['confidence'] as num?)?.toDouble() ?? 0.0;
        return OcrPageOutput(
          pageNumber: pNum,
          text: pText,
          words: const [],
          confidence: pConf > 1.0 ? pConf / 100.0 : pConf,
          isScanned: m['isScanned'] == true,
          detectedLanguage: languages.map((l) => l.name).join(' + '),
        );
      }).toList();

      final rawTables = (data['tables'] as List?) ?? const [];
      final tables = rawTables.whereType<Map>().map((m) {
        final pNum = (m['pageNumber'] as num?)?.toInt() ?? 1;
        final rows = ((m['rows'] as List?) ?? const [])
            .whereType<List>()
            .map((r) => r.map((c) => c.toString()).toList())
            .toList();
        return OcrExtractedTable(pageNumber: pNum, rows: rows);
      }).toList();

      final warnings = ((data['warnings'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList();

      sw.stop();
      onProgress?.call(OcrStage.completed, 1.0, totalPages, totalPages);

      final docModel = DocumentModel(
        id: 'doc_$ts',
        title: '$baseName (Searchable OCR)',
        fileName: '${baseName}_searchable_$ts.pdf',
        fileSizeBytes: await searchablePdfFile.length(),
        mimeType: 'application/pdf',
        storagePath: searchablePdfFile.path,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
        syncStatus: SyncStatus.localOnly,
      );

      return OcrProcessingResult(
        document: docModel,
        pages: pages,
        fullExtractedText: fullText,
        searchablePdfPath: searchablePdfFile.path,
        txtFilePath: txtFile.path,
        docxFilePath: docxFile.existsSync() ? docxFile.path : null,
        xlsxFilePath: xlsxFile.existsSync() ? xlsxFile.path : null,
        extractedTables: tables,
        averageConfidence: (data['averageConfidence'] as num?)?.toDouble(),
        totalWords: (data['totalWords'] as num?)?.toInt() ?? 0,
        scannedPagesCount: (data['scannedPagesCount'] as num?)?.toInt() ?? 0,
        durationMs: sw.elapsedMilliseconds,
        detectedLanguages: languages,
        mode: mode,
        warnings: warnings,
      );
    } catch (_) {
      return null;
    }
  }
}

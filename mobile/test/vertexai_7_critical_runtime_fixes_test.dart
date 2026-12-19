import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'package:vertexdoxs/core/constants/file_type_registry.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/tool_config_prompt_card.dart';
import 'package:vertexdoxs/features/pdf_tools/models/compress_pdf_config.dart';
import 'package:vertexdoxs/features/pdf_tools/services/compress_pdf_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/document_conversion_engine.dart';

class _TestPathProvider extends PathProviderPlatform {
  final String rootPath;
  _TestPathProvider(this.rootPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => rootPath;

  @override
  Future<String?> getTemporaryPath() async => rootPath;
}

Future<File> _createImageHeavyPdf(
  Directory dir,
  String name, {
  required int targetApproxBytes,
  int pageCount = 6,
}) async {
  final doc = sf.PdfDocument();
  final perPageBudget = (targetApproxBytes / pageCount).round();
  // Create noisy/textured RGB images so JPEG compression has realistic work
  final dim = perPageBudget > 1200000
      ? 1000
      : (perPageBudget > 600000 ? 780 : 620);

  for (int p = 0; p < pageCount; p++) {
    final image = img.Image(width: dim, height: dim);
    for (int y = 0; y < dim; y += 2) {
      for (int x = 0; x < dim; x += 2) {
        final r = ((x * 13 + y * 7 + p * 41) % 256);
        final g = ((x * 5 + y * 19 + p * 23) % 256);
        final b = ((x * 11 + y * 3 + p * 59) % 256);
        image.setPixelRgb(x, y, r, g, b);
        if (x + 1 < dim) image.setPixelRgb(x + 1, y, r, g, b);
        if (y + 1 < dim) image.setPixelRgb(x, y + 1, r, g, b);
        if (x + 1 < dim && y + 1 < dim) image.setPixelRgb(x + 1, y + 1, r, g, b);
      }
    }
    final jpgBytes = img.encodeJpg(image, quality: 98);
    final page = doc.pages.add();
    final bmp = sf.PdfBitmap(Uint8List.fromList(jpgBytes));
    page.graphics.drawImage(
      bmp,
      Rect.fromLTWH(0, 0, page.getClientSize().width, page.getClientSize().height),
    );
  }
  final out = File('${dir.path}/$name');
  await out.writeAsBytes(doc.saveSync(), flush: true);
  doc.dispose();
  return out;
}

Future<File> _createMultiPageTextPdf(Directory dir, String name, int pages) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14);
  for (int i = 1; i <= pages; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      'Page $i content for Vertex Docs testing',
      font,
      bounds: const Rect.fromLTWH(40, 40, 400, 40),
    );
  }
  final out = File('${dir.path}/$name');
  await out.writeAsBytes(doc.saveSync(), flush: true);
  doc.dispose();
  return out;
}

File _createZipFromMap(Directory dir, String name, Map<String, List<int>> files) {
  final archive = Archive();
  files.forEach((entryName, data) {
    archive.addFile(ArchiveFile(entryName, data.length, data));
  });
  final encoded = ZipEncoder().encode(archive);
  final out = File('${dir.path}/$name');
  out.writeAsBytesSync(encoded, flush: true);
  return out;
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertex_7_fixes_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir.path);
  });

  tearDownAll(() async {
    try {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('1. Compress PDF – Target-Based Compression', () {
    test('Natural language compress target parsing (KB & MB, int & decimal)', () {
      final cases = <String, int>{
        'Compress this PDF to 50 KB.': 50 * 1024,
        'Compress this PDF to 100 KB.': 100 * 1024,
        'Compress this PDF to 500 KB.': 500 * 1024,
        'Compress this PDF to 750 KB.': 750 * 1024,
        'Compress this PDF to 1 MB.': 1024 * 1024,
        'Compress this PDF to 2.5 MB.': (2.5 * 1024 * 1024).round(),
        'Compress this PDF to 3 MB.': 3 * 1024 * 1024,
        'Compress this PDF to 5 MB.': 5 * 1024 * 1024,
      };
      cases.forEach((prompt, expectedBytes) {
        final intent = AiToolOrchestrator.detectIntent(prompt);
        expect(intent, isNotNull, reason: 'Failed to detect intent for: $prompt');
        expect(intent!.toolId, 'pdf_compress');
        expect(intent.params['prefillTargetSizeBytes'], expectedBytes);
      });
    });

    test(
      'Iterative compression on real PDFs across target sizes',
      timeout: const Timeout(Duration(minutes: 3)),
      () async {
      final largePdf = await _createImageHeavyPdf(
        tempDir,
        'large_10mb.pdf',
        targetApproxBytes: 10 * 1024 * 1024,
        pageCount: 10,
      );
      final medPdf = await _createImageHeavyPdf(
        tempDir,
        'med_5mb.pdf',
        targetApproxBytes: 5 * 1024 * 1024,
        pageCount: 6,
      );
      final smallPdf = await _createImageHeavyPdf(
        tempDir,
        'small_2mb.pdf',
        targetApproxBytes: 2 * 1024 * 1024,
        pageCount: 4,
      );

      final scenarios = <({File file, int targetBytes, String label})>[
        (file: largePdf, targetBytes: 3 * 1024 * 1024, label: 'Large -> 3 MB'),
        (file: largePdf, targetBytes: 1 * 1024 * 1024, label: 'Large -> 1 MB'),
        (file: medPdf, targetBytes: 500 * 1024, label: 'Medium -> 500 KB'),
        (file: medPdf, targetBytes: 50 * 1024, label: 'Medium -> 50 KB (extreme)'),
        (file: smallPdf, targetBytes: 250 * 1024, label: 'Small -> 250 KB'),
        (file: largePdf, targetBytes: (2.5 * 1024 * 1024).round(), label: 'Large -> 2.5 MB'),
      ];

      for (final s in scenarios) {
        final res = await CompressPdfEngine.executeSmartCompression(
          file: s.file,
          config: CompressPdfConfig(
            preset: CompressionPreset.high,
            targetSizeBytes: s.targetBytes,
          ),
        );
        // Verify valid output PDF
        final checkDoc = sf.PdfDocument(inputBytes: await res.outputFile.readAsBytes());
        expect(checkDoc.pages.count, greaterThan(0));
        checkDoc.dispose();

        // targetMet must strictly match actual file size <= targetBytes
        expect(res.targetMet, equals(res.compressedSizeBytes <= s.targetBytes));
        expect(res.compressedSizeBytes, lessThanOrEqualTo(res.originalSizeBytes));

        // ignore: avoid_print
        print(
          '[COMPRESS] ${s.label}: orig=${res.originalSizeBytes}B, target=${s.targetBytes}B, '
          'actual=${res.compressedSizeBytes}B, saved=${res.reductionPercentage}%, targetMet=${res.targetMet}',
        );
      }
    });

    test('Target >= original size explains compression is unnecessary', () async {
      final tiny = await _createMultiPageTextPdf(tempDir, 'tiny.pdf', 2);
      final origSize = tiny.lengthSync();
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: tiny,
        params: {
          'confirmed': true,
          'targetSizeBytes': origSize + 500000,
        },
      );
      expect(res.success, isTrue);
      expect(res.targetMet, isTrue);
      expect(res.outputFileSize, equals(origSize));
      expect(res.completionMessage.toLowerCase(), contains('unnecessary'));
    });
  });

  group('2. Add Watermark – Alignment and Execution', () {
    test('Stamps text watermark at middleLeft, middleRight, and center', () async {
      final pdf = await _createMultiPageTextPdf(tempDir, 'wm_src.pdf', 3);
      for (final pos in ['middleLeft', 'middleRight', 'center', 'topLeft', 'bottomRight']) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_watermark',
          inputFile: pdf,
          params: {
            'confirmed': true,
            'isImage': false,
            'text': 'CONFIDENTIAL',
            'fontFamily': 'helvetica',
            'fontSize': 36.0,
            'opacity': 0.35,
            'rotation': -45.0,
            'position': pos,
            'colorValue': 0xFF10B981,
            'pages': [1, 3],
          },
        );
        expect(res.success, isTrue, reason: 'Watermark failed for $pos: ${res.errorMessage}');
        expect(File(res.outputFilePath!).existsSync(), isTrue);
        final outDoc = sf.PdfDocument(inputBytes: await File(res.outputFilePath!).readAsBytes());
        expect(outDoc.pages.count, 3);
        outDoc.dispose();
      }
    });
  });

  group('3. Create Bookmarks – Intent, Nesting, and Verification', () {
    test('Detects natural language bookmark prompts', () {
      for (final p in [
        'Create bookmarks in this PDF.',
        'Add bookmarks to selected pages.',
        'Add a bookmark to page 3.',
        'Create chapter bookmarks.',
      ]) {
        final intent = AiToolOrchestrator.detectIntent(p);
        expect(intent, isNotNull, reason: 'Failed for: $p');
        expect(intent!.toolId, 'pdf_create_bookmarks');
      }
      final p3 = AiToolOrchestrator.detectIntent('Add a bookmark to page 3.');
      expect(p3!.params['prefillPage'], 3);
    });

    test('Embeds flat and nested bookmarks and verifies them in reopened PDF', () async {
      final pdf = await _createMultiPageTextPdf(tempDir, 'bm_src.pdf', 5);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_create_bookmarks',
        inputFile: pdf,
        params: {
          'confirmed': true,
          'bookmarks': [
            {
              'title': 'Chapter 1',
              'pageNumber': 1,
              'children': [
                {'title': 'Section 1.1', 'pageNumber': 2},
              ],
            },
            {'title': 'Chapter 2', 'pageNumber': 4},
          ],
        },
      );
      expect(res.success, isTrue);
      final outBytes = await File(res.outputFilePath!).readAsBytes();
      final reopened = sf.PdfDocument(inputBytes: outBytes);
      expect(reopened.bookmarks.count, 2);
      expect(reopened.bookmarks[0].title, 'Chapter 1');
      expect(reopened.bookmarks[0].count, 1);
      expect(reopened.bookmarks[0][0].title, 'Section 1.1');
      expect(reopened.bookmarks[1].title, 'Chapter 2');
      reopened.dispose();
    });
  });

  group('4. ZIP to PDF – MIME, Inspection, and Conversion', () {
    test('FileTypeRegistry registers ZIP, ODT, ODS, ODP MIME types', () {
      expect(FileTypeRegistry.getMimeType('archive.zip'), 'application/zip');
      expect(FileTypeRegistry.getMimeType('doc.odt'), 'application/vnd.oasis.opendocument.text');
      expect(FileTypeRegistry.getMimeType('sheet.ods'), 'application/vnd.oasis.opendocument.spreadsheet');
      expect(FileTypeRegistry.getMimeType('deck.odp'), 'application/vnd.oasis.opendocument.presentation');
    });

    test('Converts real ZIP containing PNG, PDF, TXT, and skips unsupported', () async {
      final innerPdf = await _createMultiPageTextPdf(tempDir, 'inner.pdf', 2);
      final pngImg = img.Image(width: 120, height: 80);
      img.fill(pngImg, color: img.ColorRgb8(0, 143, 69));
      final pngBytes = img.encodePng(pngImg);

      final zipFile = _createZipFromMap(tempDir, 'bundle.zip', {
        '01_cover.png': pngBytes,
        '02_doc.pdf': await innerPdf.readAsBytes(),
        '03_notes.txt': utf8.encode('Hello from ZIP\nLine 2'),
        '04_ignored.xyz': utf8.encode('unsupported'),
      });

      final entries = await DocumentConversionEngine.inspectZipArchive(zipFile);
      expect(entries.length, 4);
      expect(entries.where((e) => e.isSupported).length, 3);

      final res = await DocumentConversionEngine.convertZipToPdf(file: zipFile);
      expect(res.pageCount, 4); // 1 PNG + 2 PDF + 1 TXT
      final outFile = File(res.document.storagePath!);
      expect(outFile.existsSync(), isTrue);
      final reopened = sf.PdfDocument(inputBytes: await outFile.readAsBytes());
      expect(reopened.pages.count, 4);
      reopened.dispose();
    });
  });

  group('5. ODT to PDF – Real OpenDocument Text Conversion', () {
    test('Converts real ODT with headings, paragraphs, Tamil text, and table', () async {
      const contentXml = '''<?xml version="1.0" encoding="UTF-8"?>
<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"
  xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"
  xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0">
  <office:body>
    <office:text>
      <text:h text:outline-level="1">Project Report Title</text:h>
      <text:p>This is the first paragraph in English.</text:p>
      <text:p>தமிழ் ஆவணம் சோதனை</text:p>
      <table:table>
        <table:table-row>
          <table:table-cell><text:p>Item</text:p></table:table-cell>
          <table:table-cell><text:p>Status</text:p></table:table-cell>
        </table:table-row>
        <table:table-row>
          <table:table-cell><text:p>ODT Engine</text:p></table:table-cell>
          <table:table-cell><text:p>Verified</text:p></table:table-cell>
        </table:table-row>
      </table:table>
    </office:text>
  </office:body>
</office:document-content>''';

      final odtFile = _createZipFromMap(tempDir, 'sample.odt', {
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.text'),
        'content.xml': utf8.encode(contentXml),
      });

      final res = await DocumentConversionEngine.convertOdtToPdf(file: odtFile);
      final outFile = File(res.document.storagePath!);
      expect(outFile.existsSync(), isTrue);
      final reopened = sf.PdfDocument(inputBytes: await outFile.readAsBytes());
      expect(reopened.pages.count, greaterThanOrEqualTo(1));
      final extracted = sf.PdfTextExtractor(reopened).extractText();
      expect(extracted, contains('Project Report Title'));
      expect(extracted, contains('ODT Engine'));
      reopened.dispose();
    });
  });

  group('6. ODS to PDF – Real OpenDocument Spreadsheet Conversion', () {
    test('Converts real multi-sheet ODS to PDF', () async {
      const contentXml = '''<?xml version="1.0" encoding="UTF-8"?>
<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"
  xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0"
  xmlns:table="urn:oasis:names:tc:opendocument:xmlns:table:1.0">
  <office:body>
    <office:spreadsheet>
      <table:table table:name="Sales">
        <table:table-row>
          <table:table-cell><text:p>Region</text:p></table:table-cell>
          <table:table-cell><text:p>Revenue</text:p></table:table-cell>
        </table:table-row>
        <table:table-row>
          <table:table-cell><text:p>South</text:p></table:table-cell>
          <table:table-cell office:value="45000"><text:p>45000</text:p></table:table-cell>
        </table:table-row>
      </table:table>
      <table:table table:name="Inventory">
        <table:table-row>
          <table:table-cell><text:p>SKU</text:p></table:table-cell>
          <table:table-cell><text:p>Qty</text:p></table:table-cell>
        </table:table-row>
        <table:table-row>
          <table:table-cell><text:p>VTX-01</text:p></table:table-cell>
          <table:table-cell><text:p>120</text:p></table:table-cell>
        </table:table-row>
      </table:table>
    </office:spreadsheet>
  </office:body>
</office:document-content>''';

      final odsFile = _createZipFromMap(tempDir, 'report.ods', {
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.spreadsheet'),
        'content.xml': utf8.encode(contentXml),
      });

      final sheets = await DocumentConversionEngine.inspectOdsFile(odsFile);
      expect(sheets.map((s) => s.name), ['Sales', 'Inventory']);

      final res = await DocumentConversionEngine.convertOdsToPdf(file: odsFile);
      final outFile = File(res.document.storagePath!);
      expect(outFile.existsSync(), isTrue);
      final reopened = sf.PdfDocument(inputBytes: await outFile.readAsBytes());
      expect(reopened.pages.count, 2);
      final extracted = sf.PdfTextExtractor(reopened).extractText();
      expect(extracted, contains('Sales'));
      expect(extracted, contains('Inventory'));
      expect(extracted, contains('VTX-01'));
      reopened.dispose();
    });
  });

  group('7. ODP to PDF – Real OpenDocument Presentation Conversion', () {
    test('Converts real 3-slide ODP to 3-page PDF', () async {
      const contentXml = '''<?xml version="1.0" encoding="UTF-8"?>
<office:document-content xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0"
  xmlns:draw="urn:oasis:names:tc:opendocument:xmlns:drawing:1.0"
  xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0">
  <office:body>
    <office:presentation>
      <draw:page draw:name="page1">
        <draw:frame><draw:text-box><text:p>Slide One Title</text:p><text:p>Bullet A</text:p></draw:text-box></draw:frame>
      </draw:page>
      <draw:page draw:name="page2">
        <draw:frame><draw:text-box><text:p>Slide Two Title</text:p><text:p>Bullet B</text:p></draw:text-box></draw:frame>
      </draw:page>
      <draw:page draw:name="page3">
        <draw:frame><draw:text-box><text:p>Slide Three Title</text:p><text:p>Summary</text:p></draw:text-box></draw:frame>
      </draw:page>
    </office:presentation>
  </office:body>
</office:document-content>''';

      final odpFile = _createZipFromMap(tempDir, 'slides.odp', {
        'mimetype': utf8.encode('application/vnd.oasis.opendocument.presentation'),
        'content.xml': utf8.encode(contentXml),
      });

      final res = await DocumentConversionEngine.convertOdpToPdf(file: odpFile);
      expect(res.pageCount, 3);
      final outFile = File(res.document.storagePath!);
      expect(outFile.existsSync(), isTrue);
      final reopened = sf.PdfDocument(inputBytes: await outFile.readAsBytes());
      expect(reopened.pages.count, 3);
      final extracted = sf.PdfTextExtractor(reopened).extractText();
      expect(extracted, contains('Slide One Title'));
      expect(extracted, contains('Slide Two Title'));
      expect(extracted, contains('Slide Three Title'));
      reopened.dispose();
    });
  });

  group('8. Chatbot Configuration Card Widget & Overflow Verification', () {
    testWidgets('Watermark card renders without overflow at 320px and confirms', (tester) async {
      final pdf = await tester.runAsync(() => _createMultiPageTextPdf(tempDir, 'wm_widget.pdf', 2));
      Map<String, dynamic>? confirmedParams;

      await tester.binding.setSurfaceSize(const Size(320, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ToolConfigPromptCard(
                toolId: 'pdf_watermark',
                toolName: 'Watermark PDF',
                filePath: pdf!.path,
                fileName: 'wm_widget.pdf',
                originalSizeBytes: pdf.lengthSync(),
                onConfirm: (params, _) => confirmedParams = params,
                onCancel: () {},
              ),
            ),
          ),
        ),
      );
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        if (find.text('Watermark Text').evaluate().isNotEmpty) break;
      }

      final wmBtn = find.text('Confirm & Add Watermark');
      expect(wmBtn, findsOneWidget);
      await tester.ensureVisible(wmBtn);
      await tester.pump();
      await tester.tap(wmBtn);
      await tester.pump();
      expect(confirmedParams, isNotNull);
      expect(confirmedParams!['confirmed'], isTrue);
      expect(confirmedParams!['text'], 'CONFIDENTIAL');
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('Create Bookmarks card renders without overflow at 320px and confirms', (tester) async {
      final pdf = await tester.runAsync(() => _createMultiPageTextPdf(tempDir, 'bm_widget.pdf', 3));
      Map<String, dynamic>? confirmedParams;

      await tester.binding.setSurfaceSize(const Size(320, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ToolConfigPromptCard(
                toolId: 'pdf_create_bookmarks',
                toolName: 'Create Bookmarks',
                filePath: pdf!.path,
                fileName: 'bm_widget.pdf',
                originalSizeBytes: pdf.lengthSync(),
                onConfirm: (params, _) => confirmedParams = params,
                onCancel: () {},
              ),
            ),
          ),
        ),
      );
      for (int i = 0; i < 10; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 100)));
        await tester.pump();
        if (find.text('Bookmark Title').evaluate().isNotEmpty) break;
      }

      await tester.enterText(find.widgetWithText(TextField, 'Bookmark Title'), 'Intro');
      await tester.enterText(find.widgetWithText(TextField, 'Page'), '2');
      final addBtn = find.text('Add');
      await tester.ensureVisible(addBtn);
      await tester.tap(addBtn);
      await tester.pump();

      final createBtn = find.text('Create Bookmarks (1)');
      expect(createBtn, findsOneWidget);
      await tester.ensureVisible(createBtn);
      await tester.pump();
      await tester.tap(createBtn);
      await tester.pump();
      expect(confirmedParams, isNotNull);
      expect(confirmedParams!['confirmed'], isTrue);
      expect((confirmedParams!['bookmarks'] as List).length, 1);
      await tester.pump(const Duration(seconds: 4));
    });
  });
}

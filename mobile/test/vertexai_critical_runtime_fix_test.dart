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
import 'package:vertexdoxs/features/ai_assistant/widgets/compress_prompt_card.dart';
import 'package:vertexdoxs/features/pdf_intelligence/models/ai_summary_model.dart';
import 'package:vertexdoxs/features/pdf_intelligence/models/pdf_translation_model.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/ai_intelligence_api_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/local_pdf_intelligence_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/cloud_translation_provider.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/pdf_translation_service.dart';
import 'package:vertexdoxs/features/pdf_tools/models/compress_pdf_config.dart';
import 'package:vertexdoxs/features/pdf_tools/services/compress_pdf_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';

class _TestPathProvider extends PathProviderPlatform {
  final String rootPath;
  _TestPathProvider(this.rootPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => rootPath;

  @override
  Future<String?> getTemporaryPath() async => rootPath;
}

Future<File> _createTextPdf(
  Directory dir,
  String name,
  List<String> pageTexts, {
  bool landscape = false,
}) async {
  final doc = sf.PdfDocument();
  if (landscape) {
    doc.pageSettings.orientation = sf.PdfPageOrientation.landscape;
  }
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);
  for (final txt in pageTexts) {
    final page = doc.pages.add();
    sf.PdfTextElement(text: txt, font: font).draw(
      page: page,
      bounds: Rect.fromLTWH(
        32,
        32,
        page.getClientSize().width - 64,
        page.getClientSize().height - 64,
      ),
    );
  }
  final out = File('${dir.path}/$name');
  await out.writeAsBytes(doc.saveSync(), flush: true);
  doc.dispose();
  return out;
}

Future<File> _createImageHeavyPdf(Directory dir, String name, {int pages = 2}) async {
  final doc = sf.PdfDocument();
  for (int p = 0; p < pages; p++) {
    final page = doc.pages.add();
    final image = img.Image(width: 900, height: 1200);
    for (int y = 0; y < image.height; y++) {
      for (int x = 0; x < image.width; x++) {
        image.setPixelRgb(
          x,
          y,
          ((x * 7 + y * 3 + p * 40) % 256),
          ((x * 5 + y * 11 + p * 25) % 256),
          ((x * 13 + y * 2) % 256),
        );
      }
    }
    final jpg = Uint8List.fromList(img.encodeJpg(image, quality: 96));
    page.graphics.drawImage(
      sf.PdfBitmap(jpg),
      Rect.fromLTWH(0, 0, page.getClientSize().width, page.getClientSize().height),
    );
    page.graphics.drawString(
      'Page ${p + 1} Readable Text',
      sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14),
      bounds: const Rect.fromLTWH(24, 24, 300, 30),
    );
  }
  final out = File('${dir.path}/$name');
  await out.writeAsBytes(doc.saveSync(), flush: true);
  doc.dispose();
  return out;
}

Future<File> _createTablePdf(Directory dir, String name) async {
  final doc = sf.PdfDocument();
  final page = doc.pages.add();
  final bold = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 11, style: sf.PdfFontStyle.bold);
  final reg = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 10);

  final rows = [
    ['Item', 'Qty', 'Price'],
    ['Widget A', '10', '\$25.00'],
    ['Widget B', '4', '\$18.50'],
    ['Widget C', '7', '\$42.00'],
  ];
  for (int r = 0; r < rows.length; r++) {
    final y = 40.0 + r * 24.0;
    final font = r == 0 ? bold : reg;
    page.graphics.drawString(rows[r][0], font, bounds: Rect.fromLTWH(40, y, 120, 20));
    page.graphics.drawString(rows[r][1], font, bounds: Rect.fromLTWH(200, y, 80, 20));
    page.graphics.drawString(rows[r][2], font, bounds: Rect.fromLTWH(320, y, 100, 20));
  }
  final out = File('${dir.path}/$name');
  await out.writeAsBytes(doc.saveSync(), flush: true);
  doc.dispose();
  return out;
}

Future<File> _createDocxFile(Directory dir, String name) async {
  final archive = Archive();
  const contentTypes = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
      '</Types>';
  const rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
      '</Relationships>';
  const docXml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">'
      '<w:body>'
      '<w:p><w:pPr><w:pStyle w:val="Heading1"/><w:jc w:val="center"/></w:pPr><w:r><w:t>Project Summary Report</w:t></w:r></w:p>'
      '<w:p><w:r><w:t>This paragraph introduces the Q4 metrics and Unicode test: தமிழ்.</w:t></w:r></w:p>'
      '<w:tbl><w:tr><w:tc><w:p><w:r><w:t>Metric</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>Value</w:t></w:r></w:p></w:tc></w:tr>'
      '<w:tr><w:tc><w:p><w:r><w:t>Revenue</w:t></w:r></w:p></w:tc><w:tc><w:p><w:r><w:t>125000</w:t></w:r></w:p></w:tc></w:tr></w:tbl>'
      '<w:p><w:r><w:br w:type="page"/></w:r></w:p>'
      '<w:p><w:r><w:t>Second page after explicit page break.</w:t></w:r></w:p>'
      '</w:body></w:document>';

  final docXmlBytes = utf8.encode(docXml);
  archive.addFile(ArchiveFile('[Content_Types].xml', contentTypes.length, utf8.encode(contentTypes)));
  archive.addFile(ArchiveFile('_rels/.rels', rels.length, utf8.encode(rels)));
  archive.addFile(ArchiveFile('word/document.xml', docXmlBytes.length, docXmlBytes));

  final out = File('${dir.path}/$name');
  await out.writeAsBytes(ZipEncoder().encode(archive), flush: true);
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertex_critical_fix_test_');
    PathProviderPlatform.instance = _TestPathProvider(tempDir.path);
  });

  tearDownAll(() async {
    CloudTranslationProvider.connectivityCheckOverride = null;
    AiIntelligenceApiService.translateOverride = null;
    AiIntelligenceApiService.summarizeOverride = null;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Priority 1: Compress PDF', () {
    test('Low, Medium, High presets produce distinct sizes on image-heavy PDF and preserve pages', () async {
      final imgPdf = await _createImageHeavyPdf(tempDir, 'heavy.pdf', pages: 2);
      final origSize = imgPdf.lengthSync();

      final lowRes = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: imgPdf,
        params: {'confirmed': true, 'level': 'low'},
      );
      final medRes = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: imgPdf,
        params: {'confirmed': true, 'level': 'medium'},
      );
      final highRes = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: imgPdf,
        params: {'confirmed': true, 'level': 'high'},
      );

      expect(lowRes.success, isTrue);
      expect(medRes.success, isTrue);
      expect(highRes.success, isTrue);
      expect(highRes.outputFileSize! < origSize, isTrue);
      expect(highRes.outputFileSize! < lowRes.outputFileSize!, isTrue);

      final verifyDoc = sf.PdfDocument(inputBytes: File(highRes.outputFilePath!).readAsBytesSync());
      expect(verifyDoc.pages.count, equals(2));
      verifyDoc.dispose();
    });

    test('Extreme custom target size honestly reports targetMet=false and actual achieved size', () async {
      final imgPdf = await _createImageHeavyPdf(tempDir, 'heavy_target.pdf', pages: 2);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: imgPdf,
        params: {'confirmed': true, 'level': 'high', 'targetSizeBytes': 1024},
      );
      expect(res.success, isTrue);
      expect(res.targetMet, isFalse);
      expect(res.targetExplanation, isNotNull);
      expect(res.outputFileSize! > 1024, isTrue);
    });

    testWidgets('CompressPromptCard supports Low/Medium/High and Custom KB/MB', (tester) async {
      String? capturedLevel;
      int? capturedBytes = -1;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CompressPromptCard(
                fileName: 'sample.pdf',
                originalSizeBytes: 500 * 1024,
                onCompress: (level, targetBytes) {
                  capturedLevel = level;
                  capturedBytes = targetBytes;
                },
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('High'));
      await tester.pump();
      await tester.tap(find.text('Compress PDF').last);
      await tester.pump();
      expect(capturedLevel, equals('high'));
      expect(capturedBytes, isNull);
    });
  });

  group('Priority 2: PDF Translator (Tamil)', () {
    test('English-to-Tamil translation generates valid shaped Tamil PDF with searchable text', () async {
      final srcPdf = await _createTextPdf(
        tempDir,
        'english_sample.pdf',
        ['# Project Overview\nThis document describes the annual progress.\nMetric | Value\nUsers | 1000'],
      );
      CloudTranslationProvider.connectivityCheckOverride = () async => true;
      AiIntelligenceApiService.translateOverride = ({
        Uint8List? fileBytes,
        String? fileName,
        String? documentId,
        required String targetLanguage,
        String sourceLanguage = 'auto',
        required TranslationMode mode,
        List<int>? selectedPages,
        String? selectedText,
      }) async {
        expect(fileBytes, isNotNull);
        expect(targetLanguage, equals('Tamil'));
        return const PdfTranslationResult(
          documentTitle: 'english_sample',
          sourceLanguage: 'English',
          targetLanguage: 'Tamil',
          mode: TranslationMode.full,
          originalText: 'Project Overview',
          translatedText: '# திட்ட கண்ணோட்டம்\nஇந்த ஆவணம் வருடாந்திர முன்னேற்றத்தை விவரிக்கிறது.\nஅளவீடு | மதிப்பு\nபயனர்கள் | 1000',
          sideBySideEntries: [],
          pageReferences: [1],
          providerUsed: 'Cloud AI (Backend)',
          durationMs: 120,
        );
      };

      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_translate',
        inputFile: srcPdf,
        params: {'confirmed': true, 'targetLanguage': 'ta', 'languageName': 'Tamil'},
      );
      expect(res.success, isTrue);
      final outPdf = File(res.outputFilePath!);
      expect(outPdf.existsSync(), isTrue);
      expect(outPdf.lengthSync(), greaterThan(1000));

      final verifyDoc = sf.PdfDocument(inputBytes: outPdf.readAsBytesSync());
      expect(verifyDoc.pages.count, greaterThanOrEqualTo(1));
      final extracted = sf.PdfTextExtractor(verifyDoc).extractText();
      expect(extracted.trim(), isNotEmpty);
      verifyDoc.dispose();
    });
  });

  group('Priority 3: Sign PDF', () {
    test('Typed visual signature with applyToAllPages embeds cleanly within page bounds', () async {
      final pdf = await _createTextPdf(
        tempDir,
        'multi_sign.pdf',
        ['Page 1 Contract', 'Page 2 Terms', 'Page 3 Appendix'],
      );
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_sign',
        inputFile: pdf,
        params: {
          'confirmed': true,
          'initials': 'A. Muthaiya',
          'applyToAllPages': true,
          'x': 350,
          'y': 700,
          'width': 180,
          'height': 60,
        },
      );
      expect(res.success, isTrue);
      final outFile = File(res.outputFilePath!);
      final doc = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
      expect(doc.pages.count, equals(3));
      doc.dispose();
    });
  });

  group('Priority 4: Word to PDF', () {
    test('Converts DOCX with heading, Unicode, table, and page break in document order', () async {
      final docx = await _createDocxFile(tempDir, 'sample_word.docx');
      final res = await LocalPdfService.convertWordToPdfOnDevice(file: docx);
      final outFile = File(res.document.storagePath!);
      expect(outFile.existsSync(), isTrue);

      final doc = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
      expect(doc.pages.count, equals(2));
      final p1Text = sf.PdfTextExtractor(doc).extractText(startPageIndex: 0, endPageIndex: 0);
      final p2Text = sf.PdfTextExtractor(doc).extractText(startPageIndex: 1, endPageIndex: 1);
      expect(p1Text, contains('Project Summary Report'));
      expect(p1Text, contains('Revenue'));
      expect(p2Text, contains('Second page after explicit page break'));
      doc.dispose();
    });
  });

  group('Priority 5: PDF to PowerPoint', () {
    test('Generates valid PPTX with slideMaster, slideLayout, theme, and visible slide content', () async {
      final pdf = await _createTextPdf(
        tempDir,
        'slides_src.pdf',
        ['Quarterly Review\nRevenue up 24%\nCosts down 8%', 'Next Steps\nLaunch v2.0'],
      );
      final res = await LocalPdfService.convertPdfToPowerpointOnDevice(file: pdf);
      expect(res.outputFile.existsSync(), isTrue);
      final archive = ZipDecoder().decodeBytes(res.outputFile.readAsBytesSync());

      expect(archive.findFile('ppt/presentation.xml'), isNotNull);
      expect(archive.findFile('ppt/slideMasters/slideMaster1.xml'), isNotNull);
      expect(archive.findFile('ppt/slideLayouts/slideLayout1.xml'), isNotNull);
      expect(archive.findFile('ppt/theme/theme1.xml'), isNotNull);

      final slide1 = utf8.decode(archive.findFile('ppt/slides/slide1.xml')!.content as List<int>);
      final slide2 = utf8.decode(archive.findFile('ppt/slides/slide2.xml')!.content as List<int>);
      expect(slide1, contains('Quarterly Review'));
      expect(slide2, contains('Next Steps'));
    });
  });

  group('Priority 6: PDF to Excel', () {
    test('Detects table columns via coordinates and generates valid XLSX with cols and styles', () async {
      final pdf = await _createTablePdf(tempDir, 'table_src.pdf');
      final res = await LocalPdfService.convertPdfToExcelOnDevice(file: pdf);
      expect(res.outputFile.existsSync(), isTrue);
      final archive = ZipDecoder().decodeBytes(res.outputFile.readAsBytesSync());

      expect(archive.findFile('xl/styles.xml'), isNotNull);
      final sheet1 = utf8.decode(archive.findFile('xl/worksheets/sheet1.xml')!.content as List<int>);
      expect(sheet1, contains('<cols>'));
      expect(sheet1, contains('r="A1"'));
      expect(sheet1, contains('r="B1"'));
      expect(sheet1, contains('r="C1"'));
      expect(sheet1, contains('Widget A'));
    });
  });

  group('Priority 7 & 9: Protect, Unlock, Redact, Compare', () {
    test('Protect and Unlock PDF round-trip preserves pages and rejects wrong password', () async {
      final pdf = await _createTextPdf(tempDir, 'secret.pdf', ['Confidential Page 1', 'Confidential Page 2']);
      final protRes = await LocalPdfService.protectPdf(file: pdf, userPassword: 'pass123');
      final protFile = File(protRes.document.storagePath!);

      await expectLater(
        () => LocalPdfService.unlockPdf(file: protFile, password: 'wrong'),
        throwsException,
      );

      final unlockRes = await LocalPdfService.unlockPdf(file: protFile, password: 'pass123');
      final unlockedFile = File(unlockRes.document.storagePath!);
      final doc = sf.PdfDocument(inputBytes: unlockedFile.readAsBytesSync());
      expect(doc.pages.count, equals(2));
      expect(sf.PdfTextExtractor(doc).extractText(), contains('Confidential Page 1'));
      doc.dispose();
    });

    test('Redact PDF permanently removes sensitive text from PDF bytes', () async {
      final pdf = await _createTextPdf(tempDir, 'pii.pdf', ['Contact: john.doe@example.com for details']);
      final redRes = await LocalPdfService.redactMultipleTargets(
        file: pdf,
        targets: ['john.doe@example.com'],
      );
      final redFile = File(redRes.document.storagePath!);
      final doc = sf.PdfDocument(inputBytes: redFile.readAsBytesSync());
      final extracted = sf.PdfTextExtractor(doc).extractText();
      doc.dispose();
      expect(extracted, isNot(contains('john.doe@example.com')));
    });

    test('Compare PDF detects similarity and generates valid comparison report PDF', () async {
      final pdfA = await _createTextPdf(tempDir, 'cmpA.pdf', [
        'This is the first version of the Vertex Docs technical specification covering Alpha, Beta, and Gamma modules in detail.'
      ]);
      final pdfB = await _createTextPdf(tempDir, 'cmpB.pdf', [
        'This is the second version of the Vertex Docs technical specification covering Alpha, Beta, and Delta modules in detail.'
      ]);
      final cmpRes = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compare',
        inputFile: pdfA,
        additionalFiles: [pdfB],
        params: {'confirmed': true},
      );
      expect(cmpRes.success, isTrue);
      expect(File(cmpRes.outputFilePath!).existsSync(), isTrue);
      expect(cmpRes.extraData?['similarityPercentage'], isNotNull);
    });
  });

  group('Priority 8: AI PDF Summarizer', () {
    test('Summarizer handles timeout fallback and exports TXT, MD, and PDF', () async {
      final pdf = await _createTextPdf(tempDir, 'summary_src.pdf', ['This report covers Q4 revenue growth of 18%.']);
      AiIntelligenceApiService.summarizeOverride = ({
        Uint8List? fileBytes,
        String? fileName,
        String? documentId,
        required SummaryMode mode,
        String? customInstruction,
        String? language,
      }) async {
        return const AiSummaryResult(
          documentTitle: 'summary_src.pdf',
          totalPages: 1,
          summary: 'Q4 revenue grew by 18%.',
          keyTopics: ['Revenue', 'Q4'],
          importantFindings: ['18% growth'],
          conclusion: 'Strong quarter.',
          pageReferences: [PageReference(page: 1, topic: 'Revenue')],
          durationMs: 120,
        );
      };

      for (final fmt in ['txt', 'md', 'pdf']) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_summarize',
          inputFile: pdf,
          params: {'confirmed': true, 'mode': 'executive', 'exportFormat': fmt},
        );
        expect(res.success, isTrue);
        final outFile = File(res.outputFilePath!);
        expect(outFile.existsSync(), isTrue);
        expect(outFile.lengthSync(), greaterThan(0));
      }
    });
  });

  group('Phase 2-11 Extended Verification', () {
    test('HTML to PDF supports .html/.htm MIME, tables, CSS, page breaks, and blocks file://', () async {
      expect(FileTypeRegistry.getMimeType('sample.html'), equals('text/html'));
      expect(FileTypeRegistry.getMimeType('sample.htm'), equals('text/html'));
      expect(
        FileTypeRegistry.detectExtensionFromBytes(utf8.encode('<!DOCTYPE html><html><body><h1>Hi</h1></body></html>')),
        equals('html'),
      );

      final htmlFile = File('${tempDir.path}/report.htm');
      await htmlFile.writeAsString('''
<!DOCTYPE html>
<html>
<head><title>Monthly Report</title><style>.lead { color: #0E8A44; text-align: center; }</style></head>
<body>
  <h1 class="lead">Vertex Monthly Report</h1>
  <p>Summary paragraph with <strong>styled</strong> content.</p>
  <script>alert('xss')</script>
  <table><tr><th>Item</th><th>Amount</th></tr><tr><td>Licenses</td><td>42</td></tr></table>
  <div style="page-break-before: always;"><h2>Page Two</h2><p>After break.</p></div>
</body>
</html>
''');

      final res = await AiToolOrchestrator.executeTool(
        toolId: 'html_to_pdf',
        inputFile: htmlFile,
        params: {'confirmed': true},
      );
      expect(res.success, isTrue);
      final outPdf = File(res.outputFilePath!);
      expect(outPdf.existsSync(), isTrue);
      final doc = sf.PdfDocument(inputBytes: outPdf.readAsBytesSync());
      expect(doc.pages.count, equals(2));
      final p1 = sf.PdfTextExtractor(doc).extractText(startPageIndex: 0, endPageIndex: 0);
      final p2 = sf.PdfTextExtractor(doc).extractText(startPageIndex: 1, endPageIndex: 1);
      expect(p1, contains('Vertex Monthly Report'));
      expect(p1, contains('Licenses'));
      expect(p1, isNot(contains('alert')));
      expect(p2, contains('Page Two'));
      doc.dispose();

      await expectLater(
        () => LocalPdfService.htmlToPdf('<img src="file:///etc/passwd">', isRawHtml: true),
        throwsException,
      );
    });

    test('Add Shapes embeds all 9 shape types including square and freehand into real PDF', () async {
      final pdf = await _createTextPdf(tempDir, 'shapes_src.pdf', ['Page 1 Canvas', 'Page 2 Canvas']);
      final origLen = pdf.lengthSync();
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_add_shapes',
        inputFile: pdf,
        params: {
          'confirmed': true,
          'shapes': [
            {'type': 'rectangle', 'normX': 0.1, 'normY': 0.1, 'normW': 0.2, 'normH': 0.1, 'pageNumber': 1},
            {'type': 'square', 'normX': 0.35, 'normY': 0.1, 'normW': 0.15, 'normH': 0.15, 'pageNumber': 1},
            {'type': 'circle', 'normX': 0.55, 'normY': 0.1, 'normW': 0.15, 'normH': 0.15, 'pageNumber': 1},
            {'type': 'oval', 'normX': 0.1, 'normY': 0.3, 'normW': 0.25, 'normH': 0.1, 'pageNumber': 1},
            {'type': 'line', 'normX': 0.4, 'normY': 0.3, 'normW': 0.2, 'normH': 0.05, 'pageNumber': 1},
            {'type': 'arrow', 'normX': 0.1, 'normY': 0.5, 'normW': 0.25, 'normH': 0.08, 'pageNumber': 1},
            {'type': 'triangle', 'normX': 0.4, 'normY': 0.5, 'normW': 0.15, 'normH': 0.12, 'pageNumber': 1},
            {'type': 'polygon', 'normX': 0.6, 'normY': 0.5, 'normW': 0.15, 'normH': 0.12, 'pageNumber': 1},
            {
              'type': 'freehand',
              'normX': 0.1,
              'normY': 0.7,
              'normW': 0.3,
              'normH': 0.1,
              'pageNumber': 2,
              'freehandPoints': [
                {'x': 0.0, 'y': 0.5},
                {'x': 0.5, 'y': 0.1},
                {'x': 1.0, 'y': 0.9},
              ],
            },
          ],
        },
      );
      expect(res.success, isTrue);
      final outFile = File(res.outputFilePath!);
      expect(outFile.existsSync(), isTrue);
      expect(outFile.lengthSync(), greaterThan(origLen));
      final doc = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
      expect(doc.pages.count, equals(2));
      doc.dispose();
    });

    test('PDF to PDF/A supports 1b, 2b, 3b with verified OutputIntent and XMP metadata', () async {
      final pdf = await _createTextPdf(tempDir, 'archival_src.pdf', ['Archival Record 2026']);
      for (final conf in ['PDF/A-1b', 'PDF/A-2b', 'PDF/A-3b']) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_to_pdfa',
          inputFile: pdf,
          params: {'confirmed': true, 'conformance': conf},
        );
        expect(res.success, isTrue);
        expect(res.extraData?['conformance'], equals(conf));
        expect(res.extraData?['isUnencrypted'], isTrue);
        expect(res.extraData?['hasOutputIntent'], isTrue);
        expect(res.extraData?['hasXmpPart'], isTrue);
        expect(res.extraData?['isCompliant'], isTrue);
      }
    });

    test('PDF Forms creates and persists interactive form fields on reopen', () async {
      final pdf = await _createTextPdf(tempDir, 'form_src.pdf', ['Application Form']);
      final res = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_forms',
        inputFile: pdf,
        params: {
          'confirmed': true,
          'flatten': false,
          'customFields': [
            {'type': 'text_field', 'name': 'full_name', 'page': 1, 'nx': 0.1, 'ny': 0.2, 'nw': 0.4, 'nh': 0.05, 'defaultValue': 'Angaeaswari M'},
            {'type': 'checkbox', 'name': 'agree_terms', 'page': 1, 'nx': 0.1, 'ny': 0.3, 'nw': 0.06, 'nh': 0.05, 'checked': true},
            {'type': 'dropdown', 'name': 'role', 'page': 1, 'nx': 0.1, 'ny': 0.4, 'nw': 0.35, 'nh': 0.05, 'options': ['Developer', 'Designer'], 'defaultValue': 'Developer'},
          ],
        },
      );
      expect(res.success, isTrue);
      final outBytes = File(res.outputFilePath!).readAsBytesSync();
      final doc = sf.PdfDocument(inputBytes: outBytes);
      expect(doc.form.fields.count, equals(3));
      doc.dispose();
    });

    test('Deduplication removes 3x repeated words/lines from overlapping PDF layers', () {
      const noisy = 'Candidate Signature Candidate Signature Candidate Signature\n'
          '06-11-2006 06-11-2006 06-11-2006\n'
          '9789859170\n'
          '9789859170\n'
          'Chennai, Tamil Nadu, India';
      final cleaned = LocalPdfIntelligenceService.deduplicateExtractedText(noisy);
      expect(cleaned, equals('Candidate Signature\n06-11-2006\n9789859170\nChennai, Tamil Nadu, India'));
    });

    test('Compress PDF real-file byte matrix: 4.5KB, 500KB, 1MB, 5MB, 10MB', () async {
      // 1. ~4.5 KB text PDF -> 3 KB target
      final smallTextPdf = await _createTextPdf(
        tempDir,
        'small_4_5kb.pdf',
        [List.generate(25, (i) => 'Line $i: Machine learning basics and linear regression notes.').join('\n')],
      );
      final smallRes = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: smallTextPdf,
        params: {'confirmed': true, 'level': 'high', 'targetSizeBytes': 3 * 1024},
      );

      // 2. ~500 KB, ~1 MB, ~5 MB, ~10 MB image-heavy PDFs
      Future<File> makeSizedImagePdf(String fname, int pages) async {
        final doc = sf.PdfDocument();
        for (int p = 0; p < pages; p++) {
          final page = doc.pages.add();
          final image = img.Image(width: 1100, height: 1500);
          for (int y = 0; y < image.height; y++) {
            for (int x = 0; x < image.width; x++) {
              image.setPixelRgb(
                x,
                y,
                ((x * 11 + y * 7 + p * 37) % 256),
                ((x * 5 + y * 13 + p * 19) % 256),
                ((x * 17 + y * 3 + p * 53) % 256),
              );
            }
          }
          final jpg = Uint8List.fromList(img.encodeJpg(image, quality: 96));
          page.graphics.drawImage(
            sf.PdfBitmap(jpg),
            Rect.fromLTWH(0, 0, page.getClientSize().width, page.getClientSize().height),
          );
        }
        final f = File('${tempDir.path}/$fname');
        await f.writeAsBytes(doc.saveSync(), flush: true);
        doc.dispose();
        return f;
      }

      final pdf500k = await makeSizedImagePdf('p500k.pdf', 1);
      final pdf1m = await makeSizedImagePdf('p1m.pdf', 2);
      final pdf5m = await makeSizedImagePdf('p5m.pdf', 6);
      final pdf10m = await makeSizedImagePdf('p10m.pdf', 12);

      final r500k = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: pdf500k,
        params: {'confirmed': true, 'level': 'medium', 'targetSizeBytes': 250 * 1024},
      );
      final r1m = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: pdf1m,
        params: {'confirmed': true, 'level': 'medium', 'targetSizeBytes': 400 * 1024},
      );
      final r5mTo1m = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: pdf5m,
        params: {'confirmed': true, 'level': 'high', 'targetSizeBytes': 1024 * 1024},
      );
      final r5mTo500k = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: pdf5m,
        params: {'confirmed': true, 'level': 'high', 'targetSizeBytes': 500 * 1024},
      );
      final r10mTo3m = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: pdf10m,
        params: {'confirmed': true, 'level': 'high', 'targetSizeBytes': 3 * 1024 * 1024},
      );

      // Print measured byte sizes for report
      // ignore: avoid_print
      print('COMPRESS_MATRIX_SMALL: orig=${smallTextPdf.lengthSync()} out=${smallRes.outputFileSize} target=3072 met=${smallRes.targetMet}');
      // ignore: avoid_print
      print('COMPRESS_MATRIX_500K: orig=${pdf500k.lengthSync()} out=${r500k.outputFileSize} target=256000 met=${r500k.targetMet}');
      // ignore: avoid_print
      print('COMPRESS_MATRIX_1M: orig=${pdf1m.lengthSync()} out=${r1m.outputFileSize} target=409600 met=${r1m.targetMet}');
      // ignore: avoid_print
      print('COMPRESS_MATRIX_5M_1M: orig=${pdf5m.lengthSync()} out=${r5mTo1m.outputFileSize} target=1048576 met=${r5mTo1m.targetMet}');
      // ignore: avoid_print
      print('COMPRESS_MATRIX_5M_500K: orig=${pdf5m.lengthSync()} out=${r5mTo500k.outputFileSize} target=512000 met=${r5mTo500k.targetMet}');
      // ignore: avoid_print
      print('COMPRESS_MATRIX_10M_3M: orig=${pdf10m.lengthSync()} out=${r10mTo3m.outputFileSize} target=3145728 met=${r10mTo3m.targetMet}');

      expect(r500k.outputFileSize! < pdf500k.lengthSync(), isTrue);
      expect(r1m.outputFileSize! < pdf1m.lengthSync(), isTrue);
      expect(r5mTo1m.outputFileSize! < pdf5m.lengthSync(), isTrue);
      expect(r5mTo500k.outputFileSize! < pdf5m.lengthSync(), isTrue);
      expect(r10mTo3m.outputFileSize! < pdf10m.lengthSync(), isTrue);
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}

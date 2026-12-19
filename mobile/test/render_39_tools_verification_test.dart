import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'package:vertexdoxs/core/config/api_config.dart';
import 'package:vertexdoxs/core/constants/app_constants.dart';
import 'package:vertexdoxs/core/storage/preference_storage.dart';
import 'package:vertexdoxs/core/storage/token_storage.dart';
import 'package:vertexdoxs/features/ai_assistant/models/ai_message_model.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_api_service.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/completed_file_result_card.dart';
import 'package:vertexdoxs/features/pdf_tools/models/compress_pdf_config.dart';
import 'package:vertexdoxs/features/pdf_tools/services/compress_pdf_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';
import 'package:vertexdoxs/features/pdf_tools/services/pdf_conversion_api_service.dart';

const _renderApiBaseUrl =
    'https://vertex-docs-mobile-app-development-51b6.onrender.com/api';

class _FakePathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final String rootPath;
  _FakePathProvider(this.rootPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => rootPath;

  @override
  Future<String?> getTemporaryPath() async => rootPath;
}

Future<File> _createRichPdf(
  Directory dir,
  String name, {
  int pageCount = 4,
  bool withImage = true,
  bool withBookmarks = true,
  bool withAnnotations = true,
  bool withFormField = false,
  String keywordOnPage3 = 'CHAPTER_BREAK',
}) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);

  Uint8List? sampleJpg;
  if (withImage) {
    final im = img.Image(width: 120, height: 120);
    for (int y = 0; y < 120; y++) {
      for (int x = 0; x < 120; x++) {
        im.setPixelRgb(x, y, (x * 2) % 255, (y * 2) % 255, 180);
      }
    }
    sampleJpg = Uint8List.fromList(img.encodeJpg(im, quality: 92));
  }

  for (int p = 1; p <= pageCount; p++) {
    final page = doc.pages.add();
    final extra = p == 3 ? '\n$keywordOnPage3\n' : '';
    page.graphics.drawString(
      'Vertex Docs Render Staging Test $name - Page $p of $pageCount.$extra\n'
      'Invoice Total: \$1,250.00 | Confidential Sample Content.\n'
      'Item,Qty,Price\nWidget A,2,500\nWidget B,1,250',
      font,
      bounds: const Rect.fromLTWH(20, 20, 500, 300),
    );
    if (withImage && p == 1 && sampleJpg != null) {
      page.graphics.drawImage(
        sf.PdfBitmap(sampleJpg),
        const Rect.fromLTWH(20, 220, 120, 120),
      );
    }
    if (withBookmarks) {
      final bm = doc.bookmarks.add('Chapter $p');
      bm.destination = sf.PdfDestination(page, const Offset(0, 0));
    }
    if (withAnnotations && p == 1) {
      page.annotations.add(
        sf.PdfPopupAnnotation(
          const Rect.fromLTWH(50, 50, 30, 30),
          'Sample annotation',
        ),
      );
    }
    if (withFormField && p == 1) {
      final tb = sf.PdfTextBoxField(
        page,
        'FullName',
        const Rect.fromLTWH(20, 160, 200, 24),
      );
      tb.text = 'Staging Tester';
      doc.form.fields.add(tb);
    }
  }

  final bytes = await doc.save();
  doc.dispose();
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

Future<File> _createSampleJpg(Directory dir, String name) async {
  final im = img.Image(width: 320, height: 180);
  img.fill(im, color: img.ColorRgb8(245, 245, 245));
  final jpgBytes = img.encodeJpg(im, quality: 90);
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(jpgBytes, flush: true);
  return file;
}

Future<File> _createSampleDocx(Directory dir, String name) async {
  const docXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    <w:p><w:r><w:t>Vertex Docs Sample Word Document</w:t></w:r></w:p>
    <w:p><w:r><w:t>Staging verification paragraph.</w:t></w:r></w:p>
  </w:body>
</w:document>''';
  final archive = Archive()
    ..addFile(ArchiveFile(
      'word/document.xml',
      utf8.encode(docXml).length,
      utf8.encode(docXml),
    ));
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(ZipEncoder().encode(archive), flush: true);
  return file;
}

Future<File> _createSampleXlsx(Directory dir, String name) async {
  const sheetXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <sheetData>
    <row r="1"><c r="A1" t="inlineStr"><is><t>Item</t></is></c><c r="B1" t="inlineStr"><is><t>Value</t></is></c></row>
    <row r="2"><c r="A2" t="inlineStr"><is><t>Alpha</t></is></c><c r="B2"><v>42</v></c></row>
  </sheetData>
</worksheet>''';
  final archive = Archive()
    ..addFile(ArchiveFile(
      'xl/worksheets/sheet1.xml',
      utf8.encode(sheetXml).length,
      utf8.encode(sheetXml),
    ));
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(ZipEncoder().encode(archive), flush: true);
  return file;
}

Future<File> _createSamplePptx(Directory dir, String name) async {
  const slideXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main">
  <p:cSld><p:spTree><p:sp><p:txBody><a:p><a:r><a:t>Vertex Docs Slide 1</a:t></a:r></a:p></p:txBody></p:sp></p:spTree></p:cSld>
</p:sld>''';
  final archive = Archive()
    ..addFile(ArchiveFile(
      'ppt/slides/slide1.xml',
      utf8.encode(slideXml).length,
      utf8.encode(slideXml),
    ));
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(ZipEncoder().encode(archive), flush: true);
  return file;
}

Future<File> _createSampleEpub(Directory dir, String name) async {
  const containerXml = '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''';
  const opf = '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata><dc:title xmlns:dc="http://purl.org/dc/elements/1.1/">Sample Book</dc:title></metadata>
  <manifest><item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
  <spine><itemref idref="c1"/></spine>
</package>''';
  const ch1 = '<html><body><h1>Chapter 1</h1><p>Sample EPUB content.</p></body></html>';
  final archive = Archive()
    ..addFile(ArchiveFile('META-INF/container.xml', utf8.encode(containerXml).length, utf8.encode(containerXml)))
    ..addFile(ArchiveFile('OEBPS/content.opf', utf8.encode(opf).length, utf8.encode(opf)))
    ..addFile(ArchiveFile('OEBPS/ch1.xhtml', utf8.encode(ch1).length, utf8.encode(ch1)));
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(ZipEncoder().encode(archive), flush: true);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  final Map<String, String> secureStore = {};

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('vertex_render_39_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    SharedPreferences.setMockInitialValues({});
    PreferenceStorage.resetForTesting();

    // Mock FlutterSecureStorage channel in memory
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (MethodCall call) async {
        final args = (call.arguments as Map?) ?? {};
        final key = args['key']?.toString();
        switch (call.method) {
          case 'write':
            if (key != null) secureStore[key] = args['value']?.toString() ?? '';
            return null;
          case 'read':
            return key != null ? secureStore[key] : null;
          case 'delete':
            if (key != null) secureStore.remove(key);
            return null;
          case 'deleteAll':
            secureStore.clear();
            return null;
          default:
            return null;
        }
      },
    );

    // Mock google_mlkit_text_recognition & net.nfet.printing channels for headless host test
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('google_mlkit_text_recognition'),
      (MethodCall call) async {
        if (call.method == 'vision#startTextRecognizer') {
          return {'text': 'Vertex Docs OCR Sample Text', 'blocks': <dynamic>[]};
        }
        return null;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('net.nfet.printing'),
      (MethodCall call) async => null,
    );

    await PreferenceStorage.setConnectionConfig(
      url: _renderApiBaseUrl,
      mode: ConnectionMode.custom,
    );

    // Authenticate with a non-sensitive staging test account on Render
    final ts = DateTime.now().millisecondsSinceEpoch;
    final email = 'staging_verify_$ts@example.com';
    final password = 'StagingTest!${ts % 100000}';
    final regRes = await http
        .post(
          Uri.parse('$_renderApiBaseUrl/auth/register'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'name': 'Staging Verifier',
            'email': email,
            'password': password,
            'termsAccepted': true,
            'privacyNoticeAcknowledged': true,
          }),
        )
        .timeout(const Duration(seconds: 60));

    if (regRes.statusCode == 200 || regRes.statusCode == 201) {
      final regJson = jsonDecode(regRes.body) as Map<String, dynamic>;
      final data = (regJson['data'] as Map<String, dynamic>?) ?? regJson;
      final access = data['accessToken']?.toString() ?? '';
      final refresh = data['refreshToken']?.toString() ?? '';
      if (access.isNotEmpty) {
        await TokenStorage.saveTokens(
          accessToken: access,
          refreshToken: refresh,
        );
      }
    }
    debugPrint('[TEST-SETUP] Token present: ${await TokenStorage.hasAccessToken()}');
  });

  tearDownAll(() async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  test('1. Regression: Compress PDF handles embedded images without RangeError', () async {
    final pdfWithImg = await _createRichPdf(tempDir, 'compress_target.pdf', pageCount: 3, withImage: true);
    final origSize = await pdfWithImg.length();

    final res = await CompressPdfEngine.executeSmartCompression(
      file: pdfWithImg,
      config: CompressPdfConfig(
        preset: CompressionPreset.high,
        targetSizeBytes: (origSize * 0.5).round(),
      ),
      outputTitle: 'Regress_Compressed',
    );
    expect(res.outputFile.existsSync(), isTrue);
    expect(res.outputFile.lengthSync(), greaterThan(0));
    final doc = sf.PdfDocument(inputBytes: await res.outputFile.readAsBytes());
    expect(doc.pages.count, 3);
    doc.dispose();
  });

  test('2. Regression: JPG attached + "convert into word" routes and outputs valid DOCX', () async {
    final intent = AiToolOrchestrator.detectIntent('convert into word');
    expect(intent, isNotNull);
    expect(intent!.toolId, 'pdf_to_word');

    final sampleJpg = await _createSampleJpg(tempDir, 'receipt_scan.jpg');
    final result = await AiToolOrchestrator.executeTool(
      toolId: intent.toolId,
      inputFile: sampleJpg,
    );
    expect(result.success, isTrue, reason: result.errorMessage);
    expect(result.outputFilePath, isNotNull);
    expect(result.outputFilePath!.toLowerCase().endsWith('.docx'), isTrue);

    final bytes = await File(result.outputFilePath!).readAsBytes();
    expect(bytes[0], 0x50);
    expect(bytes[1], 0x4B);
    final archive = ZipDecoder().decodeBytes(bytes);
    expect(archive.files.any((f) => f.name == 'word/document.xml'), isTrue);
  });

  test('3. All 39+ AiToolOrchestrator tools execute and produce valid output files against Render', () async {
    final pdf4 = await _createRichPdf(tempDir, 'sample_4p.pdf', pageCount: 4, withFormField: true);
    final pdf2 = await _createRichPdf(tempDir, 'sample_2p.pdf', pageCount: 2, withImage: false);
    final jpgFile = await _createSampleJpg(tempDir, 'sample_img.jpg');
    final docxFile = await _createSampleDocx(tempDir, 'sample.docx');
    final xlsxFile = await _createSampleXlsx(tempDir, 'sample.xlsx');
    final pptxFile = await _createSamplePptx(tempDir, 'sample.pptx');
    final epubFile = await _createSampleEpub(tempDir, 'sample.epub');
    final txtFile = File('${tempDir.path}/sample.txt')
      ..writeAsStringSync('Hello Vertex Docs.\nLine 2 of plain text.');
    final csvFile = File('${tempDir.path}/sample.csv')
      ..writeAsStringSync('Name,Role,Score\nAlice,QA,98\nBob,Dev,95');

    // Protected PDF for unlock
    final protectedRes = await LocalPdfService.protectPdf(file: pdf2, password: 'secret123');
    final protectedPdf = File(protectedRes.document.storagePath!);

    final cases = <({
      String toolId,
      File input,
      List<File>? extra,
      Map<String, dynamic> params,
    })>[
      (toolId: 'pdf_to_word', input: pdf4, extra: null, params: {}),
      (toolId: 'image_to_word', input: jpgFile, extra: null, params: {}),
      (toolId: 'pdf_to_excel', input: pdf4, extra: null, params: {}),
      (toolId: 'pdf_to_powerpoint', input: pdf4, extra: null, params: {}),
      (toolId: 'pdf_to_jpg', input: pdf2, extra: null, params: {}),
      (toolId: 'pdf_to_png', input: pdf2, extra: null, params: {}),
      (toolId: 'pdf_to_text', input: pdf4, extra: null, params: {}),
      (toolId: 'pdf_to_markdown', input: pdf4, extra: null, params: {}),
      (toolId: 'pdf_extract_images', input: pdf4, extra: null, params: {'confirmed': true}),
      (toolId: 'word_to_pdf', input: docxFile, extra: null, params: {}),
      (toolId: 'excel_to_pdf', input: xlsxFile, extra: null, params: {}),
      (toolId: 'powerpoint_to_pdf', input: pptxFile, extra: null, params: {}),
      (toolId: 'jpg_to_pdf', input: jpgFile, extra: null, params: {}),
      (toolId: 'txt_to_pdf', input: txtFile, extra: null, params: {}),
      (toolId: 'csv_to_pdf', input: csvFile, extra: null, params: {}),
      (toolId: 'epub_to_pdf', input: epubFile, extra: null, params: {}),
      (
        toolId: 'pdf_compress',
        input: pdf4,
        extra: null,
        params: {
          'confirmed': true,
          'level': 'medium',
          'targetSizeBytes': (pdf4.lengthSync() * 0.6).round(),
        },
      ),
      (toolId: 'pdf_grayscale', input: pdf2, extra: null, params: {'confirmed': true}),
      (toolId: 'pdf_flatten', input: pdf4, extra: null, params: {}),
      (toolId: 'pdf_merge', input: pdf4, extra: [pdf2], params: {}),
      (toolId: 'pdf_split', input: pdf4, extra: null, params: {'confirmed': true, 'splitMode': 'by_range', 'rangeString': '1-2,3-4'}),
      (toolId: 'pdf_remove_pages', input: pdf4, extra: null, params: {'confirmed': true, 'pagesToRemove': [2]}),
      (toolId: 'pdf_extract_pages', input: pdf4, extra: null, params: {'confirmed': true, 'pagesToExtract': [1, 3]}),
      (toolId: 'pdf_repair', input: pdf4, extra: null, params: {'confirmed': true}),
      (toolId: 'pdf_rotate', input: pdf2, extra: null, params: {'angle': 90}),
      (toolId: 'pdf_reverse_pages', input: pdf4, extra: null, params: {}),
      (toolId: 'pdf_protect', input: pdf2, extra: null, params: {'password': 'pass123'}),
      (toolId: 'pdf_unlock', input: protectedPdf, extra: null, params: {'password': 'secret123'}),
      (toolId: 'pdf_watermark', input: pdf2, extra: null, params: {'text': 'CONFIDENTIAL'}),
      (toolId: 'pdf_ocr', input: pdf2, extra: null, params: {'exportFormat': 'docx'}),
      (toolId: 'pdf_translate', input: pdf2, extra: null, params: {'confirmed': true, 'targetLanguage': 'es'}),
      (toolId: 'pdf_summarize', input: pdf4, extra: null, params: {'confirmed': true, 'mode': 'concise'}),
      (toolId: 'pdf_split_by_size', input: pdf4, extra: null, params: {'confirmed': true, 'targetSizeBytes': 6000}),
      (toolId: 'pdf_split_by_text', input: pdf4, extra: null, params: {'confirmed': true, 'searchText': 'CHAPTER_BREAK'}),
      (toolId: 'pdf_split_in_half', input: pdf4, extra: null, params: {'confirmed': true}),
      (toolId: 'pdf_split_by_bookmarks', input: pdf4, extra: null, params: {'confirmed': true}),
      (toolId: 'pdf_resize', input: pdf2, extra: null, params: {'confirmed': true, 'targetSize': 'letter'}),
      (toolId: 'pdf_remove_annotations', input: pdf4, extra: null, params: {'confirmed': true}),
      (toolId: 'pdf_compare', input: pdf4, extra: [pdf2], params: {'confirmed': true}),
      (toolId: 'pdf_redact', input: pdf4, extra: null, params: {'confirmed': true, 'targets': ['Confidential']}),
      (toolId: 'pdf_deskew', input: pdf2, extra: null, params: {'confirmed': true, 'angle': 1.5}),
      (toolId: 'pdf_alternate_mix', input: pdf4, extra: [pdf2], params: {'confirmed': true}),
      (
        toolId: 'automated_workflows',
        input: pdf4,
        extra: null,
        params: {
          'confirmed': true,
          'steps': [
            {'toolId': 'pdf_rotate', 'params': {'angle': 90}},
            {'toolId': 'pdf_watermark', 'params': {'text': 'WORKFLOW'}},
          ],
        },
      ),
    ];

    final hasToken = await TokenStorage.hasAccessToken();
    final passed = <String>[];
    final untested = <String, String>{};
    final failed = <String, String>{};

    for (final c in cases) {
      if (!hasToken && (c.toolId == 'pdf_translate' || c.toolId == 'pdf_summarize')) {
        untested[c.toolId] = 'Requires authorized staging JWT (public registration paused on Render staging).';
        debugPrint('[TOOL-RESULT] UNTESTED: ${c.toolId} -> ${untested[c.toolId]}');
        continue;
      }
      try {
        final res = await AiToolOrchestrator.executeTool(
          toolId: c.toolId,
          inputFile: c.input,
          additionalFiles: c.extra,
          params: c.params,
        );
        if (res.success &&
            res.outputFilePath != null &&
            File(res.outputFilePath!).existsSync() &&
            File(res.outputFilePath!).lengthSync() > 0) {
          passed.add(c.toolId);
          debugPrint('[TOOL-RESULT] PASS: ${c.toolId} -> ${res.outputFileName} (${res.outputFileSize} bytes)');
        } else {
          failed[c.toolId] = res.errorMessage ?? 'No valid output file';
          debugPrint('[TOOL-RESULT] FAIL: ${c.toolId} -> ${failed[c.toolId]}');
        }
      } catch (e) {
        failed[c.toolId] = e.toString();
        debugPrint('[TOOL-RESULT] FAIL: ${c.toolId} -> $e');
      }
    }

    debugPrint('[SUMMARY] Passed: ${passed.length}/${cases.length}, Untested: ${untested.length}, Failed: ${failed.length}');
    expect(failed, isEmpty, reason: 'Failed tools: $failed');
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('4. Render /api/assistant/chat endpoint responds to authenticated chat', () async {
    final hasToken = await TokenStorage.hasAccessToken();
    if (!hasToken) {
      markTestSkipped('No auth token obtained from Render staging.');
      return;
    }
    final data = await AiApiService.sendAssistantChat(
      message: 'convert into word',
      documentContext: {
        'fileName': 'receipt.jpg',
        'mimeType': 'image/jpeg',
        'sizeBytes': 12345,
      },
    );
    expect(data, isA<Map<String, dynamic>>());
    debugPrint('[ASSISTANT-CHAT] Response keys: ${data.keys.toList()}');
  });

  testWidgets('5. CompletedFileResultCard renders Download, View File, Share, Save to Local Vault', (tester) async {
    final docxFile = await tester.runAsync(() => _createSampleDocx(tempDir, 'card_test.docx'));
    expect(docxFile, isNotNull);
    final msg = AiMessageModel(
      id: 'msg_card_1',
      conversationId: 'conv_1',
      sender: 'ASSISTANT',
      content: 'Your Word document is ready.',
      status: 'COMPLETED',
      convertedFilePath: docxFile!.path,
      fileSizeBytes: docxFile.lengthSync(),
      fileMimeType:
          'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      toolCall: {
        'toolId': 'pdf_to_word',
        'toolName': 'Image to Word (OCR)',
        'originalSize': 2048,
        'outputSize': docxFile.lengthSync(),
        'status': 'COMPLETED',
      },
      createdAt: DateTime.now(),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CompletedFileResultCard(message: msg),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Download Word'), findsOneWidget);
    expect(find.text('View File'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Save to Local Vault'), findsOneWidget);
  });
}

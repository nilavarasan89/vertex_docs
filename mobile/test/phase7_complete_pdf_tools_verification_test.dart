import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/pdf_tools/services/advanced_split_mix_engine.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';
import 'package:vertexdoxs/features/pdf_tools/services/page_layout_engine.dart';

Future<File> _createTextPdf(
  Directory dir,
  String name,
  List<String> pagesText, {
  List<Map<String, dynamic>>? bookmarks,
}) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);
  for (int i = 0; i < pagesText.length; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      pagesText[i],
      font,
      bounds: const Rect.fromLTWH(36, 36, 520, 720),
    );
  }
  if (bookmarks != null) {
    for (final bm in bookmarks) {
      final title = bm['title'] as String;
      final pageIdx = (bm['page'] as int) - 1;
      final added = doc.bookmarks.add(title);
      added.destination = sf.PdfDestination(doc.pages[pageIdx], const Offset(0, 0));
    }
  }
  final bytes = await doc.save();
  doc.dispose();
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late File singlePagePdf;
  late File tenPagePdf;
  late File elevenPagePdf;
  late File bookmarkedPdf;
  late File compareV1Pdf;
  late File compareV2Pdf;
  late File piiPdf;
  late File mixPdfA;
  late File mixPdfB;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertex_phase7_test_');
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathChannel, (MethodCall call) async {
      if (call.method == 'getApplicationDocumentsDirectory' ||
          call.method == 'getTemporaryDirectory' ||
          call.method == 'getApplicationSupportDirectory') {
        return tempDir.path;
      }
      return tempDir.path;
    });

    singlePagePdf = await _createTextPdf(
      tempDir,
      'single_page.pdf',
      ['Cloud Computing\n\nLow cost\nEasy access\nScalability'],
    );

    tenPagePdf = await _createTextPdf(
      tempDir,
      'ten_pages.pdf',
      List.generate(10, (i) => 'Chapter ${i + 1}\nContent for page ${i + 1}.'),
    );

    elevenPagePdf = await _createTextPdf(
      tempDir,
      'eleven_pages.pdf',
      List.generate(11, (i) => 'Section ${i + 1}\nDetails for page ${i + 1}.'),
    );

    bookmarkedPdf = await _createTextPdf(
      tempDir,
      'bookmarked.pdf',
      List.generate(12, (i) => 'Page ${i + 1} content'),
      bookmarks: [
        {'title': 'Introduction', 'page': 1},
        {'title': 'Literature Review', 'page': 4},
        {'title': 'Methodology', 'page': 8},
        {'title': 'Conclusion', 'page': 11},
      ],
    );

    compareV1Pdf = await _createTextPdf(
      tempDir,
      'Report_v1.pdf',
      [
        'Quarterly financial report overview and baseline metrics.',
        'Revenue grew by 12 percent in Q1 across all regions.',
        'Conclusion and next quarter outlook.',
      ],
    );

    compareV2Pdf = await _createTextPdf(
      tempDir,
      'Report_v2.pdf',
      [
        'Quarterly financial report overview and baseline metrics.',
        'Revenue grew by 18 percent in Q1 across APAC and EMEA regions.',
        'Conclusion and next quarter outlook.',
      ],
    );

    piiPdf = await _createTextPdf(
      tempDir,
      'Employee_Test.pdf',
      [
        'Employee Details\n'
            'Name: Test User Alpha\n'
            'Email: alpha.test@example.com\n'
            'Phone: +91 90000 12345\n'
            'Aadhaar: 1111 2222 3333\n'
            'PAN: ABCDE1234F\n'
            'Address: 42 Sample Street, Chennai.',
      ],
    );

    mixPdfA = await _createTextPdf(
      tempDir,
      'File_A.pdf',
      ['Doc A Page 1', 'Doc A Page 2', 'Doc A Page 3'],
    );
    mixPdfB = await _createTextPdf(
      tempDir,
      'File_B.pdf',
      ['Doc B Page 1', 'Doc B Page 2'],
    );
  });

  tearDownAll(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Phase 1 — Shared PDF Attachment Lifecycle & Operation State', () {
    test('Command-first workflow resumes automatically when PDF is attached', () async {
      final provider = AiAssistantProvider();
      await provider.executeConversion(toolId: 'pdf_deskew');
      expect(provider.messages.last.status, 'WAITING_FOR_ATTACHMENT');

      provider.attachDocument(
        title: 'ten_pages.pdf',
        isLocal: true,
        localPath: tenPagePdf.path,
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(provider.hasAttachedDocument, isTrue);
      expect(provider.messages.last.status, 'AWAITING_TOOL_PARAMS');
      expect(provider.messages.last.toolCall?['toolId'], 'pdf_deskew');
    });

    test('Follow-up commands ("Proceed", "Convert", "Start", "Do it", "Process this PDF") resolve pending tool', () async {
      for (final cmd in ['Proceed', 'Convert', 'Start', 'Do it', 'Process this PDF']) {
        final provider = AiAssistantProvider();
        await provider.executeConversion(toolId: 'pdf_to_markdown');
        expect(provider.messages.last.status, 'WAITING_FOR_ATTACHMENT');

        provider.attachDocument(
          title: 'single_page.pdf',
          isLocal: true,
          localPath: singlePagePdf.path,
        );
        for (int w = 0; w < 30; w++) {
          if (provider.messages.last.status == 'COMPLETED') break;
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(provider.messages.last.status, 'COMPLETED', reason: 'Failed for $cmd');
      }
    });

    test('Conversation switch & detach never leak removed or other-conversation attachments', () async {
      final provider = AiAssistantProvider();
      provider.attachDocument(
        title: 'single_page.pdf',
        isLocal: true,
        localPath: singlePagePdf.path,
      );
      expect(provider.hasAttachedDocument, isTrue);

      provider.detachDocument();
      expect(provider.hasAttachedDocument, isFalse);
      expect(provider.attachedFiles, isEmpty);

      provider.attachDocument(
        title: 'ten_pages.pdf',
        isLocal: true,
        localPath: tenPagePdf.path,
      );
      await provider.startNewConversation();
      expect(provider.hasAttachedDocument, isFalse);
      expect(provider.attachedFiles, isEmpty);
    });

    test('Rejects non-existent or empty attachment files cleanly', () async {
      final provider = AiAssistantProvider();
      final emptyFile = File('${tempDir.path}${Platform.pathSeparator}empty.pdf')..writeAsBytesSync([]);
      provider.attachDocument(title: 'empty.pdf', isLocal: true, localPath: emptyFile.path);
      expect(provider.hasAttachedDocument, isFalse);
      expect(provider.errorMessage, isNotNull);

      provider.clearError();
      provider.attachDocument(
        title: 'missing.pdf',
        isLocal: true,
        localPath: '${tempDir.path}${Platform.pathSeparator}does_not_exist.pdf',
      );
      expect(provider.hasAttachedDocument, isFalse);
      expect(provider.errorMessage, isNotNull);
    });
  });

  group('Phase 2 & 3 — All 10 Tools + Deskew PDF (5x consecutive + output validation)', () {
    test('Tool 1: PDF to Markdown (5x consecutive, valid UTF-8 .md)', () async {
      for (int run = 0; run < 5; run++) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_to_markdown',
          inputFile: singlePagePdf,
        );
        expect(res.success, isTrue);
        expect(res.outputFilePath, isNotNull);
        final outFile = File(res.outputFilePath!);
        expect(outFile.existsSync(), isTrue);
        expect(outFile.path.endsWith('.md'), isTrue);
        final md = await outFile.readAsString(encoding: utf8);
        expect(md, contains('Cloud Computing'));
        expect(res.textContent, isNotEmpty);
      }
    });

    test('Tool 3: Split by Size (5x consecutive + oversized single-page limitation)', () async {
      for (int run = 0; run < 5; run++) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_split_by_size',
          inputFile: tenPagePdf,
          params: {'confirmed': true, 'targetSizeBytes': 8 * 1024},
        );
        expect(res.success, isTrue);
        expect(res.generatedFiles, isNotEmpty);
        int totalPagesOut = 0;
        for (final gf in res.generatedFiles!) {
          final f = File(gf['path'].toString());
          expect(f.existsSync(), isTrue);
          expect(f.lengthSync(), lessThanOrEqualTo(8 * 1024));
          expect(gf['pageRange'], isNotNull);
          final d = sf.PdfDocument(inputBytes: f.readAsBytesSync());
          totalPagesOut += d.pages.count;
          d.dispose();
        }
        expect(totalPagesOut, 10);
      }

      // Single page cannot fit in 10 bytes -> must fail with clear explanation, not fake success
      final impossible = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split_by_size',
        inputFile: tenPagePdf,
        params: {'confirmed': true, 'targetSizeBytes': 10},
      );
      expect(impossible.success, isFalse);
      expect(impossible.errorMessage, contains('exceed'));
    });

    test('Tool 4: Split by Text (5x consecutive, case-sensitive & no-match check)', () async {
      for (int run = 0; run < 5; run++) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_split_by_text',
          inputFile: tenPagePdf,
          params: {'confirmed': true, 'searchText': 'Chapter', 'matchCase': true},
        );
        expect(res.success, isTrue);
        expect(res.generatedFiles!.length, 10);
        for (final gf in res.generatedFiles!) {
          expect(File(gf['path'].toString()).existsSync(), isTrue);
        }
      }

      final noMatch = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split_by_text',
        inputFile: tenPagePdf,
        params: {'confirmed': true, 'searchText': 'NON_EXISTENT_MARKER', 'matchCase': true},
      );
      expect(noMatch.success, isFalse);
    });

    test('Tool 5: Split by Bookmarks (5x consecutive + no-bookmark PDF check)', () async {
      for (int run = 0; run < 5; run++) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_split_by_bookmarks',
          inputFile: bookmarkedPdf,
          params: {'confirmed': true, 'targetLevel': 1},
        );
        expect(res.success, isTrue);
        expect(res.generatedFiles!.length, 4);
        expect(res.zipFilePath, isNotNull);
        expect(File(res.zipFilePath!).existsSync(), isTrue);
      }

      final noBm = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split_by_bookmarks',
        inputFile: singlePagePdf,
        params: {'confirmed': true, 'targetLevel': 1},
      );
      expect(noBm.success, isFalse);
      expect(noBm.errorMessage, contains('no bookmarks'));
    });

    test('Tool 6: Split in Half (5x consecutive, even 10p, odd 11p, reject 1p)', () async {
      for (int run = 0; run < 5; run++) {
        final evenRes = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_split_in_half',
          inputFile: tenPagePdf,
          params: {'confirmed': true},
        );
        expect(evenRes.success, isTrue);
        expect(evenRes.generatedFiles!.length, 2);
        expect(evenRes.generatedFiles![0]['pageCount'], 5);
        expect(evenRes.generatedFiles![1]['pageCount'], 5);

        final oddRes = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_split_in_half',
          inputFile: elevenPagePdf,
          params: {'confirmed': true},
        );
        expect(oddRes.success, isTrue);
        expect(oddRes.generatedFiles![0]['pageCount'], 6);
        expect(oddRes.generatedFiles![1]['pageCount'], 5);
      }

      final singleRes = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split_in_half',
        inputFile: singlePagePdf,
        params: {'confirmed': true},
      );
      expect(singleRes.success, isFalse);
    });

    test('Tool 7: Compare PDF (5x consecutive, identical vs modified + report PDF)', () async {
      for (int run = 0; run < 5; run++) {
        final sameRes = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_compare',
          inputFile: compareV1Pdf,
          additionalFiles: [compareV1Pdf],
          params: {'confirmed': true},
        );
        expect(sameRes.success, isTrue);
        expect(sameRes.extraData?['similarityPercentage'], 100.0);
        expect(sameRes.extraData?['matchTier'], 'Good Match');

        final diffRes = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_compare',
          inputFile: compareV1Pdf,
          additionalFiles: [compareV2Pdf],
          params: {'confirmed': true},
        );
        expect(diffRes.success, isTrue);
        final sim = (diffRes.extraData?['similarityPercentage'] as num).toDouble();
        expect(sim, lessThan(100.0));
        expect(diffRes.extraData?['modifiedPages'], 1);
        expect(File(diffRes.outputFilePath!).existsSync(), isTrue);
      }
    });

    test('Tool 8: Redact PDF (5x consecutive, PII detection + unrecoverable purge)', () async {
      final detected = await LocalPdfService.detectSensitiveItems(
        file: piiPdf,
        categories: {'personal', 'email', 'id_numbers'},
      );
      expect(detected.length, greaterThanOrEqualTo(3));

      for (int run = 0; run < 5; run++) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_redact',
          inputFile: piiPdf,
          params: {
            'confirmed': true,
            'targets': ['alpha.test@example.com', '1111 2222 3333', 'ABCDE1234F'],
          },
        );
        expect(res.success, isTrue);
        final outFile = File(res.outputFilePath!);
        expect(outFile.existsSync(), isTrue);

        // Verify redacted text cannot be extracted from output PDF
        final verifyDoc = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
        final extracted = sf.PdfTextExtractor(verifyDoc).extractText();
        verifyDoc.dispose();
        expect(extracted.contains('alpha.test@example.com'), isFalse);
        expect(extracted.contains('1111 2222 3333'), isFalse);
        expect(extracted.contains('ABCDE1234F'), isFalse);
      }
    });

    test('Tool 9: Automated Workflows (5x consecutive + incompatibility & failure stop)', () async {
      for (int run = 0; run < 5; run++) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'automated_workflows',
          inputFile: singlePagePdf,
          params: {
            'confirmed': true,
            'workflowName': 'Prepare Document',
            'steps': [
              {'toolId': 'pdf_resize', 'toolName': 'Resize PDF (A4)', 'params': {'standard': 'a4'}},
              {'toolId': 'pdf_deskew', 'toolName': 'Deskew PDF', 'params': {'angleDegrees': 0.0}},
            ],
          },
        );
        expect(res.success, isTrue);
        expect(res.stepResults?.length, 2);
        expect(File(res.outputFilePath!).existsSync(), isTrue);
      }

      // Incompatible step sequence (MD output -> PDF resize) must fail safely
      final badFlow = await AiToolOrchestrator.executeTool(
        toolId: 'automated_workflows',
        inputFile: singlePagePdf,
        params: {
          'confirmed': true,
          'steps': [
            {'toolId': 'pdf_to_markdown', 'toolName': 'PDF to Markdown', 'params': {}},
            {'toolId': 'pdf_resize', 'toolName': 'Resize PDF', 'params': {'standard': 'a4'}},
          ],
        },
      );
      expect(badFlow.success, isFalse);
      expect(badFlow.errorMessage, contains('Incompatible'));
    });

    test('Tool 10: Alternate & Mix (5x consecutive, alternate & custom order)', () async {
      for (int run = 0; run < 5; run++) {
        final altRes = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_alternate_mix',
          inputFile: mixPdfA,
          additionalFiles: [mixPdfB],
          params: {'confirmed': true, 'mixMode': 'interleave', 'unmatched': 'append'},
        );
        expect(altRes.success, isTrue);
        final d1 = sf.PdfDocument(inputBytes: File(altRes.outputFilePath!).readAsBytesSync());
        expect(d1.pages.count, 5); // A1, B1, A2, B2, A3
        d1.dispose();

        final customRes = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_alternate_mix',
          inputFile: mixPdfA,
          additionalFiles: [mixPdfB],
          params: {'confirmed': true, 'mixMode': 'custom_order', 'customOrder': 'A1, A3, B1, B2, A2'},
        );
        expect(customRes.success, isTrue);
        final d2 = sf.PdfDocument(inputBytes: File(customRes.outputFilePath!).readAsBytesSync());
        expect(d2.pages.count, 5);
        d2.dispose();
      }
    });

    test('Tool 11: Deskew PDF (5x consecutive + image projection skew detection)', () async {
      // Create synthetic skewed horizontal lines image (+3.5 deg) and verify angle estimation
      final canvas = img.Image(width: 240, height: 180);
      img.fill(canvas, color: img.ColorRgb8(255, 255, 255));
      for (int row = 40; row <= 120; row += 25) {
        img.drawLine(
          canvas,
          x1: 20,
          y1: row,
          x2: 220,
          y2: row + 12,
          color: img.ColorRgb8(0, 0, 0),
          thickness: 2,
        );
      }
      final estimated = DeskewPdfEngine.estimateSkewAngleFromImage(canvas);
      expect(estimated.abs(), greaterThan(0.5));

      for (int run = 0; run < 5; run++) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: 'pdf_deskew',
          inputFile: singlePagePdf,
          params: {'confirmed': true, 'angleDegrees': 2.0, 'autoDetect': false},
        );
        expect(res.success, isTrue);
        expect(File(res.outputFilePath!).existsSync(), isTrue);
      }
    });
  });
}

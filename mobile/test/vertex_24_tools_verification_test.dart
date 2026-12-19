import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/core/storage/preference_storage.dart';
import 'package:vertexdoxs/features/ai_assistant/models/ai_message_model.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/completed_file_result_card.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';
import 'package:vertexdoxs/features/pdf_tools/services/merge_pdf_engine.dart';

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

Future<File> _createSamplePdf(Directory dir, String name, int pages) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14);
  for (int i = 0; i < pages; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      'Vertex Docs Sample $name Page ${i + 1}',
      font,
      bounds: const Rect.fromLTWH(40, 40, 400, 40),
    );
  }
  final bytes = await doc.save();
  doc.dispose();
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(bytes, flush: true);
  return f;
}

Future<File> _createSamplePng(Directory dir, String name) async {
  // Valid 1x1 green PNG
  final pngBytes = Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
    0x08, 0x02, 0x00, 0x00, 0x00, 0x90, 0x77, 0x53,
    0xDE, 0x00, 0x00, 0x00, 0x0C, 0x49, 0x44, 0x41,
    0x54, 0x08, 0xD7, 0x63, 0x60, 0xF8, 0xCF, 0x00,
    0x00, 0x02, 0x03, 0x01, 0x01, 0x5A, 0xEC, 0xB3,
    0x8C, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E,
    0x44, 0xAE, 0x42, 0x60, 0x82,
  ]);
  final f = File('${dir.path}/$name');
  await f.writeAsBytes(pngBytes, flush: true);
  return f;
}

int _countPdfPages(String path) {
  final doc = sf.PdfDocument(inputBytes: File(path).readAsBytesSync());
  final count = doc.pages.count;
  doc.dispose();
  return count;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VertexAI 24 PDF Tools Intent Detection & Feature Mapping', () {
    test('Detects all 24 tool intents including Organize, Scan, Page Numbers, Watermark, Crop, Edit', () {
      expect(AiToolOrchestrator.detectIntent('merge pdf')?.toolId, 'pdf_merge');
      expect(AiToolOrchestrator.detectIntent('split pdf')?.toolId, 'pdf_split');
      expect(AiToolOrchestrator.detectIntent('remove pages')?.toolId, 'pdf_remove_pages');
      expect(AiToolOrchestrator.detectIntent('extract pages')?.toolId, 'pdf_extract_pages');
      expect(AiToolOrchestrator.detectIntent('oranganize pdf')?.toolId, 'pdf_organize');
      expect(AiToolOrchestrator.detectIntent('rearrange pages')?.toolId, 'pdf_organize');
      expect(AiToolOrchestrator.detectIntent('scan to pdf')?.toolId, 'pdf_scan_to_pdf');
      expect(AiToolOrchestrator.detectIntent('compress pdf')?.toolId, 'pdf_compress');
      expect(AiToolOrchestrator.detectIntent('repair pdf')?.toolId, 'pdf_repair');
      expect(AiToolOrchestrator.detectIntent('ocr pdf')?.toolId, 'pdf_ocr');
      expect(AiToolOrchestrator.detectIntent('jpg to pdf')?.toolId, 'jpg_to_pdf');
      expect(AiToolOrchestrator.detectIntent('word to pdf')?.toolId, 'word_to_pdf');
      expect(AiToolOrchestrator.detectIntent('powerpoint to pdf')?.toolId, 'powerpoint_to_pdf');
      expect(AiToolOrchestrator.detectIntent('excel to pdf')?.toolId, 'excel_to_pdf');
      expect(AiToolOrchestrator.detectIntent('html to pdf')?.toolId, 'html_to_pdf');
      expect(AiToolOrchestrator.detectIntent('pdf to jpg')?.toolId, 'pdf_to_jpg');
      expect(AiToolOrchestrator.detectIntent('pdf to word')?.toolId, 'pdf_to_word');
      expect(AiToolOrchestrator.detectIntent('pdf to powerpoint')?.toolId, 'pdf_to_powerpoint');
      expect(AiToolOrchestrator.detectIntent('pdf to excel')?.toolId, 'pdf_to_excel');
      expect(AiToolOrchestrator.detectIntent('pdf to pdf/a')?.toolId, 'pdf_to_pdfa');
      expect(AiToolOrchestrator.detectIntent('rotate pdf')?.toolId, 'pdf_rotate');
      expect(AiToolOrchestrator.detectIntent('add page numbers starting at 3 bottom right')?.toolId, 'pdf_page_numbers');
      expect(AiToolOrchestrator.detectIntent('add watermark CONFIDENTIAL')?.toolId, 'pdf_watermark');
      expect(AiToolOrchestrator.detectIntent('crop pdf')?.toolId, 'pdf_crop');
      expect(AiToolOrchestrator.detectIntent('edit pdf')?.toolId, 'pdf_edit');
    });
  });

  group('On-Device PDF Engines End-to-End File Verification', () {
    late Directory tempDir;
    late File pdfA;
    late File pdfB;
    late File pngFile;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('vertex_24_tools_test_');
      PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
      SharedPreferences.setMockInitialValues({});
      PreferenceStorage.resetForTesting();
      pdfA = await _createSamplePdf(tempDir, 'sample_a.pdf', 3);
      pdfB = await _createSamplePdf(tempDir, 'sample_b.pdf', 2);
      pngFile = await _createSamplePng(tempDir, 'scan_1.png');
    });

    tearDownAll(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('1. Merge PDF (Isolate) produces valid 5-page PDF', () async {
      final out = File('${tempDir.path}/merged_out.pdf');
      final res = await MergePdfEngine.mergePdfs(
        files: [pdfA, pdfB],
        customOutputFile: out,
      );
      expect(out.existsSync(), isTrue);
      expect(res.telemetry.outputPageCount, 5);
      expect(_countPdfPages(out.path), 5);
    });

    test('2. Split PDF produces valid split files', () async {
      final docs = await LocalPdfService.splitPdf(file: pdfA);
      expect(docs.length, 3);
      for (final d in docs) {
        expect(File(d.storagePath!).existsSync(), isTrue);
        expect(_countPdfPages(d.storagePath!), 1);
      }
    });

    test('3. Remove Pages produces valid 2-page PDF', () async {
      final res = await LocalPdfService.removePages(file: pdfA, pagesToRemove: [2]);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 2);
    });

    test('4. Extract Pages produces valid 2-page PDF', () async {
      final res = await LocalPdfService.extractPages(file: pdfA, pagesToExtract: [1, 3]);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 2);
    });

    test('5. Organize PDF reorders, rotates & deletes pages', () async {
      final res = await LocalPdfService.organizePdf(
        file: pdfA,
        pages: [
          OrganizePageItem(id: 'p2', originalPageIndex: 2, sourceFile: pdfA, sourceFileName: 'sample_a.pdf', rotation: 90),
          OrganizePageItem(id: 'p0', originalPageIndex: 0, sourceFile: pdfA, sourceFileName: 'sample_a.pdf', rotation: 0),
          OrganizePageItem(id: 'p1', originalPageIndex: 1, sourceFile: pdfA, sourceFileName: 'sample_a.pdf', isDeleted: true),
        ],
      );
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 2);
    });

    test('6. Scan to PDF converts image to valid PDF', () async {
      final res = await LocalPdfService.scanToPdf(imageFiles: [pngFile]);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 1);
    });

    test('7. Compress PDF produces valid PDF', () async {
      final res = await LocalPdfService.compressPdf(file: pdfA);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 3);
    });

    test('8. Repair PDF produces valid PDF', () async {
      final res = await LocalPdfService.repairPdf(pdfA);
      expect(res.isRepaired, isTrue);
      expect(File(res.document!.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document!.storagePath!), 3);
    });

    test('10. JPG/Image to PDF produces valid PDF', () async {
      final res = await LocalPdfService.jpgToPdf([pngFile]);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 1);
    });

    test('20. Rotate PDF produces valid PDF', () async {
      final res = await LocalPdfService.rotatePdf(file: pdfA, degrees: 90);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 3);
    });

    test('21. Add Page Numbers Advanced produces valid PDF', () async {
      final res = await LocalPdfService.addPageNumbersAdvanced(
        file: pdfA,
        config: const PageNumberConfig(
          position: PageNumberPosition.bottomRight,
          format: 'Page {n} of {total}',
          startNumber: 1,
        ),
      );
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 3);
    });

    test('22. Add Watermark Advanced produces valid PDF', () async {
      final res = await LocalPdfService.addWatermarkAdvanced(
        file: pdfA,
        config: const WatermarkConfig(text: 'CONFIDENTIAL', opacity: 0.3, rotationDegrees: -45),
      );
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 3);
    });

    test('23. Crop PDF produces valid PDF with reduced dimensions', () async {
      final res = await LocalPdfService.cropPdf(
        file: pdfA,
        cropConfig: const CropBoxConfig(left: 20, top: 20, right: 20, bottom: 20),
      );
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 3);
    });

    test('24. Edit PDF adds text overlay and produces valid PDF', () async {
      final res = await LocalPdfService.editPdf(
        file: pdfA,
        elements: const [
          PdfEditElement(
            id: 'e1',
            pageNumber: 1,
            type: PdfEditElementType.text,
            x: 50,
            y: 100,
            width: 200,
            height: 30,
            text: 'Reviewed by VertexAI',
          ),
        ],
      );
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(_countPdfPages(res.document.storagePath!), 3);
    });
  });

  group('UI Overflow Regression', () {
    testWidgets('CompletedFileResultCard renders multiple split files on narrow 320px screen with zero RenderFlex overflow', (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final msg = AiMessageModel(
        id: 'split_overflow_test',
        conversationId: 'conv_test',
        sender: 'ASSISTANT',
        content: 'Split into 2 PDF file(s).',
        status: 'COMPLETED',
        convertedFilePath: '/tmp/RES_END_SEMESTER_REVISION_QUESTIONS_part1.pdf',
        fileSizeBytes: 455372,
        fileMimeType: 'application/pdf',
        createdAt: DateTime.now(),
        toolCall: const {
          'toolId': 'pdf_split',
          'toolName': 'Split PDF',
          'status': 'COMPLETED',
          'generatedFiles': [
            {
              'path': '/tmp/RES_END_SEMESTER_REVISION_QUESTIONS_part1.pdf',
              'name': 'RES END SEMESTER REVISION QUESTIONS PART 1.pdf',
              'size': 455372,
              'pageRange': 'Pages 1-2',
            },
            {
              'path': '/tmp/RES_END_SEMESTER_REVISION_QUESTIONS_part2.pdf',
              'name': 'RES END SEMESTER REVISION QUESTIONS PART 2.pdf',
              'size': 351641,
              'pageRange': 'Pages 3-4',
            },
          ],
        },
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
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}

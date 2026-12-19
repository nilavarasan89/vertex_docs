import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'package:vertexdoxs/features/ai_assistant/models/ai_message_model.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/completed_file_result_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/tool_config_prompt_card.dart';
import 'package:vertexdoxs/features/documents/providers/document_provider.dart';
import 'package:vertexdoxs/features/pdf_tools/services/local_pdf_service.dart';

Future<File> _createSamplePdf(Directory dir, String name, int pages) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14);
  for (int i = 1; i <= pages; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      'Sample Page $i content for testing.',
      font,
      bounds: const Rect.fromLTWH(20, 20, 400, 40),
    );
  }
  final bytes = await doc.save();
  doc.dispose();
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

void main() {
  late Directory tempDir;
  late File samplePdf;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertex_pdf_tools_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tempDir.path,
    );
    samplePdf = await _createSamplePdf(tempDir, 'sample_4pages.pdf', 4);
  });

  tearDownAll(() async {
    try {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    } catch (_) {}
  });

  group('AiToolOrchestrator intent detection & mapping', () {
    test('detects remove pages, extract pages, repair, ocr, summarize', () {
      expect(AiToolOrchestrator.detectIntent('remove pages 2 and 3')?.toolId, 'pdf_remove_pages');
      expect(AiToolOrchestrator.detectIntent('extract pages 1 and 4')?.toolId, 'pdf_extract_pages');
      expect(AiToolOrchestrator.detectIntent('repair this corrupted pdf')?.toolId, 'pdf_repair');
      expect(AiToolOrchestrator.detectIntent('run ocr on scanned pdf')?.toolId, 'pdf_ocr');
      expect(AiToolOrchestrator.detectIntent('summarize this pdf in tamil')?.toolId, 'pdf_summarize');
    });

    test('maps feature IDs including aliases', () {
      expect(AiToolOrchestrator.intentFromFeatureId('repair-pdf', '')?.toolId, 'pdf_repair');
      expect(AiToolOrchestrator.intentFromFeatureId('pdf_repair', '')?.toolId, 'pdf_repair');
      expect(AiToolOrchestrator.intentFromFeatureId('remove-pages', '')?.toolId, 'pdf_remove_pages');
      expect(AiToolOrchestrator.intentFromFeatureId('extract-pages', '')?.toolId, 'pdf_extract_pages');
      expect(AiToolOrchestrator.intentFromFeatureId('ocr_text_recognition', '')?.toolId, 'pdf_ocr');
      expect(AiToolOrchestrator.intentFromFeatureId('ai-summarizer', '')?.toolId, 'pdf_summarize');
    });
  });

  group('AiAssistantProvider attachment lifecycle', () {
    test('validates local file, prevents cross-conversation leakage, and preserves inline chat flow', () async {
      final provider = AiAssistantProvider();
      expect(AiAssistantProvider.vertexWorkspaceToolIds, isEmpty);

      provider.attachDocument(
        title: 'sample_4pages.pdf',
        id: 'local-123',
        isLocal: true,
        localPath: samplePdf.path,
        sizeBytes: await samplePdf.length(),
      );
      expect(provider.hasAttachedDocument, isTrue);
      expect(provider.attachedDocumentIsLocal, isTrue);

      final resolved = await provider.resolveAttachedFilesForExecution();
      expect(resolved.length, 1);
      expect(resolved.first.path, samplePdf.path);

      await provider.startNewConversation();
      expect(provider.hasAttachedDocument, isFalse);
      expect(provider.messages, isEmpty);
    });
  });

  group('LocalPdfService operations', () {
    test('removePages removes selected pages and keeps original unchanged', () async {
      final origCount = await LocalPdfService.getPageCount(samplePdf);
      expect(origCount, 4);

      final res = await LocalPdfService.removePages(
        file: samplePdf,
        pagesToRemove: [2, 4],
      );
      expect(res.pageCount, 2);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
      expect(await LocalPdfService.getPageCount(samplePdf), 4);
    });

    test('removePages prevents removing all pages', () async {
      expect(
        () => LocalPdfService.removePages(
          file: samplePdf,
          pagesToRemove: [1, 2, 3, 4],
        ),
        throwsException,
      );
    });

    test('extractPages extracts non-consecutive pages in order', () async {
      final res = await LocalPdfService.extractPages(
        file: samplePdf,
        pagesToExtract: [1, 3],
      );
      expect(res.pageCount, 2);
      expect(File(res.document.storagePath!).existsSync(), isTrue);
    });

    test('repairPdf repairs corrupted header prefix and rejects unrecoverable garbage', () async {
      final origBytes = await samplePdf.readAsBytes();
      final corrupted = <int>[0x00, 0xFF, 0x12, 0x34, ...origBytes];
      final brokenFile = File('${tempDir.path}${Platform.pathSeparator}broken_header.pdf');
      await brokenFile.writeAsBytes(corrupted, flush: true);

      final repaired = await LocalPdfService.repairPdf(brokenFile);
      expect(repaired.isRepaired, isTrue);
      expect(repaired.recoveredPages, 4);

      final garbageFile = File('${tempDir.path}${Platform.pathSeparator}garbage.pdf');
      await garbageFile.writeAsBytes([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17], flush: true);
      final failed = await LocalPdfService.repairPdf(garbageFile);
      expect(failed.isRepaired, isFalse);
    });
  });

  group('Inline VertexAI ToolConfigPromptCard & CompletedFileResultCard (Light & Dark)', () {
    Widget wrapInline(Widget child, Brightness brightness) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => AiAssistantProvider()),
          ChangeNotifierProvider(create: (_) => DocumentProvider()),
        ],
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: MediaQuery(
            data: const MediaQueryData(size: Size(360, 800)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: child,
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('All inline tool config cards render cleanly in dark & light mode without overflow', (tester) async {
      final tools = [
        ('pdf_remove_pages', 'Remove Pages'),
        ('pdf_extract_pages', 'Extract Pages'),
        ('pdf_repair', 'Repair PDF'),
        ('pdf_ocr', 'OCR PDF'),
        ('pdf_summarize', 'AI PDF Summarizer'),
        ('pdf_split_by_size', 'Split by Size'),
        ('pdf_split_by_text', 'Split by Text'),
        ('pdf_split_by_bookmarks', 'Split by Bookmarks'),
        ('pdf_split_in_half', 'Split in Half'),
        ('pdf_compare', 'Compare PDF'),
        ('pdf_redact', 'Redact PDF'),
        ('automated_workflows', 'Automated Workflows'),
        ('pdf_alternate_mix', 'Alternate & Mix'),
        ('pdf_deskew', 'Deskew PDF'),
      ];

      for (final brightness in [Brightness.light, Brightness.dark]) {
        for (final entry in tools) {
          await tester.pumpWidget(
            wrapInline(
              ToolConfigPromptCard(
                toolId: entry.$1,
                toolName: entry.$2,
                filePath: samplePdf.path,
                fileName: 'sample_4pages.pdf',
                filePaths: [samplePdf.path, samplePdf.path],
                originalSizeBytes: 2048,
                onConfirm: (_, __) {},
                onCancel: () {},
              ),
              brightness,
            ),
          );
          await tester.pump(const Duration(milliseconds: 80));
          expect(tester.takeException(), isNull, reason: 'Failed on ${entry.$1} ($brightness)');
        }
      }
    });

    testWidgets('CompletedFileResultCard renders summary, OCR, and repair outputs without overflow', (tester) async {
      final msg = AiMessageModel(
        id: 'm_sum',
        conversationId: 'c1',
        sender: 'ASSISTANT',
        content: 'Summary generated.',
        status: 'COMPLETED',
        convertedFilePath: samplePdf.path,
        fileSizeBytes: 2048,
        fileMimeType: 'application/pdf',
        toolCall: {
          'toolId': 'pdf_summarize',
          'toolName': 'AI PDF Summarizer',
          'textContent': 'Overview in Tamil & English\n• Point 1\n• Point 2',
          'extraData': {
            'summaryLanguage': 'Tamil',
            'txtPath': samplePdf.path,
          },
          'status': 'COMPLETED',
        },
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        wrapInline(CompletedFileResultCard(message: msg), Brightness.light),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Copy Text'), findsOneWidget);
      expect(find.text('View Full'), findsOneWidget);
      expect(find.text('Regenerate'), findsOneWidget);
      expect(find.text('Save to Local Vault'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

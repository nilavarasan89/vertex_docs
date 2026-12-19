import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/completed_file_result_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/tool_config_prompt_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/translate_prompt_card.dart';
import 'package:vertexdoxs/features/pdf_intelligence/models/ai_summary_model.dart';
import 'package:vertexdoxs/features/pdf_intelligence/models/pdf_translation_model.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/ai_intelligence_api_service.dart';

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

Future<File> _createTextPdf(
  Directory dir,
  String name, {
  int pageCount = 5,
  bool withBookmarks = false,
  bool withAnnotations = false,
  bool withImage = false,
  String keywordOnPage3 = 'CHAPTER_BREAK',
}) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);

  Uint8List? samplePng;
  if (withImage) {
    final im = img.Image(width: 80, height: 80);
    img.fill(im, color: img.ColorRgb8(220, 40, 40));
    samplePng = Uint8List.fromList(img.encodePng(im));
  }

  for (int p = 1; p <= pageCount; p++) {
    final page = doc.pages.add();
    final extra = p == 3 ? '\n$keywordOnPage3\n' : '';
    page.graphics.drawString(
      'Sample PDF $name - Page $p of $pageCount.$extra\nVertex Docs AI verification content.',
      font,
      bounds: const Rect.fromLTWH(20, 20, 500, 300),
    );
    if (withImage && p == 1 && samplePng != null) {
      page.graphics.drawImage(
        sf.PdfBitmap(samplePng),
        const Rect.fromLTWH(20, 180, 80, 80),
      );
    }
    if (withBookmarks) {
      final bm = doc.bookmarks.add('Section $p');
      bm.destination = sf.PdfDestination(page, const Offset(0, 0));
    }
    if (withAnnotations && p == 1) {
      page.annotations.add(
        sf.PdfPopupAnnotation(
          const Rect.fromLTWH(50, 50, 30, 30),
          'Review note on page 1',
        ),
      );
    }
  }

  final bytes = await doc.save();
  doc.dispose();
  final file = File('${dir.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

void main() {
  late Directory tempDir;
  late File pdfOdd5;
  late File pdfEven4;
  late File pdfBookmarks;
  late File pdfAnnotated;
  late File pdfWithImage;
  late File pdfSinglePage;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertex_13_tools_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);

    pdfOdd5 = await _createTextPdf(tempDir, 'Odd5.pdf', pageCount: 5);
    pdfEven4 = await _createTextPdf(tempDir, 'Even4.pdf', pageCount: 4);
    pdfBookmarks = await _createTextPdf(tempDir, 'Bookmarks.pdf', pageCount: 4, withBookmarks: true);
    pdfAnnotated = await _createTextPdf(tempDir, 'Annotated.pdf', pageCount: 3, withAnnotations: true);
    pdfWithImage = await _createTextPdf(tempDir, 'WithImage.pdf', pageCount: 2, withImage: true);
    pdfSinglePage = await _createTextPdf(tempDir, 'Single1.pdf', pageCount: 1);

    AiIntelligenceApiService.summarizeOverride = ({
      Uint8List? fileBytes,
      String? fileName,
      String? documentId,
      required SummaryMode mode,
      String? customInstruction,
      String? language,
    }) async {
      final isTamil = (language ?? '').toLowerCase().contains('tamil') ||
          (language ?? '').toLowerCase() == 'ta';
      return AiSummaryResult(
        documentTitle: fileName ?? 'doc.pdf',
        totalPages: 5,
        summary: isTamil
            ? 'தமிழ் சுருக்கம் (${mode.label}): ${fileName ?? "doc.pdf"} ஆவணத்தின் முக்கிய தகவல்கள்.'
            : 'English ${mode.label} summary for ${fileName ?? "doc.pdf"}.',
        keyTopics: const ['Topic A', 'Topic B'],
        importantFindings: const ['Finding 1'],
        conclusion: isTamil ? 'முடிவுரை' : 'Conclusion',
        pageReferences: const [PageReference(page: 1, topic: 'Intro')],
        durationMs: 42,
        jobId: 'job_test_sum',
      );
    };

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
      final isTamil = targetLanguage.toLowerCase().contains('tamil') || targetLanguage == 'ta';
      final txt = isTamil
          ? 'வணக்கம்! இது தமிழ் மொழிபெயர்ப்பு.'
          : 'Hello! This is the English translation.';
      return PdfTranslationResult(
        documentTitle: fileName ?? 'doc.pdf',
        sourceLanguage: 'English',
        targetLanguage: targetLanguage,
        mode: mode,
        originalText: 'Sample PDF content.',
        translatedText: txt,
        sideBySideEntries: [
          SideBySideEntry(original: 'Sample PDF content.', translated: txt, pageNumber: 1),
        ],
        pageReferences: selectedPages ?? const [1],
        durationMs: 55,
        jobId: 'job_test_trans',
      );
    };
  });

  tearDownAll(() async {
    AiIntelligenceApiService.summarizeOverride = null;
    AiIntelligenceApiService.translateOverride = null;
    if (tempDir.existsSync()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('Intent detection & unconfirmed guardrails', () {
    test('detectIntent routes all 13 tools without swallowing split variants', () {
      expect(AiToolOrchestrator.detectIntent('split by size 500kb')?.toolId, 'pdf_split_by_size');
      expect(AiToolOrchestrator.detectIntent('split by text')?.toolId, 'pdf_split_by_text');
      expect(AiToolOrchestrator.detectIntent('split in half')?.toolId, 'pdf_split_in_half');
      expect(AiToolOrchestrator.detectIntent('split by bookmarks')?.toolId, 'pdf_split_by_bookmarks');
      expect(AiToolOrchestrator.detectIntent('extract images')?.toolId, 'pdf_extract_images');
      expect(AiToolOrchestrator.detectIntent('grayscale pdf')?.toolId, 'pdf_grayscale');
      expect(AiToolOrchestrator.detectIntent('resize pdf to a4 landscape')?.toolId, 'pdf_resize');
      expect(AiToolOrchestrator.detectIntent('remove annotations')?.toolId, 'pdf_remove_annotations');
      expect(AiToolOrchestrator.detectIntent('deskew pdf')?.toolId, 'pdf_deskew');
      expect(AiToolOrchestrator.detectIntent('summarize pdf in tamil')?.toolId, 'pdf_summarize');
      expect(AiToolOrchestrator.detectIntent('translate pages 1-2 to tamil')?.toolId, 'pdf_translate');
      expect(AiToolOrchestrator.detectIntent('run automated workflow')?.toolId, 'automated_workflows');
      expect(AiToolOrchestrator.detectIntent('alternate and mix pdfs')?.toolId, 'pdf_alternate_mix');
    });

    test('executeTool rejects unconfirmed calls for all 13 tools', () async {
      final toolIds = [
        'pdf_split_by_size',
        'pdf_split_by_text',
        'pdf_split_in_half',
        'pdf_split_by_bookmarks',
        'pdf_extract_images',
        'pdf_grayscale',
        'pdf_resize',
        'pdf_remove_annotations',
        'pdf_deskew',
        'pdf_summarize',
        'pdf_translate',
        'automated_workflows',
        'pdf_alternate_mix',
      ];
      for (final id in toolIds) {
        final res = await AiToolOrchestrator.executeTool(
          toolId: id,
          inputFile: pdfOdd5,
          additionalFiles: [pdfEven4],
          params: const {},
        );
        expect(res.success, isFalse, reason: '$id must reject unconfirmed execution');
      }
    });

    test('Invalid and edge-case inputs return clear errors without fake success', () async {
      final noImages = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_extract_images',
        inputFile: pdfOdd5,
        params: const {'confirmed': true},
      );
      expect(noImages.success, isFalse);
      expect(noImages.errorMessage, contains('No embedded images'));

      final noBookmarks = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split_by_bookmarks',
        inputFile: pdfOdd5,
        params: const {'confirmed': true},
      );
      expect(noBookmarks.success, isFalse);
      expect(noBookmarks.errorMessage, contains('no bookmarks'));

      final noAnnotations = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_remove_annotations',
        inputFile: pdfOdd5,
        params: const {'confirmed': true},
      );
      expect(noAnnotations.success, isTrue);
      expect(noAnnotations.completionMessage, contains('No removable annotations were found'));
      expect(noAnnotations.outputFilePath, isNotNull);
      expect(File(noAnnotations.outputFilePath!).existsSync(), isTrue);

      final textNotFound = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split_by_text',
        inputFile: pdfOdd5,
        params: const {'confirmed': true, 'searchText': 'NON_EXISTENT_XYZ'},
      );
      expect(textNotFound.success, isFalse);
      expect(textNotFound.errorMessage, contains('No pages matched'));

      final singleHalf = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split_in_half',
        inputFile: pdfSinglePage,
        params: const {'confirmed': true},
      );
      expect(singleHalf.success, isFalse);
    });
  });

  group('5x consecutive execution in same conversation for all 13 tools', () {
    Future<void> runFiveTimes({
      required String toolId,
      required File primaryFile,
      List<File>? extraFiles,
      required Map<String, dynamic> Function(int iter) paramsBuilder,
    }) async {
      final provider = AiAssistantProvider();
      if (extraFiles != null && extraFiles.isNotEmpty) {
        provider.attachMultipleDocuments([
          {
            'title': primaryFile.path.split(Platform.pathSeparator).last,
            'isLocal': true,
            'localPath': primaryFile.path,
            'sizeBytes': primaryFile.lengthSync(),
            'mimeType': 'application/pdf',
          },
          for (final ef in extraFiles)
            {
              'title': ef.path.split(Platform.pathSeparator).last,
              'isLocal': true,
              'localPath': ef.path,
              'sizeBytes': ef.lengthSync(),
              'mimeType': 'application/pdf',
            },
        ]);
      } else {
        provider.attachDocument(
          title: primaryFile.path.split(Platform.pathSeparator).last,
          isLocal: true,
          localPath: primaryFile.path,
          sizeBytes: primaryFile.lengthSync(),
          mimeType: 'application/pdf',
        );
      }

      final seenOpIds = <String>{};
      for (int i = 0; i < 5; i++) {
        await provider.executeConversion(toolId: toolId);
        final msg = provider.messages.last;
        final expectedStatus =
            toolId == 'pdf_translate' ? 'AWAITING_TRANSLATE_PARAMS' : 'AWAITING_TOOL_PARAMS';
        expect(msg.status, expectedStatus, reason: '$toolId iter $i should prompt');
        final opId = msg.toolCall?['operationId']?.toString() ?? '';
        expect(opId, isNotEmpty);
        expect(seenOpIds.add(opId), isTrue, reason: '$toolId iter $i must have unique operationId');

        final p = paramsBuilder(i);
        if (toolId == 'pdf_translate') {
          await provider.startTranslationFromCard(
            messageId: msg.id,
            filePath: primaryFile.path,
            targetLanguageCode: p['targetLanguage'].toString(),
            languageName: p['languageName'].toString(),
            translationMode: p['translationMode']?.toString() ?? 'full',
            pageRange: p['pageRange']?.toString(),
            exportFormat: p['exportFormat']?.toString() ?? 'pdf',
            operationId: opId,
          );
        } else {
          await provider.submitToolConfiguration(
            messageId: msg.id,
            filePath: primaryFile.path,
            toolId: toolId,
            toolName: toolId,
            params: p,
            filePaths: [
              primaryFile.path,
              if (extraFiles != null) ...extraFiles.map((e) => e.path),
            ],
            operationId: opId,
          );
        }

        final doneMsg = provider.messages.firstWhere((m) => m.id == msg.id);
        expect(doneMsg.status, 'COMPLETED',
            reason: '$toolId iter $i failed: ${doneMsg.content}');
        expect(doneMsg.convertedFilePath, isNotNull);
        expect(File(doneMsg.convertedFilePath!).existsSync(), isTrue);
        expect(File(doneMsg.convertedFilePath!).lengthSync(), greaterThan(0));
      }
    }

    test('1. Split by Size (5x consecutive)', () async {
      await runFiveTimes(
        toolId: 'pdf_split_by_size',
        primaryFile: pdfOdd5,
        paramsBuilder: (i) => {'targetSizeBytes': 3072 + (i * 512)},
      );
    });

    test('2. Split by Text (5x consecutive)', () async {
      await runFiveTimes(
        toolId: 'pdf_split_by_text',
        primaryFile: pdfOdd5,
        paramsBuilder: (_) => {'searchText': 'CHAPTER_BREAK'},
      );
    });

    test('3. Split in Half (5x consecutive, odd pages)', () async {
      await runFiveTimes(
        toolId: 'pdf_split_in_half',
        primaryFile: pdfOdd5,
        paramsBuilder: (_) => {},
      );
    });

    test('4. Split by Bookmarks (5x consecutive)', () async {
      await runFiveTimes(
        toolId: 'pdf_split_by_bookmarks',
        primaryFile: pdfBookmarks,
        paramsBuilder: (_) => {'targetLevel': 1},
      );
    });

    test('5. Extract Images (5x consecutive)', () async {
      await runFiveTimes(
        toolId: 'pdf_extract_images',
        primaryFile: pdfWithImage,
        paramsBuilder: (_) => {},
      );
    });

    test('6. Grayscale PDF (5x consecutive)', () async {
      await runFiveTimes(
        toolId: 'pdf_grayscale',
        primaryFile: pdfEven4,
        paramsBuilder: (_) => {'dpi': 100},
      );
    });

    test('7. Resize PDF (5x consecutive)', () async {
      final standards = ['a3', 'a4', 'a5', 'letter', 'legal'];
      await runFiveTimes(
        toolId: 'pdf_resize',
        primaryFile: pdfEven4,
        paramsBuilder: (i) => {'standard': standards[i], 'orientation': i.isEven ? 'portrait' : 'landscape'},
      );
    });

    test('8. Remove Annotations (5x consecutive)', () async {
      await runFiveTimes(
        toolId: 'pdf_remove_annotations',
        primaryFile: pdfAnnotated,
        paramsBuilder: (_) => {'selectedTypes': ['Popup']},
      );
    });

    test('9. Deskew PDF (5x consecutive)', () async {
      await runFiveTimes(
        toolId: 'pdf_deskew',
        primaryFile: pdfEven4,
        paramsBuilder: (i) => {'angleDegrees': (i - 2) * 0.5, 'autoDetect': false},
      );
    });

    test('10. AI PDF Summarizer (5x consecutive, Tamil & English)', () async {
      final modes = ['quick', 'detailed', 'pageWise', 'studyNotes', 'executive'];
      await runFiveTimes(
        toolId: 'pdf_summarize',
        primaryFile: pdfOdd5,
        paramsBuilder: (i) => {
          'mode': modes[i],
          'language': i.isEven ? 'Tamil' : 'English',
        },
      );
    });

    test('11. PDF Translator (5x consecutive, Tamil & English, PDF & DOCX)', () async {
      await runFiveTimes(
        toolId: 'pdf_translate',
        primaryFile: pdfOdd5,
        paramsBuilder: (i) => {
          'targetLanguage': i.isEven ? 'ta' : 'en',
          'languageName': i.isEven ? 'Tamil' : 'English',
          'translationMode': i == 1 ? 'selected_pages' : 'full',
          if (i == 1) 'pageRange': '1-2',
          'exportFormat': i == 2 ? 'docx' : 'pdf',
        },
      );
    });

    test('12. Automated Workflows (5x consecutive)', () async {
      await runFiveTimes(
        toolId: 'automated_workflows',
        primaryFile: pdfEven4,
        paramsBuilder: (_) => {
          'steps': [
            {'toolId': 'pdf_grayscale', 'toolName': 'Grayscale PDF', 'params': {'dpi': 100}},
            {'toolId': 'pdf_resize', 'toolName': 'Resize PDF', 'params': {'standard': 'a4'}},
          ],
        },
      );
    });

    test('13. Alternate & Mix (5x consecutive, different page counts)', () async {
      await runFiveTimes(
        toolId: 'pdf_alternate_mix',
        primaryFile: pdfOdd5,
        extraFiles: [pdfEven4],
        paramsBuilder: (i) => {'mixMode': i.isEven ? 'interleave' : 'reverse_interleave'},
      );
    });

    test('Cancellation & workflow failure handling', () async {
      final provider = AiAssistantProvider();
      provider.attachDocument(
        title: 'Odd5.pdf',
        isLocal: true,
        localPath: pdfOdd5.path,
        sizeBytes: pdfOdd5.lengthSync(),
        mimeType: 'application/pdf',
      );
      await provider.executeConversion(toolId: 'pdf_resize');
      final promptMsg = provider.messages.last;
      provider.cancelPendingToolMessage(promptMsg);
      expect(provider.messages.last.status, 'CANCELLED');

      // Workflow failure should not report false success (step 2 fails cleanly on PDF without bookmarks)
      final failWf = await AiToolOrchestrator.executeTool(
        toolId: 'automated_workflows',
        inputFile: pdfOdd5,
        params: {
          'confirmed': true,
          'steps': [
            {'toolId': 'pdf_grayscale', 'toolName': 'Grayscale PDF', 'params': {'dpi': 100}},
            {'toolId': 'pdf_split_by_bookmarks', 'toolName': 'Split by Bookmarks', 'params': {}},
          ],
        },
      );
      expect(failWf.success, isFalse);
      expect(failWf.stepResults?.length, 2);
      expect(failWf.stepResults?[0]['success'], isTrue);
      expect(failWf.stepResults?[1]['success'], isFalse);
    });
  });

  group('Widget UI smoke tests', () {
    testWidgets('ToolConfigPromptCard & TranslatePromptCard & CompletedFileResultCard render cleanly',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  ToolConfigPromptCard(
                    toolId: 'pdf_resize',
                    toolName: 'Resize PDF',
                    filePath: pdfEven4.path,
                    fileName: 'Even4.pdf',
                    originalSizeBytes: pdfEven4.lengthSync(),
                    onConfirm: (_, __) {},
                    onCancel: () {},
                  ),
                  TranslatePromptCard(
                    fileName: 'Even4.pdf',
                    filePath: pdfEven4.path,
                    onTranslateConfigured: (_, __, ___, ____, _____) {},
                    onCancel: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Resize PDF Configuration'), findsOneWidget);
      expect(find.text('PDF Translator Configuration'), findsOneWidget);
      expect(find.text('Word (.docx)'), findsOneWidget);
    });
  });
}

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/tool_config_prompt_card.dart';
import 'package:vertexdoxs/features/pdf_intelligence/models/pdf_translation_model.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/ai_intelligence_api_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/cloud_translation_provider.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/pdf_translation_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/translation_model_manager.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/translation_provider.dart';
import 'package:vertexdoxs/features/pdf_tools/models/pdf_operation_models.dart';

class _FakePathProvider extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final String dirPath;
  _FakePathProvider(this.dirPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => dirPath;

  @override
  Future<String?> getTemporaryPath() async => dirPath;
}

Future<Uint8List> _createSamplePdfBytes(String text, {int pages = 2}) async {
  final doc = sf.PdfDocument();
  for (int i = 0; i < pages; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      '$text (Page ${i + 1})',
      sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14),
      bounds: const ui.Rect.fromLTWH(36, 36, 500, 200),
    );
  }
  final bytes = Uint8List.fromList(await doc.save());
  doc.dispose();
  return bytes;
}

Future<Uint8List> _createSamplePngBytes({Color color = Colors.green}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawCircle(
    const ui.Offset(24, 24),
    20,
    ui.Paint()..color = color,
  );
  final pic = recorder.endRecording();
  final img = await pic.toImage(48, 48);
  final bd = await img.toByteData(format: ui.ImageByteFormat.png);
  return bd!.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('vertexai_3tools_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('net.nfet.printing'),
      (_) async => null,
    );
  });

  tearDown(() async {
    AiIntelligenceApiService.translateOverride = null;
    CloudTranslationProvider.connectivityCheckOverride = null;
    TranslationModelManager.isModelDownloadedOverride = null;
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Task 1: PDF Translator Reliability, Retries & Tamil Unicode Output', () {
    test('Retries transient Gemini 30000ms timeout and generates valid Tamil Unicode PDF', () async {
      CloudTranslationProvider.connectivityCheckOverride = () async => true;
      int attempts = 0;
      AiIntelligenceApiService.translateOverride = ({
        fileBytes,
        fileName,
        documentId,
        required targetLanguage,
        sourceLanguage = 'auto',
        required mode,
        selectedPages,
        selectedText,
      }) async {
        attempts++;
        if (attempts == 1) {
          throw Exception('Gemini request timed out after 30000ms.');
        }
        return PdfTranslationResult(
          documentTitle: fileName ?? 'sample_en.pdf',
          originalText: selectedText ?? 'Hello! This is a sample English document for translation.',
          translatedText: 'வணக்கம்! இது ஆவணத்தின் தமிழ் மொழிபெயர்ப்பு.\n\nமுக்கிய விவரங்கள் பாதுகாப்பாக மாற்றப்பட்டன.',
          sourceLanguage: 'English',
          targetLanguage: targetLanguage,
          mode: mode,
          pageReferences: const [1, 2],
          durationMs: 1200,
          sideBySideEntries: const [],
        );
      };

      final pdfBytes = await _createSamplePdfBytes('Hello! This is a sample English document for translation.');
      final output = await PdfTranslationService().translateDocument(
        fileBytes: pdfBytes,
        fileName: 'sample_en.pdf',
        targetLanguage: findLanguageByCode('ta'),
        hybridMode: HybridTranslationMode.automatic,
      );

      expect(attempts, 2);
      expect(output.result.translatedText, contains('வணக்கம்'));
      final outFile = File(output.outputDocument.storagePath!);
      expect(outFile.existsSync(), isTrue);
      expect(outFile.lengthSync(), greaterThan(500));

      final reopened = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
      expect(reopened.pages.count, greaterThanOrEqualTo(1));
      reopened.dispose();
    });

    test('Rejects untranslated source text and surfaces MissingOfflineModelException for Tamil', () async {
      CloudTranslationProvider.connectivityCheckOverride = () async => true;
      TranslationModelManager.isModelDownloadedOverride = (_) async => false;

      AiIntelligenceApiService.translateOverride = ({
        fileBytes,
        fileName,
        documentId,
        required targetLanguage,
        sourceLanguage = 'auto',
        required mode,
        selectedPages,
        selectedText,
      }) async {
        // Simulate broken provider returning untranslated source text
        return PdfTranslationResult(
          documentTitle: fileName ?? 'untranslated.pdf',
          originalText: selectedText ?? 'Hello! This is a long English paragraph that was not translated at all. (Page 1)',
          translatedText: selectedText ?? 'Hello! This is a long English paragraph that was not translated at all. (Page 1)',
          sourceLanguage: 'English',
          targetLanguage: targetLanguage,
          mode: mode,
          pageReferences: const [1],
          durationMs: 200,
          sideBySideEntries: const [],
        );
      };

      final pdfBytes = await _createSamplePdfBytes('Hello! This is a long English paragraph that was not translated at all.', pages: 1);
      final pdfFile = File('${tempDir.path}/untranslated.pdf')..writeAsBytesSync(pdfBytes);

      final result = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_translate',
        inputFile: pdfFile,
        params: {
          'confirmed': true,
          'targetLanguage': 'ta',
          'translationMode': 'full',
        },
      );

      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Tamil'));
      expect(result.extraData?['missingOfflineLanguageCode'], 'ta');
    });
  });

  group('Task 2: Add Images & Stamps Chatbot Tool', () {
    test('Detects intent and embeds multiple PNG images/stamps into real multi-page PDF', () async {
      final intent = AiToolOrchestrator.detectIntent('Add images and stamps to my PDF.');
      expect(intent, isNotNull);
      expect(intent!.toolId, 'add-images');

      final pdfBytes = await _createSamplePdfBytes('Invoice Document', pages: 2);
      final pdfFile = File('${tempDir.path}/invoice.pdf')..writeAsBytesSync(pdfBytes);
      final logoBytes = await _createSamplePngBytes(color: Colors.green);
      final stampBytes = await _createSamplePngBytes(color: Colors.red);

      final result = await AiToolOrchestrator.executeTool(
        toolId: 'add-images',
        inputFile: pdfFile,
        params: {
          'confirmed': true,
          'overlays': [
            {
              'id': 'logo1',
              'name': 'logo.png',
              'bytes': logoBytes,
              'position': 'Top Left',
              'width': 90.0,
              'height': 90.0,
              'opacity': 1.0,
              'rotation': 0.0,
              'pageNumber': 1,
            },
            {
              'id': 'stamp1',
              'name': 'approved_stamp.png',
              'bytes': stampBytes,
              'normX': 0.62,
              'normY': 0.72,
              'width': 110.0,
              'height': 60.0,
              'opacity': 0.85,
              'rotation': -15.0,
              'applyToAllPages': true,
            },
          ],
        },
      );

      expect(result.success, isTrue, reason: result.errorMessage);
      expect(result.outputFilePath, isNotNull);
      final outFile = File(result.outputFilePath!);
      expect(outFile.existsSync(), isTrue);
      expect(outFile.lengthSync(), greaterThan(pdfFile.lengthSync()));

      final reopened = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
      expect(reopened.pages.count, 2);
      reopened.dispose();
    });

    testWidgets('Add Images & Stamps config card renders without overflow at 320px', (tester) async {
      final pdfBytes = await _createSamplePdfBytes('Test', pages: 1);
      final pdfFile = File('${tempDir.path}/ui_img.pdf')..writeAsBytesSync(pdfBytes);

      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ToolConfigPromptCard(
                toolId: 'add-images',
                toolName: 'Add Images & Stamps',
                filePath: pdfFile.path,
                fileName: 'ui_img.pdf',
                onConfirm: (_, __) {},
                onCancel: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();

      expect(find.text('Device File'), findsOneWidget);
      expect(find.text('Gallery'), findsOneWidget);
      expect(find.text('Vault'), findsOneWidget);
      expect(find.text('Add Stamp'), findsOneWidget);
      expect(find.text('Apply to PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Task 3: Add Shapes Chatbot Tool', () {
    test('Detects intent and draws all 7 vector shapes onto real PDF', () async {
      final intent = AiToolOrchestrator.detectIntent('Add shapes to my PDF.');
      expect(intent, isNotNull);
      expect(intent!.toolId, 'add-shapes');

      final pdfBytes = await _createSamplePdfBytes('Project Report', pages: 2);
      final pdfFile = File('${tempDir.path}/project.pdf')..writeAsBytesSync(pdfBytes);

      final shapes = [
        for (int i = 0; i < ShapeType.values.length; i++)
          {
            'id': 's_$i',
            'type': ShapeType.values[i].name,
            'normX': 0.1 + i * 0.08,
            'normY': 0.2 + i * 0.06,
            'width': 90.0,
            'height': 60.0,
            'strokeColor': 0xFF0E8A44,
            'fillColor': 0xFFDCF4E3,
            'fillMode': i.isEven ? 'lightTint' : 'transparent',
            'strokeWidth': 2.5,
            'opacity': 0.9,
            'rotation': i == 0 ? 10.0 : 0.0,
            'pageNumber': (i % 2) + 1,
          },
      ];

      final result = await AiToolOrchestrator.executeTool(
        toolId: 'add-shapes',
        inputFile: pdfFile,
        params: {
          'confirmed': true,
          'shapes': shapes,
        },
      );

      expect(result.success, isTrue, reason: result.errorMessage);
      final outFile = File(result.outputFilePath!);
      expect(outFile.existsSync(), isTrue);
      expect(outFile.lengthSync(), greaterThan(pdfFile.lengthSync()));

      final reopened = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
      expect(reopened.pages.count, 2);
      reopened.dispose();
    });

    testWidgets('Add Shapes config card renders all 7 shapes, places shape & supports Undo at 320px', (tester) async {
      final pdfBytes = await _createSamplePdfBytes('Shapes UI', pages: 1);
      final pdfFile = File('${tempDir.path}/ui_shapes.pdf')..writeAsBytesSync(pdfBytes);

      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ToolConfigPromptCard(
                toolId: 'add-shapes',
                toolName: 'Add Shapes',
                filePath: pdfFile.path,
                fileName: 'ui_shapes.pdf',
                onConfirm: (_, __) {},
                onCancel: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();

      for (final t in ShapeType.values) {
        expect(find.text(t.label), findsOneWidget);
      }

      await tester.tap(find.text('Place Rectangle'));
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();
      expect(find.byIcon(Icons.delete_outline_rounded), findsOneWidget);

      await tester.tap(find.byIcon(Icons.undo_rounded));
      await tester.pump();
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await tester.pump();
      expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}

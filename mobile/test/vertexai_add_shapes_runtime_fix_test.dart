import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/features/ai_assistant/models/ai_message_model.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/chat_bubble.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/completed_file_result_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/tool_config_prompt_card.dart';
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

class _TestAiProvider extends AiAssistantProvider {
  @override
  Future<void> loadConversations() async {}

  @override
  Future<void> loadUsage() async {}
}

Future<File> _createSamplePdf(Directory dir, String name, {int pages = 2}) async {
  final doc = sf.PdfDocument();
  for (int i = 0; i < pages; i++) {
    final page = doc.pages.add();
    page.graphics.drawString(
      'Sample PDF Page ${i + 1}',
      sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 14),
      bounds: const ui.Rect.fromLTWH(36, 36, 400, 100),
    );
  }
  final file = File('${dir.path}/$name')..writeAsBytesSync(Uint8List.fromList(await doc.save()));
  doc.dispose();
  return file;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    tempDir = Directory.systemTemp.createTempSync('add_shapes_fix_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('net.nfet.printing'),
      (_) async => null,
    );
  });

  tearDown(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('Add Shapes Runtime Fix & Chatbot Flow Tests', () {
    test('executeConversion("add-shapes") opens AWAITING_TOOL_PARAMS instead of failing with confirmation error', () async {
      final pdf = await _createSamplePdf(tempDir, 'vault_doc.pdf', pages: 2);
      final provider = _TestAiProvider();
      provider.attachDocument(
        title: 'vault_doc.pdf',
        isLocal: true,
        localPath: pdf.path,
        sizeBytes: pdf.lengthSync(),
      );

      await provider.executeConversion(toolId: 'add-shapes');

      expect(provider.messages.isNotEmpty, isTrue);
      final last = provider.messages.last;
      expect(last.status, 'AWAITING_TOOL_PARAMS');
      expect(last.toolCall?['toolId'], 'add-shapes');
      expect(last.content, isNot(contains('Adding shapes requires explicit confirmation')));
    });

    test('sendMessage("Add shapes to this PDF") with attached PDF opens AWAITING_TOOL_PARAMS', () async {
      final pdf = await _createSamplePdf(tempDir, 'report.pdf', pages: 2);
      final provider = _TestAiProvider();
      provider.attachDocument(
        title: 'report.pdf',
        isLocal: true,
        localPath: pdf.path,
        sizeBytes: pdf.lengthSync(),
      );

      await provider.sendMessage('Add shapes to this PDF');

      final promptMsg = provider.messages.last;
      expect(promptMsg.status, 'AWAITING_TOOL_PARAMS');
      expect(promptMsg.toolCall?['toolId'], 'add-shapes');
    });

    test('sendMessage("Add shapes to this PDF") without PDF requests attachment then opens config card on attach', () async {
      final pdf = await _createSamplePdf(tempDir, 'later.pdf', pages: 1);
      final provider = _TestAiProvider();

      await provider.sendMessage('Add shapes to this PDF');
      expect(provider.messages.last.status, 'WAITING_FOR_ATTACHMENT');

      provider.attachDocument(
        title: 'later.pdf',
        isLocal: true,
        localPath: pdf.path,
        sizeBytes: pdf.lengthSync(),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(provider.messages.last.status, 'AWAITING_TOOL_PARAMS');
      expect(provider.messages.last.toolCall?['toolId'], 'add-shapes');
    });

    test('retryToolExecution reopens Add Shapes config card with preserved shapes', () async {
      final pdf = await _createSamplePdf(tempDir, 'retry_doc.pdf', pages: 2);
      final provider = _TestAiProvider();
      final failedMsg = AiMessageModel(
        id: 'fail-shapes-1',
        conversationId: 'c1',
        sender: 'ASSISTANT',
        content: '❌ Operation failed: Adding shapes requires explicit confirmation.',
        status: 'FAILED',
        toolCall: {
          'toolId': 'add-shapes',
          'toolName': 'Add Shapes',
          'inputFilePath': pdf.path,
          'status': 'FAILED',
          'params': {
            'shapes': [
              {
                'id': 's1',
                'type': 'rectangle',
                'normX': 0.2,
                'normY': 0.2,
                'width': 120.0,
                'height': 80.0,
                'strokeColor': 0xFF0E8A44,
                'fillColor': 0xFFDCF4E3,
                'fillMode': 'lightTint',
                'strokeWidth': 2.0,
                'opacity': 0.9,
                'rotation': 15.0,
                'pageNumber': 1,
              }
            ],
          },
        },
        createdAt: DateTime.now(),
      );

      await provider.retryToolExecution(failedMsg);

      final reopened = provider.messages.last;
      expect(reopened.status, 'AWAITING_TOOL_PARAMS');
      expect(reopened.toolCall?['toolId'], 'add-shapes');
      expect(
        (reopened.toolCall?['prefillParams'] as Map?)?['shapes'],
        isA<List>().having((l) => l.length, 'preserved shapes count', 1),
      );
    });

    testWidgets('Full chatbot UI flow: Execute Add Shapes -> Config Card -> Place Shape -> Apply to PDF -> CompletedFileResultCard', (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final pdf = await _createSamplePdf(tempDir, 'e2e_shapes.pdf', pages: 2);
      final provider = _TestAiProvider();
      provider.attachDocument(
        title: 'e2e_shapes.pdf',
        isLocal: true,
        localPath: pdf.path,
        sizeBytes: pdf.lengthSync(),
      );

      await provider.executeConversion(toolId: 'add-shapes');

      await tester.pumpWidget(
        ChangeNotifierProvider<AiAssistantProvider>.value(
          value: provider,
          child: MaterialApp(
            home: Scaffold(
              body: Consumer<AiAssistantProvider>(
                builder: (_, p, __) => ListView(
                  children: p.messages.map((m) => ChatBubble(message: m)).toList(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(ToolConfigPromptCard), findsOneWidget);
      expect(find.text('Apply to PDF'), findsOneWidget);

      await tester.ensureVisible(find.text('Place Rectangle'));
      await tester.tap(find.text('Place Rectangle'));
      await tester.pump();
      await tester.ensureVisible(find.text('Apply to PDF'));
      await tester.runAsync(() async {
        await tester.tap(find.text('Apply to PDF'));
        await Future<void>.delayed(const Duration(milliseconds: 500));
      });
      await tester.pump();

      expect(find.byType(CompletedFileResultCard), findsOneWidget);
      final completedMsg = provider.messages.last;
      expect(completedMsg.status, 'COMPLETED');
      expect(completedMsg.convertedFilePath, isNotNull);
      final outFile = File(completedMsg.convertedFilePath!);
      expect(outFile.existsSync(), isTrue);
      final reopened = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
      expect(reopened.pages.count, 2);
      reopened.dispose();
    });

    for (final width in [320.0, 360.0, 390.0, 430.0]) {
      testWidgets('Add Shapes config card renders without overflow at ${width.toInt()}px', (tester) async {
        final pdf = await _createSamplePdf(tempDir, 'resp_${width.toInt()}.pdf', pages: 2);
        tester.view.physicalSize = Size(width, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: ToolConfigPromptCard(
                  toolId: 'add-shapes',
                  toolName: 'Add Shapes',
                  filePath: pdf.path,
                  fileName: 'resp_${width.toInt()}.pdf',
                  onConfirm: (_, __) {},
                  onCancel: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        for (final t in ShapeType.values) {
          expect(find.text(t.label), findsOneWidget);
        }
        expect(find.text('Opacity'), findsOneWidget);
        expect(find.text('Rotate'), findsOneWidget);
        expect(find.text('Page 1 of 2'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });
}

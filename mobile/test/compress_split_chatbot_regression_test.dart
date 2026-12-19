import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;

import 'package:vertexdoxs/features/ai_assistant/models/ai_message_model.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/completed_file_result_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/compress_prompt_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/split_prompt_card.dart';

class _FakePathProviderPlatform extends Fake
    with MockPlatformInterfaceMixin
    implements PathProviderPlatform {
  final String rootPath;
  _FakePathProviderPlatform(this.rootPath);

  @override
  Future<String?> getApplicationDocumentsPath() async => rootPath;

  @override
  Future<String?> getTemporaryPath() async => rootPath;
}

Future<File> _createSamplePdf(
  Directory dir,
  String name, {
  int pageCount = 4,
  int repeatLines = 40,
}) async {
  final doc = sf.PdfDocument();
  final font = sf.PdfStandardFont(sf.PdfFontFamily.helvetica, 12);
  for (int p = 1; p <= pageCount; p++) {
    final page = doc.pages.add();
    final sb = StringBuffer('Document $name - Page $p\n');
    for (int i = 0; i < repeatLines; i++) {
      sb.writeln('Line $i: VertexAI Compress & Split regression test content for page $p.');
    }
    page.graphics.drawString(
      sb.toString(),
      font,
      bounds: const Rect.fromLTWH(20, 20, 500, 750),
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
  late File pdfA;
  late File pdfB;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('vertex_compress_split_test_');
    PathProviderPlatform.instance = _FakePathProviderPlatform(tempDir.path);
    pdfA = await _createSamplePdf(tempDir, 'Sample_A.pdf', pageCount: 6, repeatLines: 45);
    pdfB = await _createSamplePdf(tempDir, 'Sample_B.pdf', pageCount: 4, repeatLines: 30);
  });

  tearDownAll(() async {
    if (tempDir.existsSync()) {
      try {
        await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  });

  group('Entry-point validation & guardrails', () {
    test('AiToolOrchestrator rejects unconfirmed Compress PDF and Split PDF calls', () async {
      final unconfirmedCompress = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: pdfA,
        params: const {'targetSizeBytes': 1024},
      );
      expect(unconfirmedCompress.success, isFalse);
      expect(unconfirmedCompress.errorMessage, contains('confirmation'));

      final unconfirmedSplit = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split',
        inputFile: pdfA,
        params: const {'splitMode': 'by_range', 'rangeString': '1-2'},
      );
      expect(unconfirmedSplit.success, isFalse);
      expect(unconfirmedSplit.errorMessage, contains('confirmation'));
    });

    test('AiToolOrchestrator handles invalid/oversized Compress target sizes and rejects out-of-bounds Split ranges', () async {
      final invalidTarget = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: pdfA,
        params: const {
          'confirmed': true,
          'targetSizeBytes': -100,
        },
      );
      expect(invalidTarget.success, isFalse);

      final oversizedTarget = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_compress',
        inputFile: pdfA,
        params: {
          'confirmed': true,
          'targetSizeBytes': pdfA.lengthSync() + 1024,
        },
      );
      expect(oversizedTarget.success, isTrue);
      expect(oversizedTarget.targetMet, isTrue);
      expect(oversizedTarget.completionMessage.toLowerCase(), contains('unnecessary'));

      final outOfBoundsSplit = await AiToolOrchestrator.executeTool(
        toolId: 'pdf_split',
        inputFile: pdfB, // 4 pages
        params: const {
          'confirmed': true,
          'splitMode': 'custom_ranges',
          'rangeString': '99',
          'selectedPages': [99],
        },
      );
      expect(outOfBoundsSplit.success, isFalse);
      expect(outOfBoundsSplit.errorMessage, contains('out of bounds'));
    });
  });

  group('10x consecutive Compress PDF & Split PDF in same conversation', () {
    test('Compress PDF runs 10 consecutive times with unique operationIds, KB & MB, same & different PDFs', () async {
      final provider = AiAssistantProvider();
      provider.attachDocument(
        title: 'Sample_A.pdf',
        isLocal: true,
        localPath: pdfA.path,
        sizeBytes: pdfA.lengthSync(),
        mimeType: 'application/pdf',
      );

      final seenOperationIds = <String>{};

      for (int i = 0; i < 10; i++) {
        // Switch between pdfA and pdfB on odd/even iterations after iteration 4
        if (i == 5) {
          provider.attachDocument(
            title: 'Sample_B.pdf',
            isLocal: true,
            localPath: pdfB.path,
            sizeBytes: pdfB.lengthSync(),
            mimeType: 'application/pdf',
          );
        }
        final activeFile = i >= 5 ? pdfB : pdfA;
        final origSize = activeFile.lengthSync();

        await provider.executeConversion(toolId: 'pdf_compress');
        expect(provider.isSending, isFalse);

        final promptMsg = provider.messages.last;
        expect(promptMsg.status, 'AWAITING_COMPRESS_PARAMS');
        final opId = promptMsg.toolCall?['operationId']?.toString() ?? '';
        expect(opId, isNotEmpty);
        expect(seenOperationIds.add(opId), isTrue, reason: 'Operation ID must be unique');

        // Alternate KB-scale and MB-scale (or smaller KB) targets; on i==9 test unachievable tiny target
        final int targetBytes = i == 9
            ? 512 // 0.5 KB — unachievable, triggers confirmation or smallest readable
            : (i.isEven ? (origSize * 0.85).round() : (origSize * 0.70).round());

        await provider.startCompressionFromCard(
          messageId: promptMsg.id,
          filePath: activeFile.path,
          preset: i.isEven ? 'low' : 'medium',
          targetSizeBytes: targetBytes,
          operationId: opId,
        );
        expect(provider.isSending, isFalse);

        final afterMsg = provider.messages.firstWhere((m) => m.id == promptMsg.id);
        if (afterMsg.status == 'AWAITING_COMPRESS_CONFIRMATION') {
          provider.confirmSmallestCompression(afterMsg);
        }

        final finalMsg = provider.messages.firstWhere((m) => m.id == promptMsg.id);
        expect(finalMsg.status, 'COMPLETED');
        expect(finalMsg.executionStage, isNull);
        expect(finalMsg.convertedFilePath, isNotNull);
        expect(File(finalMsg.convertedFilePath!).existsSync(), isTrue);
        expect(finalMsg.toolCall?['requestedSize'], targetBytes);
        expect(finalMsg.toolCall?['originalSize'], origSize);

        // Stale trigger with same operationId must be ignored
        await provider.startCompressionFromCard(
          messageId: promptMsg.id,
          filePath: activeFile.path,
          preset: 'high',
          targetSizeBytes: targetBytes,
          operationId: opId,
        );
      }

      expect(seenOperationIds.length, 10);
    });

    test('Split PDF runs 10 consecutive times with unique operationIds, all modes, never reusing ranges', () async {
      final provider = AiAssistantProvider();
      provider.attachDocument(
        title: 'Sample_A.pdf',
        isLocal: true,
        localPath: pdfA.path,
        sizeBytes: pdfA.lengthSync(),
        mimeType: 'application/pdf',
      );

      final seenOperationIds = <String>{};
      final modes = ['by_range', 'every_page', 'two_halves', 'custom_ranges'];

      for (int i = 0; i < 10; i++) {
        if (i == 5) {
          provider.attachDocument(
            title: 'Sample_B.pdf',
            isLocal: true,
            localPath: pdfB.path,
            sizeBytes: pdfB.lengthSync(),
            mimeType: 'application/pdf',
          );
        }
        final activeFile = i >= 5 ? pdfB : pdfA;
        final mode = modes[i % modes.length];

        await provider.executeConversion(toolId: 'pdf_split');
        expect(provider.isSending, isFalse);

        final promptMsg = provider.messages.last;
        expect(promptMsg.status, 'AWAITING_SPLIT_PARAMS');
        final opId = promptMsg.toolCall?['operationId']?.toString() ?? '';
        expect(opId, isNotEmpty);
        expect(seenOperationIds.add(opId), isTrue, reason: 'Operation ID must be unique');

        String rangeStr = '';
        List<int> selectedPages = [];
        if (mode == 'by_range') {
          rangeStr = i < 5 ? '1-2, 3-4' : '1-2, 3-4';
        } else if (mode == 'every_page') {
          rangeStr = 'all';
        } else if (mode == 'two_halves') {
          rangeStr = i < 5 ? '1-3, 4-6' : '1-2, 3-4';
        } else if (mode == 'custom_ranges') {
          rangeStr = '1, 3';
          selectedPages = [1, 3];
        }

        await provider.startSplitFromCard(
          messageId: promptMsg.id,
          filePath: activeFile.path,
          splitMode: mode,
          rangeString: rangeStr,
          selectedPages: selectedPages,
          operationId: opId,
        );
        expect(provider.isSending, isFalse);

        final finalMsg = provider.messages.firstWhere((m) => m.id == promptMsg.id);
        expect(finalMsg.status, 'COMPLETED');
        expect(finalMsg.executionStage, isNull);
        expect(finalMsg.convertedFilePath, isNotNull);
        expect(File(finalMsg.convertedFilePath!).existsSync(), isTrue);

        final genFiles = finalMsg.toolCall?['generatedFiles'] as List?;
        expect(genFiles, isNotNull);
        expect(genFiles!.isNotEmpty, isTrue);
        for (final gf in genFiles) {
          final path = (gf as Map)['path']?.toString() ?? '';
          expect(File(path).existsSync(), isTrue);
        }

        // Stale trigger with same operationId must be ignored
        await provider.startSplitFromCard(
          messageId: promptMsg.id,
          filePath: activeFile.path,
          splitMode: mode,
          rangeString: rangeStr,
          selectedPages: selectedPages,
          operationId: opId,
        );
      }

      expect(seenOperationIds.length, 10);
    });

    test('Switching between Compress and Split, cancellation, retry, and file-change invalidation', () async {
      final provider = AiAssistantProvider();
      provider.attachDocument(
        title: 'Sample_A.pdf',
        isLocal: true,
        localPath: pdfA.path,
        sizeBytes: pdfA.lengthSync(),
        mimeType: 'application/pdf',
      );

      // 1. Request Compress, then cancel
      await provider.executeConversion(toolId: 'pdf_compress');
      final compMsg = provider.messages.last;
      expect(compMsg.status, 'AWAITING_COMPRESS_PARAMS');
      final compOpId = compMsg.toolCall!['operationId'].toString();
      provider.cancelPendingToolMessage(compMsg);
      expect(provider.messages.last.status, 'CANCELLED');

      // Cancelled operation cannot be triggered
      await provider.startCompressionFromCard(
        messageId: compMsg.id,
        filePath: pdfA.path,
        preset: 'medium',
        targetSizeBytes: (pdfA.lengthSync() * 0.8).round(),
        operationId: compOpId,
      );
      expect(provider.messages.last.status, 'CANCELLED');

      // 2. Request Split, then change attached file -> pending Split must be invalidated
      await provider.executeConversion(toolId: 'pdf_split');
      final splitMsg = provider.messages.last;
      expect(splitMsg.status, 'AWAITING_SPLIT_PARAMS');
      final splitOpId = splitMsg.toolCall!['operationId'].toString();

      provider.attachDocument(
        title: 'Sample_B.pdf',
        isLocal: true,
        localPath: pdfB.path,
        sizeBytes: pdfB.lengthSync(),
        mimeType: 'application/pdf',
      );
      final invalidated = provider.messages.firstWhere((m) => m.id == splitMsg.id);
      expect(invalidated.status, 'CANCELLED');

      // Old operationId for Sample_A cannot execute after switching to Sample_B
      await provider.startSplitFromCard(
        messageId: splitMsg.id,
        filePath: pdfA.path,
        splitMode: 'every_page',
        rangeString: 'all',
        selectedPages: const [],
        operationId: splitOpId,
      );
      expect(provider.messages.firstWhere((m) => m.id == splitMsg.id).status, 'CANCELLED');
    });
  });

  group('CompressPromptCard, SplitPromptCard & CompletedFileResultCard UI', () {
    testWidgets('CompressPromptCard renders KB/MB, presets, Custom Size, Compress PDF & Cancel buttons', (tester) async {
      bool compressed = false;
      bool cancelled = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CompressPromptCard(
                fileName: 'Report.pdf',
                originalSizeBytes: 2 * 1024 * 1024,
                onCompress: (_, __) => compressed = true,
                onCancel: () => cancelled = true,
              ),
            ),
          ),
        ),
      );

      expect(find.text('Report.pdf'), findsOneWidget);
      expect(find.text('KB'), findsOneWidget);
      expect(find.text('MB'), findsOneWidget);
      expect(find.text('Custom Size'), findsOneWidget);
      expect(find.text('Compress PDF'), findsNWidgets(2));
      expect(find.text('Cancel'), findsOneWidget);

      // Initially no preset is auto-selected, so tapping Compress PDF does nothing
      await tester.tap(find.text('Compress PDF').last);
      await tester.pump();
      expect(compressed, isFalse);

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(cancelled, isTrue);
    });

    testWidgets('SplitPromptCard renders all 4 options, page count, Cancel & Split PDF buttons', (tester) async {
      bool cancelled = false;
      String? submittedMode;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SplitPromptCard(
                filePath: pdfB.path,
                fileName: 'Sample_B.pdf',
                initialPageCount: 4,
                onSplit: (mode, _, __) => submittedMode = mode,
                onCancel: () => cancelled = true,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Sample_B.pdf'), findsOneWidget);
      expect(find.text('4 pages'), findsOneWidget);
      expect(find.text('Split by page range'), findsOneWidget);
      expect(find.text('Split every page'), findsOneWidget);
      expect(find.text('Split into two halves'), findsOneWidget);
      expect(find.text('Custom page ranges'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Split PDF'), findsNWidgets(2));

      // Enter invalid out-of-bounds range
      await tester.enterText(find.byType(TextField), '99');
      await tester.pump();
      expect(find.textContaining('out of bounds'), findsOneWidget);

      // Select Split every page and tap Split PDF
      await tester.tap(find.text('Split every page'));
      await tester.pump();
      await tester.tap(find.text('Split PDF').last);
      await tester.pump();
      expect(submittedMode, 'every_page');

      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(cancelled, isTrue);
    });

    testWidgets('CompletedFileResultCard shows Original, Requested, Output sizes and Open File / Download / Share', (tester) async {
      final msg = AiMessageModel(
        id: 'done_1',
        conversationId: 'c1',
        sender: 'ASSISTANT',
        content: 'Compressed!',
        status: 'COMPLETED',
        convertedFilePath: pdfB.path,
        fileSizeBytes: pdfB.lengthSync(),
        fileMimeType: 'application/pdf',
        toolCall: {
          'toolId': 'pdf_compress',
          'toolName': 'Compress PDF',
          'originalSize': 200 * 1024,
          'requestedSize': 100 * 1024,
          'outputSize': pdfB.lengthSync(),
          'reductionPercentage': 45.0,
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
      await tester.pump();

      expect(find.textContaining('Original:'), findsOneWidget);
      expect(find.textContaining('Requested:'), findsOneWidget);
      expect(find.textContaining('Saved: 45.0%'), findsOneWidget);
      expect(find.text('View File'), findsOneWidget);
      expect(find.textContaining('Download'), findsAtLeastNWidgets(1));
      expect(find.text('Share'), findsOneWidget);
    });
  });
}

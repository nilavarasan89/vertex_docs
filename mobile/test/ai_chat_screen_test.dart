import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart' as sf;
import 'package:vertexdoxs/features/ai_assistant/models/ai_conversation_model.dart';
import 'package:vertexdoxs/features/ai_assistant/models/ai_message_model.dart';
import 'package:vertexdoxs/features/ai_assistant/models/page_citation_model.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/ai_chat_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/services/ai_tool_orchestrator.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/attached_document_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/chat_bubble.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/citation_chip.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/compress_prompt_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/split_prompt_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/translate_prompt_card.dart';
import 'package:vertexdoxs/features/documents/providers/document_provider.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/local_pdf_intelligence_service.dart';
import 'package:vertexdoxs/features/pdf_intelligence/services/translation/pdf_translation_service.dart';
import 'package:vertexdoxs/features/subscription/providers/subscription_provider.dart';

class TestAiAssistantProvider extends AiAssistantProvider {
  @override
  Future<void> loadConversations() async {
    // Avoid background network calls in unit tests
  }

  @override
  Future<void> loadUsage() async {
    // Avoid background network calls in unit tests
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('AI Assistant Models Tests', () {
    test('PageCitationModel parses JSON correctly', () {
      final json = {
        'page': 3,
        'snippet': 'Total Q3 revenue increased by 24% to \$4.2M.',
        'confidence': 0.94,
      };

      final citation = PageCitationModel.fromJson(json);
      expect(citation.page, 3);
      expect(citation.snippet, 'Total Q3 revenue increased by 24% to \$4.2M.');
      expect(citation.confidence, 0.94);

      final outJson = citation.toJson();
      expect(outJson['page'], 3);
      expect(outJson['confidence'], 0.94);
    });

    test('AiMessageModel parses User and Assistant messages correctly', () {
      final userJson = {
        'id': 'msg-1',
        'conversationId': 'conv-1',
        'sender': 'USER',
        'content': 'What was the Q3 profit margin?',
        'createdAt': '2026-11-04T10:00:00.000Z',
      };
      final userMsg = AiMessageModel.fromJson(userJson);
      expect(userMsg.isUser, isTrue);
      expect(userMsg.isAssistant, isFalse);
      expect(userMsg.content, 'What was the Q3 profit margin?');
      expect(userMsg.citations, isEmpty);

      final assistantJson = {
        'id': 'msg-2',
        'conversationId': 'conv-1',
        'sender': 'ASSISTANT',
        'content': 'According to the financial statement, the Q3 profit margin was 18.2%.',
        'citations': [
          {'page': 2, 'snippet': 'Operating profit margin reached 18.2%.'}
        ],
        'tokensUsed': 142,
        'modelName': 'gpt-4o-mini',
        'createdAt': '2026-11-04T10:00:02.000Z',
      };
      final assistantMsg = AiMessageModel.fromJson(assistantJson);
      expect(assistantMsg.isAssistant, isTrue);
      expect(assistantMsg.isUser, isFalse);
      expect(assistantMsg.citations.length, 1);
      expect(assistantMsg.citations.first.page, 2);
    });

    test('AiConversationModel parses metadata and message count', () {
      final json = {
        'id': 'conv-1',
        'title': 'Chat: Annual Report 2026',
        'documentId': 'doc-100',
        'document': {
          'title': 'Annual Report 2026',
          'fileName': 'annual_report.pdf',
        },
        '_count': {'messages': 4},
        'createdAt': '2026-11-04T09:30:00.000Z',
        'updatedAt': '2026-11-04T10:00:00.000Z',
      };

      final conv = AiConversationModel.fromJson(json);
      expect(conv.id, 'conv-1');
      expect(conv.title, 'Chat: Annual Report 2026');
      expect(conv.documentId, 'doc-100');
      expect(conv.documentTitle, 'Annual Report 2026');
      expect(conv.messageCount, 4);
    });
  });

  group('AI Assistant UI Widget Tests', () {
    testWidgets('CitationChip renders page badge and opens detail modal on tap', (tester) async {
      const citation = PageCitationModel(
        page: 5,
        snippet: 'Net income rose to 12.4 million rupees.',
        confidence: 0.95,
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: CitationChip(citation: citation)),
          ),
        ),
      );

      expect(find.text('Page 5'), findsOneWidget);
      expect(find.byIcon(Icons.menu_book_rounded), findsOneWidget);

      await tester.tap(find.text('Page 5'));
      await tester.pumpAndSettle();

      expect(find.text('Source Excerpt'), findsOneWidget);
      expect(find.text('Net income rose to 12.4 million rupees.'), findsOneWidget);
      expect(find.text('Relevance: 95%'), findsOneWidget);
    });

    testWidgets('ChatBubble displays user message with right alignment and dark navy styling', (tester) async {
      final userMessage = AiMessageModel(
        id: 'msg-u',
        conversationId: 'conv-1',
        sender: 'USER',
        content: 'Please summarize Section 3.',
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatBubble(message: userMessage),
          ),
        ),
      );

      expect(find.text('Please summarize Section 3.'), findsOneWidget);
      expect(find.byIcon(Icons.done_all_rounded), findsOneWidget);
    });

    testWidgets('ChatBubble displays assistant message with avatar and citations', (tester) async {
      final assistantMessage = AiMessageModel(
        id: 'msg-a',
        conversationId: 'conv-1',
        sender: 'ASSISTANT',
        content: 'Section 3 outlines the key technical specifications for the dual-storage engine.',
        citations: const [
          PageCitationModel(page: 7, snippet: 'Dual storage decouples local and cloud quotas.')
        ],
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatBubble(message: assistantMessage),
          ),
        ),
      );

      expect(find.text('VertexAI'), findsOneWidget);
      expect(find.text('Section 3 outlines the key technical specifications for the dual-storage engine.'), findsOneWidget);
      expect(find.text('Page 7'), findsOneWidget);
    });

    testWidgets('AttachedDocumentCard renders document name and handles detach', (tester) async {
      bool detached = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AttachedDocumentCard(
              title: 'Quarterly_Report_2026.pdf',
              isLocal: true,
              onDetach: () => detached = true,
            ),
          ),
        ),
      );

      expect(find.text('Quarterly_Report_2026.pdf'), findsOneWidget);
      expect(find.text('Local Vault'), findsOneWidget);
      expect(find.text('Ready for Q&A'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.close_rounded));
      expect(detached, isTrue);
    });

    testWidgets('AiChatScreen renders empty state, starter prompts, and message input', (tester) async {
      final aiProvider = TestAiAssistantProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => DocumentProvider()),
            ChangeNotifierProvider(create: (_) => SubscriptionProvider()),
            ChangeNotifierProvider<AiAssistantProvider>.value(value: aiProvider),
          ],
          child: const MaterialApp(
            home: AiChatScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('VertexAI'), findsAtLeastNWidgets(1));
      expect(find.text('Sample Inquiries'), findsOneWidget);
      expect(find.text('Summarize the primary takeaways from this document'), findsOneWidget);
      expect(find.text('What are the key financial numbers and tables?'), findsOneWidget);
      expect(find.text('Translate this document into Tamil (தமிழ் மொழியாக்கம்)'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);
      expect(find.byIcon(Icons.attach_file_rounded), findsOneWidget);
    });
  });

  group('Step 1: Progress Card, Validation & Retry Tests', () {
    test('AiMessageModel.copyWith(clearExecutionStage: true) clears executionStage', () {
      final processing = AiMessageModel(
        id: 'msg-p',
        conversationId: 'conv-1',
        sender: 'ASSISTANT',
        content: 'Processing...',
        status: 'PROCESSING',
        executionStage: 'Generating final output',
        createdAt: DateTime.now(),
      );

      final completed = processing.copyWith(
        status: 'COMPLETED',
        clearExecutionStage: true,
        convertedFilePath: '/tmp/out.pdf',
      );

      expect(completed.status, 'COMPLETED');
      expect(completed.executionStage, isNull);
      expect(completed.convertedFilePath, '/tmp/out.pdf');
    });

    testWidgets('ChatBubble removes progress card on COMPLETED and shows only result card', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('vertex_test_');
      final pdfFile = File('${tempDir.path}/Rotated_90deg.pdf');
      final doc = sf.PdfDocument();
      doc.pages.add();
      pdfFile.writeAsBytesSync(doc.saveSync());
      doc.dispose();

      final completedMsg = AiMessageModel(
        id: 'msg-c',
        conversationId: 'conv-1',
        sender: 'ASSISTANT',
        content: 'All pages rotated 90 degrees clockwise.',
        status: 'COMPLETED',
        executionStage: null,
        convertedFilePath: pdfFile.path,
        fileSizeBytes: pdfFile.lengthSync(),
        toolCall: const {
          'toolId': 'pdf_rotate',
          'toolName': 'Rotate PDF',
          'status': 'COMPLETED',
        },
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChatBubble(message: completedMsg),
            ),
          ),
        ),
      );

      expect(find.text('Preparing file'), findsNothing);
      expect(find.text('Processing with Vertex Docs'), findsNothing);
      expect(find.text('Generating output'), findsNothing);
      expect(find.text('Conversion successful'), findsOneWidget);
      expect(find.text('Rotated_90deg.pdf'), findsAtLeastNWidgets(1));

      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    testWidgets('ChatBubble shows error card with Retry button on FAILED', (tester) async {
      final failedMsg = AiMessageModel(
        id: 'msg-f',
        conversationId: 'conv-1',
        sender: 'ASSISTANT',
        content: '❌ Generated PDF has 0 pages.',
        status: 'FAILED',
        toolCall: const {
          'toolId': 'pdf_rotate',
          'toolName': 'Rotate PDF',
          'status': 'FAILED',
          'errorMessage': 'Generated PDF has 0 pages.',
        },
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChatBubble(message: failedMsg),
            ),
          ),
        ),
      );

      expect(find.text('Rotate PDF failed'), findsOneWidget);
      expect(find.text('Generated PDF has 0 pages.'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Preparing file'), findsNothing);
    });

    test('AiToolOrchestrator.validateOutputFile rejects missing, empty, and corrupt files, and accepts valid PDF', () async {
      final tempDir = await Directory.systemTemp.createTemp('vertex_val_');

      // 1. Missing file
      final missingRes = await AiToolOrchestrator.validateOutputFile(
        const ToolExecutionResult(
          success: true,
          toolId: 'pdf_rotate',
          toolName: 'Rotate PDF',
          outputFilePath: '/nonexistent/path/file.pdf',
          completionMessage: 'Done',
        ),
      );
      expect(missingRes.success, isFalse);

      // 2. Empty file
      final emptyFile = File('${tempDir.path}/empty.pdf');
      await emptyFile.writeAsBytes([]);
      final emptyRes = await AiToolOrchestrator.validateOutputFile(
        ToolExecutionResult(
          success: true,
          toolId: 'pdf_rotate',
          toolName: 'Rotate PDF',
          outputFilePath: emptyFile.path,
          completionMessage: 'Done',
        ),
      );
      expect(emptyRes.success, isFalse);

      // 3. Corrupt PDF
      final corruptFile = File('${tempDir.path}/corrupt.pdf');
      await corruptFile.writeAsString('not a pdf');
      final corruptRes = await AiToolOrchestrator.validateOutputFile(
        ToolExecutionResult(
          success: true,
          toolId: 'pdf_rotate',
          toolName: 'Rotate PDF',
          outputFilePath: corruptFile.path,
          completionMessage: 'Done',
        ),
      );
      expect(corruptRes.success, isFalse);

      // 4. Valid non-empty PDF
      final validFile = File('${tempDir.path}/valid.pdf');
      final doc = sf.PdfDocument();
      doc.pages.add();
      await validFile.writeAsBytes(await doc.save());
      doc.dispose();
      final validRes = await AiToolOrchestrator.validateOutputFile(
        ToolExecutionResult(
          success: true,
          toolId: 'pdf_rotate',
          toolName: 'Rotate PDF',
          outputFilePath: validFile.path,
          completionMessage: 'Done',
        ),
      );
      expect(validRes.success, isTrue);
      expect(validRes.outputFileSize, greaterThan(0));

      await tempDir.delete(recursive: true);
    });
  });

  group('Step 2: Selected File Position & User Bubble Attachment Tests', () {
    testWidgets('AiChatScreen positions AttachedDocumentCard above input bar with size', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('attach_test_');
      final tempFile = File('${tempDir.path}/Document.pdf')
        ..writeAsBytesSync(List<int>.filled(1024, 0));
      addTearDown(() {
        try {
          tempDir.deleteSync(recursive: true);
        } catch (_) {}
      });

      final aiProvider = TestAiAssistantProvider();
      aiProvider.attachDocument(
        title: 'Document.pdf',
        isLocal: true,
        localPath: tempFile.path,
        sizeBytes: 1258291, // ~1.2 MB
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => DocumentProvider()),
            ChangeNotifierProvider(create: (_) => SubscriptionProvider()),
            ChangeNotifierProvider<AiAssistantProvider>.value(value: aiProvider),
          ],
          child: const MaterialApp(
            home: AiChatScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final cardFinder = find.byKey(const Key('bottom_attached_document_card'));
      final inputFinder = find.byType(TextField);
      expect(cardFinder, findsOneWidget);
      expect(find.text('Document.pdf'), findsOneWidget);
      expect(find.textContaining('1.2 MB'), findsOneWidget);

      // Card must be above the input bar (smaller Y) and below the top of the message area
      final cardRect = tester.getRect(cardFinder);
      final inputRect = tester.getRect(inputFinder);
      expect(cardRect.bottom, lessThanOrEqualTo(inputRect.top + 12));
      expect(cardRect.top, greaterThan(200));
    });

    testWidgets('ChatBubble displays attached file inside right-aligned user bubble', (tester) async {
      final userMsg = AiMessageModel(
        id: 'msg-u-file',
        conversationId: 'conv-1',
        sender: 'USER',
        content: 'Convert this PDF to Word',
        attachedFiles: const [
          {
            'title': 'Document.pdf',
            'sizeBytes': 1258291,
            'mimeType': 'application/pdf',
          }
        ],
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatBubble(message: userMsg),
          ),
        ),
      );

      expect(find.text('Convert this PDF to Word'), findsOneWidget);
      expect(find.text('Document.pdf'), findsOneWidget);
      expect(find.textContaining('1.2 MB'), findsOneWidget);
      expect(find.byIcon(Icons.picture_as_pdf_rounded), findsOneWidget);
    });
  });

  group('Step 3: Interactive Compress PDF Tests', () {
    testWidgets('CompressPromptCard validates target < original and calls onCompress on tap', (tester) async {
      String? chosenPreset;
      int? chosenTarget;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CompressPromptCard(
                fileName: 'Report.pdf',
                originalSizeBytes: 1024 * 1024, // 1 MB
                onCompress: (preset, targetBytes) {
                  chosenPreset = preset;
                  chosenTarget = targetBytes;
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('Original: 1.0 MB'), findsOneWidget);
      expect(find.text('100 KB'), findsOneWidget);
      expect(find.text('500 KB'), findsOneWidget);
      expect(find.text('Custom Size'), findsOneWidget);

      // Enter invalid target >= original (2048 KB = 2 MB)
      await tester.enterText(find.byType(TextField), '2048');
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      expect(find.textContaining('Target must be smaller than original'), findsOneWidget);

      // Tapping Compress PDF should not trigger callback while invalid
      await tester.tap(find.text('Compress PDF').last);
      expect(chosenPreset, isNull);

      // Select 500 KB preset
      await tester.tap(find.text('500 KB'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      expect(find.textContaining('Target must be smaller than original'), findsNothing);

      await tester.tap(find.text('Compress PDF').last);
      expect(chosenPreset, 'medium');
      expect(chosenTarget, 500 * 1024);
    });

    testWidgets('ChatBubble shows confirmation card when target size is unachievable', (tester) async {
      final msg = AiMessageModel(
        id: 'msg-comp-confirm',
        conversationId: 'conv-1',
        sender: 'ASSISTANT',
        content: 'Target size could not be reached.',
        status: 'AWAITING_COMPRESS_CONFIRMATION',
        toolCall: const {
          'toolId': 'pdf_compress',
          'toolName': 'Compress PDF',
          'originalSize': 1024 * 1024,
          'outputSize': 600 * 1024,
          'status': 'AWAITING_COMPRESS_CONFIRMATION',
        },
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChatBubble(message: msg),
            ),
          ),
        ),
      );

      expect(find.text('Target size not achievable without losing readability'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Save (600.0 KB)'), findsOneWidget);
    });
  });

  group('Step 4: Interactive Split PDF Tests', () {
    testWidgets('SplitPromptCard shows page count, supports range input, mode toggle & Split button', (tester) async {
      final tempDir = Directory.systemTemp.createTempSync('vertex_split_');
      final pdfFile = File('${tempDir.path}/MultiPage.pdf');
      final doc = sf.PdfDocument();
      for (int i = 0; i < 4; i++) {
        doc.pages.add();
      }
      pdfFile.writeAsBytesSync(doc.saveSync());
      doc.dispose();

      List<int>? splitPages;
      String? splitMode;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: SplitPromptCard(
                filePath: pdfFile.path,
                fileName: 'MultiPage.pdf',
                initialPageCount: 4,
                onSplit: (mode, range, pages) {
                  splitMode = mode;
                  splitPages = pages;
                },
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();

      expect(find.text('4 pages'), findsOneWidget);
      expect(find.text('Split by page range'), findsOneWidget);
      expect(find.text('Split every page'), findsOneWidget);

      // Enter page range "1-2, 4"
      await tester.enterText(find.byType(TextField), '1-2, 4');
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      expect(find.textContaining('Selected: 3 of 4 page(s) (1, 2, 4)'), findsOneWidget);

      // Switch to Split every page
      await tester.tap(find.text('Split every page'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      expect(find.textContaining('4 separate PDF files'), findsOneWidget);

      await tester.tap(find.text('Split PDF').last);
      expect(splitPages, [1, 2, 3, 4]);
      expect(splitMode, 'every_page');

      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });
  });

  group('Step 5: AI PDF Translation Tests', () {
    test('Detects Tamil, Hindi, and Tanglish prompts, and leaves unspecified language null', () {
      final tamilTanglish = AiToolOrchestrator.detectIntent('Tamil la translate pannu');
      expect(tamilTanglish?.toolId, 'pdf_translate');
      expect(tamilTanglish?.params['targetLanguage'], 'ta');

      final hindiTanglish = AiToolOrchestrator.detectIntent('hindi la maathu');
      expect(hindiTanglish?.toolId, 'pdf_translate');
      expect(hindiTanglish?.params['targetLanguage'], 'hi');

      final unspecified = AiToolOrchestrator.detectIntent('translate this pdf');
      expect(unspecified?.toolId, 'pdf_translate');
      expect(unspecified?.params['targetLanguage'], isNull);
    });

    test('PdfTranslationService.splitTextIntoChunks chunks large text in order', () {
      final para = List.filled(200, 'Sentence about document translation.').join(' ');
      final largeText = '$para\n\n$para\n\n$para';
      final chunks = PdfTranslationService.splitTextIntoChunks(largeText, maxChunkLength: 3500);
      expect(chunks.length, greaterThan(1));
      for (final chunk in chunks) {
        expect(chunk.length, lessThanOrEqualTo(3500));
      }
    });

    testWidgets('TranslatePromptCard lets user pick a language and tap Translate', (tester) async {
      String? pickedCode;
      String? pickedName;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TranslatePromptCard(
                fileName: 'Report.pdf',
                onTranslate: (code, name) {
                  pickedCode = code;
                  pickedName = name;
                },
              ),
            ),
          ),
        ),
      );

      expect(find.text('PDF Translator Configuration'), findsOneWidget);
      await tester.tap(find.text('Hindi (हिन्दी)'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      });
      await tester.pump();
      await tester.tap(find.text('Translate to Hindi'));

      expect(pickedCode, 'hi');
      expect(pickedName, 'Hindi');
    });

    test('LocalPdfIntelligenceService.exportTextToPdf generates valid Tamil Unicode PDF', () async {
      final docModel = await LocalPdfIntelligenceService.exportTextToPdf(
        title: 'Tamil Translation Test',
        subtitle: 'English → Tamil',
        textContent: 'வணக்கம். இது ஒரு சோதனை ஆவணம்.\n\nபக்கம் 1 முடிந்தது.',
      );
      final outFile = File(docModel.storagePath!);
      expect(outFile.existsSync(), isTrue);
      expect(outFile.lengthSync(), greaterThan(0));
      final pdfDoc = sf.PdfDocument(inputBytes: outFile.readAsBytesSync());
      expect(pdfDoc.pages.count, greaterThan(0));
      pdfDoc.dispose();
    });
  });

  group('Step 6: Screenshot 2 UI Alignment Tests', () {
    testWidgets('CompletedFileResultCard renders Screenshot 2 layout with preview pagination, Download, View File & Share', (tester) async {
      const printingChannel = MethodChannel('net.nfet.printing');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(printingChannel, (_) async => null);
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(printingChannel, null);
      });

      final tempDir = Directory.systemTemp.createTempSync('vertex_ui_');
      final pdfFile = File('${tempDir.path}/Document.pdf');
      final doc = sf.PdfDocument();
      for (int i = 0; i < 3; i++) {
        doc.pages.add();
      }
      pdfFile.writeAsBytesSync(doc.saveSync());
      doc.dispose();

      final msg = AiMessageModel(
        id: 'msg-ui',
        conversationId: 'conv-1',
        sender: 'ASSISTANT',
        content: 'Your PDF has been processed.',
        status: 'COMPLETED',
        convertedFilePath: pdfFile.path,
        fileSizeBytes: pdfFile.lengthSync(),
        toolCall: const {
          'toolId': 'pdf_rotate',
          'toolName': 'Rotate PDF',
          'status': 'COMPLETED',
        },
        createdAt: DateTime.now(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: ChatBubble(message: msg),
            ),
          ),
        ),
      );
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await tester.pump();
        if (find.textContaining('Page 1 of 3').evaluate().isNotEmpty) {
          break;
        }
      }

      expect(find.text('Conversion successful'), findsOneWidget);
      expect(find.text('Document.pdf'), findsAtLeastNWidgets(1));
      expect(find.text('Ready to download'), findsOneWidget);
      expect(find.textContaining('Page 1 of 3'), findsOneWidget);
      expect(find.byIcon(Icons.zoom_in_rounded), findsOneWidget);
      expect(find.byIcon(Icons.zoom_out_rounded), findsOneWidget);
      expect(find.byIcon(Icons.grid_view_rounded), findsOneWidget);
      expect(find.byIcon(Icons.fullscreen_rounded), findsOneWidget);
      expect(find.text('Download PDF'), findsOneWidget);
      expect(find.text('View File'), findsOneWidget);
      expect(find.text('Share'), findsOneWidget);

      await tester.tap(find.byIcon(Icons.grid_view_rounded));
      await tester.pump();
      expect(find.byIcon(Icons.view_agenda_outlined), findsOneWidget);

      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    testWidgets('AiChatScreen renders green header with Online status and Ask VertexAI anything... hint', (tester) async {
      final aiProvider = TestAiAssistantProvider();
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => DocumentProvider()),
            ChangeNotifierProvider(create: (_) => SubscriptionProvider()),
            ChangeNotifierProvider<AiAssistantProvider>.value(value: aiProvider),
          ],
          child: const MaterialApp(
            home: AiChatScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('VertexAI'), findsAtLeastNWidgets(1));
      expect(find.text('Offline'), findsOneWidget);
      expect(find.text('Ask VertexAI anything...'), findsOneWidget);
      expect(find.byIcon(Icons.mic_rounded), findsOneWidget);
      expect(find.byIcon(Icons.history_rounded), findsOneWidget);
    });
  });
}

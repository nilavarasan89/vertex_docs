import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/vertex_ai_dashboard_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/vertex_chatbot_app_bar.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/ai_chat_input_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/ai_hero_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/ai_quick_suggestions.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/ai_tool_grid_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/all_tools_banner_card.dart';
import 'package:vertexdoxs/features/ai_assistant/widgets/vertex_ai_robot_illustration.dart';
import 'package:vertexdoxs/features/auth/providers/auth_provider.dart';
import 'package:vertexdoxs/features/documents/models/document_model.dart';
import 'package:vertexdoxs/features/documents/providers/document_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  Widget buildTestHarness(Widget child) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => DocumentProvider()),
        ChangeNotifierProvider(create: (_) => AiAssistantProvider()),
      ],
      child: MaterialApp(home: child),
    );
  }

  group('VertexAiDashboardScreen - AI Agent Home Screen Tests', () {
    testWidgets(
      'Renders complete AI Agent Home Screen with hero, chat input, suggestions, grid and all tools banner',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          buildTestHarness(const VertexAiDashboardScreen(animateHero: false)),
        );
        await tester.pump(const Duration(milliseconds: 100));

        // 1. Header
        expect(find.byType(VertexChatbotAppBar), findsOneWidget);
        expect(find.text('VertexAI'), findsAtLeastNWidgets(1));
        expect(find.byIcon(Icons.notifications_none_rounded), findsOneWidget);
        expect(find.byIcon(Icons.more_vert_rounded), findsAtLeastNWidgets(1));

        // 2. Hero Section
        expect(find.byType(AiHeroCard), findsOneWidget);
        expect(find.text('AI Chatbot'), findsAtLeastNWidgets(1));
        expect(
          find.text('Your intelligent document\nand image assistant'),
          findsOneWidget,
        );
        expect(find.byType(VertexAiRobotIllustration), findsOneWidget);

        // Core 2x2 Capability Grid & Recent Chats
        expect(find.text('Ask Anything'), findsOneWidget);
        expect(find.text('Analyze Documents'), findsOneWidget);
        expect(find.text('Work with Images'), findsOneWidget);
        expect(find.text('Generate Content'), findsOneWidget);
        expect(find.text('Recent Chats'), findsOneWidget);

        // 3. AI Chat Input
        expect(find.byType(AiChatInputCard), findsOneWidget);
        expect(
          find.text('Ask anything or give a task...'),
          findsOneWidget,
        );
        expect(find.byIcon(Icons.attach_file_rounded), findsOneWidget);

        // 4. Quick Suggestions
        expect(find.byType(AiQuickSuggestions), findsOneWidget);
        expect(find.text('Summarize this PDF'), findsOneWidget);
        expect(find.text('Translate to Tamil'), findsOneWidget);
        expect(find.text('Explain this topic'), findsOneWidget);

        // 5. Quick-Access Tools Grid (All 6 cards in 3-column layout)
        expect(find.text('Quick-Access Tools'), findsOneWidget);
        expect(find.text('6 TOOLS'), findsOneWidget);
        expect(find.byType(AiToolGridCard), findsNWidgets(6));
        expect(find.text('Convert PDF'), findsOneWidget);
        expect(find.text('Merge PDFs'), findsOneWidget);
        expect(find.text('Compress PDF'), findsOneWidget);
        expect(find.text('OCR & Extract'), findsOneWidget);
        expect(find.text('Translate'), findsOneWidget);
        expect(find.text('PDF Security'), findsOneWidget);

        // 6. All 74 Tools Banner
        expect(find.byType(AllToolsBannerCard), findsOneWidget);
        expect(find.text('All 74 Tools'), findsOneWidget);
      },
    );

    testWidgets('Opens help dialog when menu icon is tapped', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        buildTestHarness(const VertexAiDashboardScreen(animateHero: false)),
      );
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(find.byIcon(Icons.more_vert_rounded).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('About VertexAI'));
      await tester.pumpAndSettle();

      expect(find.text('About Vertex AI'), findsOneWidget);
      expect(find.text('Got it'), findsOneWidget);

      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text('About Vertex AI'), findsNothing);
    });

    testWidgets('Pre-selects document when initialDocument is passed', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final doc = DocumentModel(
        id: 'doc_123',
        title: 'Quarterly_Report_2026',
        fileName: 'Quarterly_Report_2026.pdf',
        mimeType: 'application/pdf',
        fileSizeBytes: 2048576,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );

      await tester.pumpWidget(
        buildTestHarness(
          VertexAiDashboardScreen(initialDocument: doc, animateHero: false),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('Quarterly_Report_2026.pdf'), findsOneWidget);
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);

      // Detach document
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('Quarterly_Report_2026.pdf'), findsNothing);
    });
  });
}

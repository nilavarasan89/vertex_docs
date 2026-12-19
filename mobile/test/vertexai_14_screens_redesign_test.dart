import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertexdoxs/core/localization/locale_provider.dart';
import 'package:vertexdoxs/core/theme/theme_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/ai_chat_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/ai_image_generation_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/chat_history_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/chatbot_settings_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/generated_images_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/image_editor_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/image_history_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/image_ocr_analysis_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/image_preview_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/image_upload_chooser_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/saved_prompts_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/vertex_ai_dashboard_screen.dart';

Widget _wrapWithProviders(Widget child, {ThemeMode themeMode = ThemeMode.light}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(create: (_) => AiAssistantProvider()),
      ChangeNotifierProvider(create: (_) => ThemeProvider()),
      ChangeNotifierProvider(create: (_) => LocaleProvider()),
    ],
    child: MaterialApp(
      theme: ThemeData.light(useMaterial3: true),
      darkTheme: ThemeData.dark(useMaterial3: true),
      themeMode: themeMode,
      home: child,
    ),
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('VertexAI 14-Screen Redesign Responsive & Smoke Tests', () {
    final widths = [320.0, 360.0, 390.0, 430.0];

    for (final width in widths) {
      testWidgets('Dashboard renders without overflow at ${width.toInt()}px',
          (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          _wrapWithProviders(const VertexAiDashboardScreen(animateHero: false)),
        );
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Ask Anything'), findsOneWidget);
        expect(find.text('Analyze Documents'), findsOneWidget);
        expect(find.text('Work with Images'), findsOneWidget);
        expect(find.text('Generate Content'), findsOneWidget);
        expect(find.text('Recent Chats'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });

      testWidgets('Empty Chat Screen renders without overflow at ${width.toInt()}px',
          (tester) async {
        await tester.binding.setSurfaceSize(Size(width, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(_wrapWithProviders(const AiChatScreen()));
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Start a new conversation'), findsOneWidget);
        expect(find.text('Upload Document'), findsOneWidget);
        expect(find.text('Upload Image'), findsOneWidget);
        expect(find.text('Generate Image'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Screen 5 - Image Upload Chooser renders & shows sources',
        (tester) async {
      await tester.pumpWidget(
        _wrapWithProviders(const ImageUploadChooserScreen()),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Upload Image'), findsOneWidget);
      expect(find.text('Camera'), findsOneWidget);
      expect(find.text('Gallery'), findsOneWidget);
      expect(find.text('Recent Images'), findsOneWidget);
      expect(find.text('Image History'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Screen 6 - Image OCR Analysis renders cleanly',
        (tester) async {
      await tester.pumpWidget(
        _wrapWithProviders(
          const ImageOcrAnalysisScreen(imagePath: '/nonexistent/sample.png'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('OCR Result (Extracted Text)'), findsOneWidget);
      expect(find.text('Summarize'), findsOneWidget);
      expect(find.text('Convert to PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Screen 7 - Image Editor renders all 10 tools', (tester) async {
      await tester.pumpWidget(
        _wrapWithProviders(
          const ImageEditorScreen(imagePath: '/nonexistent/sample.png'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      for (final label in [
        'Text',
        'Draw',
        'Highlight',
        'Shape',
        'Sticker',
        'Crop',
        'Rotate',
        'Adjust',
        'Filter',
        'More',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });

    testWidgets('Screen 8 & 9 - AI Image Generation & Results render honestly',
        (tester) async {
      await tester.pumpWidget(
        _wrapWithProviders(const AiImageGenerationScreen()),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('AI Image Generation'), findsOneWidget);
      expect(find.text('1:1'), findsOneWidget);
      expect(find.text('16:9'), findsOneWidget);
      expect(find.text('9:16'), findsOneWidget);
      expect(find.text('Generate Image'), findsNWidgets(2));

      await tester.pumpWidget(
        _wrapWithProviders(const GeneratedImagesScreen(prompt: 'Test workspace')),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Generated Images'), findsOneWidget);
      expect(find.text('Regenerate'), findsOneWidget);
      expect(find.text('Refine Prompt'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('Screen 10 & 11 - Image Preview & Image History render',
        (tester) async {
      await tester.pumpWidget(
        _wrapWithProviders(const ImagePreviewScreen(imagePaths: [])),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Share'), findsOneWidget);
      expect(find.text('Download'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
      expect(find.text('Edit'), findsOneWidget);

      await tester.pumpWidget(
        _wrapWithProviders(const ImageHistoryScreen()),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Image History'), findsOneWidget);
      expect(find.text('AI Generates'), findsOneWidget);
      expect(find.text('Edited'), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });

    testWidgets('Screen 12, 13 & 14 - History, Saved Prompts, Settings render',
        (tester) async {
      await tester.pumpWidget(_wrapWithProviders(const ChatHistoryScreen()));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Chat History'), findsOneWidget);
      expect(find.text('Documents'), findsOneWidget);
      expect(find.text('Images'), findsOneWidget);

      await tester.pumpWidget(_wrapWithProviders(const SavedPromptsScreen()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Saved Prompts'), findsNWidgets(2));
      expect(find.text('Favorites'), findsOneWidget);
      expect(find.text('Add New Prompt'), findsOneWidget);

      await tester.pumpWidget(
        _wrapWithProviders(
          const ChatbotSettingsScreen(),
          themeMode: ThemeMode.dark,
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('My Profile'), findsOneWidget);
      expect(find.text('AI Model'), findsOneWidget);
      expect(find.text('Clear Chat History'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

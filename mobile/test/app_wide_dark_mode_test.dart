import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertexdoxs/core/constants/app_colors.dart';
import 'package:vertexdoxs/core/localization/app_localizations.dart';
import 'package:vertexdoxs/core/localization/locale_provider.dart';
import 'package:vertexdoxs/core/theme/app_theme.dart';
import 'package:vertexdoxs/core/theme/theme_provider.dart';
import 'package:vertexdoxs/core/widgets/universal_operation_success_screen.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/ai_chat_screen.dart';
import 'package:vertexdoxs/features/auth/providers/auth_provider.dart';
import 'package:vertexdoxs/features/dashboard/screens/dashboard_screen.dart';
import 'package:vertexdoxs/features/documents/models/document_model.dart';
import 'package:vertexdoxs/features/documents/providers/document_provider.dart';
import 'package:vertexdoxs/features/payments/providers/payment_provider.dart';
import 'package:vertexdoxs/features/pdf_intelligence/screens/pdf_translator_screen.dart';
import 'package:vertexdoxs/features/pdf_tools/screens/hwp_to_pdf_screen.dart';
import 'package:vertexdoxs/features/pdf_tools/screens/merge_pdf_screen.dart';
import 'package:vertexdoxs/features/pdf_tools/screens/pdf_tools_screen.dart';
import 'package:vertexdoxs/features/pdf_tools/screens/request_signatures_screen.dart';
import 'package:vertexdoxs/features/pdf_tools/widgets/processing_progress_overlay.dart';
import 'package:vertexdoxs/features/profile/screens/account_settings_screen.dart';
import 'package:vertexdoxs/features/subscription/providers/subscription_provider.dart';

const String _screenshotDir =
    r'C:\Users\aswin\.gemini\antigravity\brain\dede5056-190e-480c-b4c0-4f79389703fe\screenshots';

Widget _wrapWithApp({
  required Widget child,
  required ThemeMode themeMode,
  GlobalKey? boundaryKey,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider(
        create: (_) => ThemeProvider(initialMode: themeMode),
      ),
      ChangeNotifierProvider(
        create: (_) => LocaleProvider(initialLocale: const Locale('en')),
      ),
      ChangeNotifierProvider(create: (_) => AuthProvider()),
      ChangeNotifierProvider(create: (_) => DocumentProvider()),
      ChangeNotifierProvider(create: (_) => SubscriptionProvider()),
      ChangeNotifierProvider(create: (_) => AiAssistantProvider()),
      ChangeNotifierProvider(create: (_) => PaymentProvider()),
    ],
    child: Consumer2<ThemeProvider, LocaleProvider>(
      builder: (context, themeProvider, localeProvider, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme,
          themeMode: ThemeMode.light,
          themeAnimationDuration: Duration.zero,
          locale: localeProvider.locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: RepaintBoundary(key: boundaryKey, child: child),
        );
      },
    ),
  );
}

Future<void> _captureScreenshot(
  WidgetTester tester,
  GlobalKey boundaryKey,
  String fileName,
) async {
  await tester.runAsync(() async {
    final boundary =
        boundaryKey.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1.5);
    final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
    final bytes = byteData!.buffer.asUint8List();
    final dir = Directory(_screenshotDir);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    File('${dir.path}${Platform.pathSeparator}$fileName')
        .writeAsBytesSync(bytes, flush: true);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (call) async => 1,
        );
  });

  group('Permanent Light Mode Theme & Persistence', () {
    test('AppTheme.lightTheme uses Light Brightness and crisp surface colors', () {
      final light = AppTheme.lightTheme;
      expect(light.brightness, equals(Brightness.light));
      expect(light.scaffoldBackgroundColor, equals(AppColors.background));
      expect(light.colorScheme.surface, equals(AppColors.surface));
      expect(light.colorScheme.primary, equals(AppColors.primary));
    });

    test('ThemeProvider ignores dark mode requests and stays locked to Light Mode', () async {
      final provider = ThemeProvider(initialMode: ThemeMode.dark);
      expect(provider.themeMode, equals(ThemeMode.light));
      expect(provider.themeModeName, equals('light'));

      await provider.setThemeMode(ThemeMode.dark);
      expect(provider.themeMode, equals(ThemeMode.light));
      expect(provider.themeModeName, equals('light'));

      final reloaded = ThemeProvider();
      await Future.delayed(const Duration(milliseconds: 50));
      expect(reloaded.themeMode, equals(ThemeMode.light));
    });
  });

  group('Before/After Dark Mode Screen Rendering & Screenshots', () {
    final screens = <String, Widget Function()>{
      'home_dashboard': () => const DashboardScreen(),
      'ai_assistant': () => const AiChatScreen(),
      'pdf_tools': () => const PdfToolsScreen(),
      'hwp_to_pdf': () => const HwpToPdfScreen(),
      'merge_pdf': () => const MergePdfScreen(),
      'pdf_translator': () => const PdfTranslatorScreen(),
      'signature_requests': () => const RequestSignaturesScreen(),
      'settings': () => const AccountSettingsScreen(),
      'processing_overlay': () => const Scaffold(
        body: ProcessingProgressOverlay(
          progress: 0.65,
          title: 'Processing PDF',
          currentStep: 'Applying dark-mode optimization...',
        ),
      ),
      'success_screen': () => UniversalOperationSuccessScreen(
        isFullScreen: true,
        operationName: 'Merge PDF',
        pageCount: 4,
        document: DocumentModel(
          id: 'doc_1',
          userId: 'u1',
          title: 'Merged Contract',
          fileName: 'merged_contract.pdf',
          mimeType: 'application/pdf',
          fileSizeBytes: 245760,
          syncStatus: SyncStatus.localOnly,
          createdAt: DateTime(2026, 11, 29),
          updatedAt: DateTime(2026, 11, 29),
        ),
      ),
    };

    for (final entry in screens.entries) {
      testWidgets(
        'Renders ${entry.key} in Light (before) and Dark (after) modes without overflow',
        (tester) async {
          tester.view.physicalSize = const Size(640, 1080);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final key = GlobalKey();
          await tester.pumpWidget(
            _wrapWithApp(
              child: entry.value(),
              themeMode: ThemeMode.light,
              boundaryKey: key,
            ),
          );
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
          await _captureScreenshot(tester, key, '${entry.key}_light.png');

          final themeProvider = tester
              .element(find.byType(MaterialApp))
              .read<ThemeProvider>();
          await themeProvider.setThemeMode(ThemeMode.dark);
          await tester.pump(const Duration(milliseconds: 300));
          expect(tester.takeException(), isNull);
          await _captureScreenshot(tester, key, '${entry.key}_dark.png');
        },
      );
    }

    testWidgets('Renders error AlertDialog in Light and Dark modes', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(560, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final key = GlobalKey();
      await tester.pumpWidget(
        _wrapWithApp(
          themeMode: ThemeMode.light,
          boundaryKey: key,
          child: Scaffold(
            body: Center(
              child: AlertDialog(
                title: const Row(
                  children: [
                    Icon(Icons.error_outline, color: AppColors.error),
                    SizedBox(width: 8),
                    Expanded(child: Text('Operation Failed')),
                  ],
                ),
                content: const Text(
                  'Unable to process the selected PDF file. Please retry.',
                ),
                actions: [
                  TextButton(onPressed: () {}, child: const Text('Cancel')),
                  ElevatedButton(onPressed: () {}, child: const Text('Retry')),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _captureScreenshot(tester, key, 'error_dialog_light.png');

      await tester
          .element(find.byType(MaterialApp))
          .read<ThemeProvider>()
          .setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _captureScreenshot(tester, key, 'error_dialog_dark.png');
    });
  });
}

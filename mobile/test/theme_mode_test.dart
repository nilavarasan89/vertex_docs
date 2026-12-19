import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertexdoxs/core/constants/app_colors.dart';
import 'package:vertexdoxs/core/constants/app_constants.dart';
import 'package:vertexdoxs/core/storage/preference_storage.dart';
import 'package:vertexdoxs/core/theme/theme_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    PreferenceStorage.resetForTesting();
    SharedPreferences.setMockInitialValues({});
  });

  group('PreferenceStorage Permanent Light Mode Tests', () {
    test('Always returns ThemeMode.light when no preference is saved', () async {
      PreferenceStorage.resetForTesting();
      SharedPreferences.setMockInitialValues({});
      final mode = await PreferenceStorage.getThemeMode();
      expect(mode, ThemeMode.light);
    });

    test('Clears legacy dark or system preferences and returns ThemeMode.light', () async {
      PreferenceStorage.resetForTesting();
      SharedPreferences.setMockInitialValues({
        AppConstants.keyThemeMode: 'dark',
      });
      final mode = await PreferenceStorage.getThemeMode();
      expect(mode, ThemeMode.light);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(AppConstants.keyThemeMode), isFalse);
    });

    test('setThemeMode always stores light mode even if dark/system requested', () async {
      await PreferenceStorage.setThemeMode(ThemeMode.dark);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(AppConstants.keyThemeMode), 'light');
      expect(await PreferenceStorage.getThemeMode(), ThemeMode.light);
    });
  });

  group('ThemeProvider Permanent Light Mode Enforcement', () {
    test('Always initializes as ThemeMode.light regardless of initialMode parameter', () {
      final provider = ThemeProvider(initialMode: ThemeMode.dark);
      expect(provider.themeMode, ThemeMode.light);
      expect(provider.themeModeName, 'light');
      expect(provider.isInitialized, isTrue);
    });

    test('setThemeMode and setThemeModeByName keep Light Mode locked', () async {
      final provider = ThemeProvider();
      int notifyCount = 0;
      provider.addListener(() => notifyCount++);

      await provider.setThemeMode(ThemeMode.dark);
      await provider.setThemeModeByName('DARK');
      await provider.setThemeModeByName('system');

      expect(provider.themeMode, ThemeMode.light);
      expect(provider.themeModeName, 'light');
      expect(notifyCount, 0);
    });
  });

  group('Permanent Light Mode Widget Tree Verification', () {
    testWidgets('MaterialApp stays strictly in Light Mode even if setThemeMode(dark) is called', (tester) async {
      final themeProvider = ThemeProvider();

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: themeProvider,
          child: Consumer<ThemeProvider>(
            builder: (context, provider, _) {
              return MaterialApp(
                themeMode: provider.themeMode,
                theme: ThemeData.light(),
                home: Builder(
                  builder: (ctx) {
                    final isDark = Theme.of(ctx).brightness == Brightness.dark;
                    return Text(isDark ? 'DARK_MODE_ACTIVE' : 'LIGHT_MODE_ACTIVE');
                  },
                ),
              );
            },
          ),
        ),
      );

      expect(find.text('LIGHT_MODE_ACTIVE'), findsOneWidget);
      expect(find.text('DARK_MODE_ACTIVE'), findsNothing);

      await themeProvider.setThemeMode(ThemeMode.dark);
      await tester.pumpAndSettle();

      expect(find.text('LIGHT_MODE_ACTIVE'), findsOneWidget);
      expect(find.text('DARK_MODE_ACTIVE'), findsNothing);
    });
  });

  group('JM Vertex Brand Colors & Specifications Tests', () {
    test('AppColors matches official JM Vertex brand color codes', () {
      expect(AppColors.deepBlack, const Color(0xFF020B07));
      expect(AppColors.forestGreen, const Color(0xFF003B20));
      expect(AppColors.emeraldGreen, const Color(0xFF00A844));
      expect(AppColors.neonGreen, const Color(0xFF39FF14));
      expect(AppColors.softWhite, const Color(0xFFF7FAF8));
      expect(AppColors.white, const Color(0xFFFFFFFF));
      expect(AppColors.secondaryTextLight, const Color(0xFF66736B));
    });

    test('Light theme tokens adhere strictly to specifications', () {
      expect(AppColors.background, const Color(0xFFF7FAF8));
      expect(AppColors.surface, const Color(0xFFFFFFFF));
      expect(AppColors.surfaceCard, const Color(0xFFFFFFFF));
      expect(AppColors.primary, const Color(0xFF00A844));
      expect(AppColors.primaryDark, const Color(0xFF003B20));
      expect(AppColors.accent, const Color(0xFF39FF14));
      expect(AppColors.text, const Color(0xFF102219));
      expect(AppColors.textSecondary, const Color(0xFF66736B));
      expect(AppColors.border, const Color(0xFFDCE8E0));
      expect(AppColors.selectedNavigation, const Color(0xFF00A844));
    });

    test('AppColors color helpers permanently resolve to Light Mode tokens', () {
      expect(AppColors.background, const Color(0xFFF7FAF8));
      expect(AppColors.surface, const Color(0xFFFFFFFF));
      expect(AppColors.text, const Color(0xFF102219));
    });
  });
}

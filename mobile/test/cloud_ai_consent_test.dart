import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertexdoxs/core/constants/app_constants.dart';
import 'package:vertexdoxs/core/localization/app_localizations.dart';
import 'package:vertexdoxs/core/network/api_client.dart';
import 'package:vertexdoxs/core/storage/preference_storage.dart';
import 'package:vertexdoxs/core/theme/theme_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/providers/ai_assistant_provider.dart';
import 'package:vertexdoxs/features/ai_assistant/screens/ai_chat_screen.dart';
import 'package:vertexdoxs/features/auth/models/user_model.dart';
import 'package:vertexdoxs/features/auth/providers/auth_provider.dart';
import 'package:vertexdoxs/features/documents/providers/document_provider.dart';
import 'package:vertexdoxs/features/legal/widgets/cloud_ai_consent_dialog.dart';
import 'package:vertexdoxs/features/profile/screens/account_settings_screen.dart';

// Test mock AuthProvider to control consent behavior without network
class FakeAuthProvider extends ChangeNotifier implements AuthProvider {
  UserModel? _user;
  bool shouldSucceed = true;
  String? failErrorMessage;

  FakeAuthProvider(this._user);

  @override
  UserModel? get currentUser => _user;

  @override
  bool get isAuthenticated => _user != null;

  @override
  String? get errorMessage => failErrorMessage;

  @override
  bool get isLoading => false;

  @override
  Future<bool> updateCloudAiConsent(bool consent) async {
    if (!shouldSucceed) {
      failErrorMessage = 'Network connection failed during consent update';
      notifyListeners();
      return false;
    }
    _user = _user?.copyWith(
      cloudAiConsent: consent,
      cloudAiConsentAt: consent ? DateTime.now() : null,
    );
    notifyListeners();
    return true;
  }

  @override
  Future<bool> ensureConsentStateLoaded() async => _user?.cloudAiConsent == true;

  @override
  bool get hasValidCloudAiConsent => _user?.cloudAiConsent == true;

  // Stubs for AuthProvider interface
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('Cloud AI Consent Dialog Widget Tests', () {
    testWidgets('renders verified provider disclosure, data usage terms and transport security', (tester) async {
      bool? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await CloudAiConsentDialog.show(
                    context,
                    documentTitle: 'Annual_Report.pdf',
                  );
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      // Open dialog
      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      // Verify title & document context
      expect(find.text('Cloud AI Consent'), findsOneWidget);
      expect(
        find.textContaining('Annual_Report.pdf'),
        findsOneWidget,
      );

      Finder findTextInAny(String pattern) {
        return find.byWidgetPredicate((widget) {
          if (widget is Text && widget.data?.contains(pattern) == true) {
            return true;
          }
          if (widget is RichText && widget.text.toPlainText().contains(pattern)) {
            return true;
          }
          return false;
        });
      }

      // Verify Provider transparency (Google Gemini & OpenAI)
      expect(findTextInAny('Google Gemini API & OpenAI API services'), findsOneWidget);

      // Verify accurate Data Usage disclosure (not unverified enterprise claims)
      expect(findTextInAny('Data Usage: '), findsOneWidget);
      expect(
        findTextInAny('Handled according to applicable provider API data usage terms'),
        findsOneWidget,
      );

      // Verify accurate Transport Security (HTTPS/TLS, not unproven exclusive TLS 1.3)
      expect(findTextInAny('Transport Security: '), findsOneWidget);
      expect(findTextInAny('Encrypted in transit using standard HTTPS/TLS'), findsOneWidget);

      // Verify Ollama backend reality disclosure
      expect(findTextInAny('Self-Hosted AI: '), findsOneWidget);
      expect(findTextInAny('Ollama'), findsOneWidget);
      expect(findTextInAny('JM Doxs backend servers'), findsOneWidget);

      // Verify withdrawal rights notice
      expect(
        find.textContaining('withdraw this consent at any time in Account Settings'),
        findsOneWidget,
      );

      // Verify unsupported claims are ABSENT
      expect(
        findTextInAny('Never shared with third parties or public models'),
        findsNothing,
      );
      expect(
        findTextInAny('enterprise privacy terms'),
        findsNothing,
      );

      // Test Cancel button
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(dialogResult, false);
    });

    testWidgets('clicking Enable Cloud AI returns true', (tester) async {
      bool? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await CloudAiConsentDialog.show(context);
                },
                child: const Text('Open Dialog'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Dialog'));
      await tester.pumpAndSettle();

      expect(find.text('Cloud AI Consent'), findsOneWidget);

      // Tap Enable Cloud AI
      await tester.tap(find.text('Enable Cloud AI'));
      await tester.pumpAndSettle();

      expect(dialogResult, true);
    });
  });

  group('Cloud AI Settings Screen Toggle & Withdrawal Tests', () {
    Widget buildSettingsScreen({
      required FakeAuthProvider authProvider,
    }) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<AuthProvider>.value(value: authProvider),
          ChangeNotifierProvider<DocumentProvider>(create: (_) => DocumentProvider()),
          ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('en'),
          home: const AccountSettingsScreen(),
        ),
      );
    }

    testWidgets('shows toggle reflecting disabled state and prompts disclosure on enable', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final user = UserModel(
        id: 'u1',
        email: 'user1@example.com',
        fullName: 'Test User',
        cloudAiConsent: false,
      );
      final fakeAuth = FakeAuthProvider(user);

      await tester.pumpWidget(buildSettingsScreen(authProvider: fakeAuth));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Cloud AI Processing'));
      await tester.pumpAndSettle();

      expect(find.text('Cloud AI Processing'), findsOneWidget);
      expect(find.text('Disabled (Tap to enable Cloud AI processing)'), findsOneWidget);

      // Tap switch to enable
      await tester.tap(find.text('Cloud AI Processing'));
      await tester.pumpAndSettle();

      // CloudAiConsentDialog should appear
      expect(find.text('Cloud AI Consent'), findsOneWidget);

      // Cancel enablement
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Should still be false
      expect(fakeAuth.currentUser?.cloudAiConsent, isFalse);
    });

    testWidgets('withdrawal confirmation dialog appears when toggled OFF and cancel keeps consent enabled', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final user = UserModel(
        id: 'u2',
        email: 'user2@example.com',
        fullName: 'Consented User',
        cloudAiConsent: true,
      );
      final fakeAuth = FakeAuthProvider(user);

      await tester.pumpWidget(buildSettingsScreen(authProvider: fakeAuth));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Cloud AI Processing'));
      await tester.pumpAndSettle();

      expect(find.text('Enabled (Google Gemini & OpenAI)'), findsOneWidget);

      // Tap switch to disable
      await tester.tap(find.text('Cloud AI Processing'));
      await tester.pumpAndSettle();

      // Withdrawal warning dialog must be visible
      expect(find.text('Withdraw Cloud AI Consent'), findsOneWidget);
      expect(
        find.textContaining('Withdrawing Cloud AI consent stops all future transmission'),
        findsOneWidget,
      );

      // Tap Keep Enabled
      await tester.tap(find.text('Keep Enabled'));
      await tester.pumpAndSettle();

      // Consent must remain enabled
      expect(fakeAuth.currentUser?.cloudAiConsent, isTrue);
      expect(find.text('Enabled (Google Gemini & OpenAI)'), findsOneWidget);
    });

    testWidgets('withdrawal failure shows error SnackBar and does NOT report success', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final user = UserModel(
        id: 'u3',
        email: 'user3@example.com',
        fullName: 'Consented User',
        cloudAiConsent: true,
      );
      final fakeAuth = FakeAuthProvider(user)..shouldSucceed = false;

      await tester.pumpWidget(buildSettingsScreen(authProvider: fakeAuth));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Cloud AI Processing'));
      await tester.pumpAndSettle();

      // Tap switch to disable
      await tester.tap(find.text('Cloud AI Processing'));
      await tester.pumpAndSettle();

      // Confirm withdrawal
      await tester.tap(find.text('Disable Cloud AI'));
      await tester.pumpAndSettle();

      // Consent must NOT be revoked due to network failure
      expect(fakeAuth.currentUser?.cloudAiConsent, isTrue);

      // Error SnackBar must be displayed
      expect(
        find.textContaining('Network connection failed during consent update'),
        findsOneWidget,
      );

      // Must NOT show success message
      expect(
        find.textContaining('Cloud AI processing disabled. Future requests will not send data'),
        findsNothing,
      );
    });

    testWidgets('successful consent enablement updates UI state and shows success SnackBar', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final user = UserModel(
        id: 'u4',
        email: 'user4@example.com',
        fullName: 'New User',
        cloudAiConsent: false,
      );
      final fakeAuth = FakeAuthProvider(user)..shouldSucceed = true;

      await tester.pumpWidget(buildSettingsScreen(authProvider: fakeAuth));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Cloud AI Processing'));
      await tester.pumpAndSettle();

      // Tap switch to enable
      await tester.tap(find.text('Cloud AI Processing'));
      await tester.pumpAndSettle();

      // Consent dialog appears -> tap Enable Cloud AI
      await tester.tap(find.text('Enable Cloud AI'));
      await tester.pumpAndSettle();

      // Consent must now be true
      expect(fakeAuth.currentUser?.cloudAiConsent, isTrue);

      // Success SnackBar must be shown
      expect(find.text('Cloud AI processing enabled.'), findsOneWidget);
      expect(find.text('Enabled (Google Gemini & OpenAI)'), findsOneWidget);
    });
  });

  group('Cloud AI Consent Persistence, Sync & Local Tool Regression Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyAccessToken: 'test-access-token',
        AppConstants.keyRefreshToken: 'test-refresh-token',
      });
      PreferenceStorage.resetForTesting();
    });

    tearDown(() {
      ApiClient.resetHttpClientForTesting();
    });

    test('persists consent per user across policy check, profile name update, and backend sync', () async {
      final auth = AuthProvider();
      auth.setCurrentUserForTesting(
        UserModel(
          id: 'user-persist-1',
          email: 'persist@example.com',
          fullName: 'Persist User',
          cloudAiConsent: false,
        ),
      );

      ApiClient.setHttpClientForTesting(
        MockClient((req) async {
          if (req.url.path.endsWith('/auth/consent/cloud-ai')) {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            final granted = body['consent'] == true;
            return http.Response(
              jsonEncode({
                'success': true,
                'data': {
                  'cloudAiConsent': granted,
                  'cloudAiConsentAt': granted ? DateTime.now().toIso8601String() : null,
                },
              }),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 200);
        }),
      );

      // Grant consent
      final granted = await auth.updateCloudAiConsent(true);
      expect(granted, isTrue);
      expect(auth.hasValidCloudAiConsent, isTrue);

      // Verify persisted per-user state
      final stored = await PreferenceStorage.getCloudAiConsentForUser('user-persist-1');
      expect(stored, isNotNull);
      expect(stored!.consented, isTrue);
      expect(stored.pendingSync, isFalse);

      // Profile name update must preserve cloudAiConsent
      await auth.updateLocalProfileName('Updated Name');
      expect(auth.currentUser?.fullName, 'Updated Name');
      expect(auth.hasValidCloudAiConsent, isTrue);

      // Policy version mismatch invalidates consent
      await PreferenceStorage.saveCloudAiConsentForUser(
        'user-persist-1',
        consented: true,
        consentedAt: DateTime.now(),
        policyVersion: '0.9.0',
        pendingSync: false,
      );
      final validAfterPolicyChange = await auth.ensureConsentStateLoaded();
      expect(validAfterPolicyChange, isFalse);
      expect(auth.hasValidCloudAiConsent, isFalse);
    });

    testWidgets('concurrent CloudAiConsentDialog.show calls only open one dialog', (tester) async {
      late Future<bool> f1;
      late Future<bool> f2;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  f1 = CloudAiConsentDialog.show(context);
                  f2 = CloudAiConsentDialog.show(context);
                },
                child: const Text('Trigger Duplicate'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger Duplicate'));
      await tester.pumpAndSettle();

      // Only one dialog must be visible
      expect(find.text('Cloud AI Consent'), findsOneWidget);

      await tester.tap(find.text('Enable Cloud AI'));
      await tester.pumpAndSettle();

      expect(await f1, isTrue);
      expect(await f2, isTrue);
      expect(find.text('Cloud AI Consent'), findsNothing);
    });

    test('local PDF tools do not require Cloud AI consent while Cloud AI queries do', () {
      final aiProvider = AiAssistantProvider();

      // Local PDF tools must NOT trigger Cloud AI consent
      expect(aiProvider.requiresCloudAiConsentForPrompt('compress this PDF'), isFalse);
      expect(aiProvider.requiresCloudAiConsentForPrompt('merge these PDFs'), isFalse);
      expect(aiProvider.requiresCloudAiConsentForPrompt('split pages 1-3'), isFalse);
      expect(aiProvider.requiresCloudAiConsentForPrompt('protect this PDF with password'), isFalse);
      expect(aiProvider.requiresCloudAiConsentForPrompt('rotate PDF 90 degrees'), isFalse);

      // Cloud AI queries & Cloud AI tools MUST require consent
      expect(aiProvider.requiresCloudAiConsentForPrompt('summarize this PDF'), isTrue);
      expect(aiProvider.requiresCloudAiConsentForPrompt('translate this PDF to Spanish'), isTrue);
      expect(aiProvider.requiresCloudAiConsentForPrompt('explain what this contract means'), isTrue);
    });

    testWidgets('AiChatScreen prompts consent once for Cloud AI, never repeats after Enable, and skips for local PDF tools', (tester) async {
      final user = UserModel(
        id: 'u-chat-1',
        email: 'chat@example.com',
        fullName: 'Chat User',
        cloudAiConsent: false,
      );
      final fakeAuth = FakeAuthProvider(user);
      final aiProvider = AiAssistantProvider();

      ApiClient.setHttpClientForTesting(
        MockClient((req) async {
          if (req.url.path.endsWith('/assistant/conversations')) {
            return http.Response(jsonEncode({'data': []}), 200);
          }
          if (req.url.path.endsWith('/assistant/usage')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'plan': 'FREE',
                  'tierName': 'Free Tier',
                  'date': '2026-12-09',
                  'messagesUsed': 0,
                  'messagesRemaining': 20,
                  'dailyMessageLimit': 20,
                  'voiceMinutesUsed': 0.0,
                  'voiceMinutesRemaining': 5.0,
                  'dailyVoiceMinutes': 5.0,
                },
              }),
              200,
            );
          }
          if (req.url.path.endsWith('/assistant/status')) {
            return http.Response(
              jsonEncode({'data': {'online': true, 'configured': true}}),
              200,
            );
          }
          if (req.url.path.endsWith('/assistant/chat')) {
            return http.Response(
              jsonEncode({
                'data': {
                  'conversationId': 'conv-1',
                  'explanation': 'Here is a helpful Cloud AI response.',
                },
              }),
              200,
            );
          }
          return http.Response('{}', 200);
        }),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: fakeAuth),
            ChangeNotifierProvider<AiAssistantProvider>.value(value: aiProvider),
            ChangeNotifierProvider<DocumentProvider>(create: (_) => DocumentProvider()),
            ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            home: const AiChatScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 1. Send a local PDF tool command while consent is FALSE -> NO consent dialog!
      await tester.enterText(find.byType(TextField), 'compress this PDF');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Cloud AI Consent'), findsNothing);
      expect(fakeAuth.currentUser?.cloudAiConsent, isFalse);

      // 2. Send a Cloud AI query -> Consent dialog appears ONCE
      await tester.enterText(find.byType(TextField), 'explain how PDF encryption works');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Cloud AI Consent'), findsOneWidget);

      // Tap "Enable Cloud AI"
      await tester.tap(find.text('Enable Cloud AI'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(fakeAuth.currentUser?.cloudAiConsent, isTrue);
      expect(find.text('Cloud AI Consent'), findsNothing);

      // 3. Send a second Cloud AI message -> Consent dialog MUST NOT appear again
      await tester.enterText(find.byType(TextField), 'explain what PDF/A means');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Cloud AI Consent'), findsNothing);
    });
  });
}

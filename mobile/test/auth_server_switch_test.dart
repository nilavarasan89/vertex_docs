import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertexdoxs/core/config/api_config.dart';
import 'package:vertexdoxs/core/constants/api_endpoints.dart';
import 'package:vertexdoxs/core/constants/app_constants.dart';
import 'package:vertexdoxs/core/localization/app_localizations.dart';
import 'package:vertexdoxs/core/network/api_client.dart';
import 'package:vertexdoxs/core/network/api_exceptions.dart';
import 'package:vertexdoxs/core/network/dio_client.dart';
import 'package:vertexdoxs/core/storage/preference_storage.dart';
import 'package:vertexdoxs/core/storage/token_storage.dart';
import 'package:vertexdoxs/features/profile/screens/server_config_dialog.dart';

class _MockDioAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;

  _MockDioAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    PreferenceStorage.resetForTesting();
    ApiClient.resetHttpClientForTesting();
    DioClient.resetForTesting();
    ApiClient.onAuthenticationLost = null;
  });

  tearDown(() {
    ApiClient.resetHttpClientForTesting();
    DioClient.resetForTesting();
    ApiClient.onAuthenticationLost = null;
  });

  group('Token refresh resilience & DioClient integration', () {
    test('Transient 503 during refresh preserves tokens and does not trigger auth loss', () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyAccessToken: 'expired-access',
        AppConstants.keyRefreshToken: 'valid-refresh',
      });
      bool authLostCalled = false;
      ApiClient.onAuthenticationLost = () => authLostCalled = true;

      ApiClient.setHttpClientForTesting(
        MockClient((request) async {
          if (request.url.path.endsWith('/auth/refresh')) {
            return http.Response(jsonEncode({'message': 'Service starting'}), 503);
          }
          return http.Response(jsonEncode({'message': 'Unauthorized'}), 401);
        }),
      );

      await expectLater(
        ApiClient.get(ApiEndpoints.storageUsage, requiresAuth: true),
        throwsA(isA<UnauthorizedException>()),
      );

      expect(authLostCalled, isFalse);
      expect(await TokenStorage.getAccessToken(), 'expired-access');
      expect(await TokenStorage.getRefreshToken(), 'valid-refresh');
    });

    test('Network SocketException during refresh preserves tokens and does not trigger auth loss', () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyAccessToken: 'expired-access',
        AppConstants.keyRefreshToken: 'valid-refresh',
      });
      bool authLostCalled = false;
      ApiClient.onAuthenticationLost = () => authLostCalled = true;

      ApiClient.setHttpClientForTesting(
        MockClient((request) async {
          if (request.url.path.endsWith('/auth/refresh')) {
            throw const SocketException('Connection refused');
          }
          return http.Response(jsonEncode({'message': 'Unauthorized'}), 401);
        }),
      );

      await expectLater(
        ApiClient.get(ApiEndpoints.storageUsage, requiresAuth: true),
        throwsA(isA<UnauthorizedException>()),
      );

      expect(authLostCalled, isFalse);
      expect(await TokenStorage.getAccessToken(), 'expired-access');
      expect(await TokenStorage.getRefreshToken(), 'valid-refresh');
    });

    test('DioClient 401 interceptor refreshes top-level token response and retries once', () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyAccessToken: 'old-dio-access',
        AppConstants.keyRefreshToken: 'old-dio-refresh',
      });

      int refreshCalls = 0;
      ApiClient.setHttpClientForTesting(
        MockClient((request) async {
          if (request.url.path.endsWith('/auth/refresh')) {
            refreshCalls++;
            return http.Response(
              jsonEncode({
                'accessToken': 'new-dio-access',
                'refreshToken': 'new-dio-refresh',
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );

      final dio = await DioClient.getInstance();
      final sentAuthHeaders = <dynamic>[];
      int dioCalls = 0;

      dio.httpClientAdapter = _MockDioAdapter((options) async {
        dioCalls++;
        sentAuthHeaders.add(options.headers['Authorization']);
        if (dioCalls == 1) {
          return ResponseBody.fromString(
            jsonEncode({'error': 'Unauthorized', 'message': 'Expired'}),
            401,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }
        return ResponseBody.fromString(
          jsonEncode({'quotaBytes': 1024}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });

      final res = await DioClient.get(ApiEndpoints.storageUsage);
      expect(res['quotaBytes'], 1024);
      expect(refreshCalls, 1);
      expect(dioCalls, 2);
      expect(sentAuthHeaders, ['Bearer old-dio-access', 'Bearer new-dio-access']);
    });

    test('Concurrent ApiClient and DioClient 401s share one refresh call', () async {
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyAccessToken: 'expired-shared-access',
        AppConstants.keyRefreshToken: 'shared-refresh',
      });

      int refreshCalls = 0;
      ApiClient.setHttpClientForTesting(
        MockClient((request) async {
          if (request.url.path.endsWith('/auth/refresh')) {
            refreshCalls++;
            await Future.delayed(const Duration(milliseconds: 30));
            return http.Response(
              jsonEncode({
                'accessToken': 'fresh-shared-access',
                'refreshToken': 'fresh-shared-refresh',
              }),
              200,
            );
          }
          if (request.headers['Authorization'] != 'Bearer fresh-shared-access') {
            return http.Response(jsonEncode({'message': 'Expired'}), 401);
          }
          return http.Response(jsonEncode({'ok': true}), 200);
        }),
      );

      final dio = await DioClient.getInstance();
      dio.httpClientAdapter = _MockDioAdapter((options) async {
        if (options.headers['Authorization'] != 'Bearer fresh-shared-access') {
          return ResponseBody.fromString(
            jsonEncode({'message': 'Expired'}),
            401,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        }
        return ResponseBody.fromString(
          jsonEncode({'ok': true}),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });

      final results = await Future.wait([
        ApiClient.get(ApiEndpoints.me),
        DioClient.get(ApiEndpoints.storageUsage),
      ]);

      expect(refreshCalls, 1);
      expect(results[0]['ok'], isTrue);
      expect(results[1]['ok'], isTrue);
    });
  });

  group('Cloud Render to USB switching validation', () {
    Future<void> pumpDialog(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => ServerConfigDialog.show(context),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    testWidgets('Switching from Render to USB with incompatible DB clears session cleanly', (tester) async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyCustomBaseUrl: ApiConfig.productionDefaultUrl,
        AppConstants.keyConnectionMode: ConnectionMode.production.name,
      });
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyAccessToken: 'render-access-token',
        AppConstants.keyRefreshToken: 'render-refresh-token',
      });

      bool authLostCalled = false;
      ApiClient.onAuthenticationLost = () => authLostCalled = true;
      final requestedUrls = <String>[];

      ApiClient.setHttpClientForTesting(
        MockClient((request) async {
          requestedUrls.add(request.url.toString());
          return http.Response(
            jsonEncode({'error': 'Unauthorized', 'message': 'Invalid token'}),
            401,
          );
        }),
      );

      await pumpDialog(tester);
      await tester.tap(find.text('USB (ADB)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save & Apply'));
      await tester.pumpAndSettle();

      expect(await PreferenceStorage.getBaseUrl(), ApiConfig.usbDefaultUrl);
      expect(requestedUrls, contains('http://127.0.0.1:5000/api/auth/me'));
      expect(requestedUrls, contains('http://127.0.0.1:5000/api/auth/refresh'));
      expect(authLostCalled, isTrue);
      expect(await TokenStorage.getAccessToken(), isNull);
      expect(
        find.textContaining('Please sign in to continue on this server'),
        findsOneWidget,
      );
    });

    testWidgets('Switching from Render to USB with shared DB/JWT keeps session active', (tester) async {
      SharedPreferences.setMockInitialValues({
        AppConstants.keyCustomBaseUrl: ApiConfig.productionDefaultUrl,
        AppConstants.keyConnectionMode: ConnectionMode.production.name,
      });
      FlutterSecureStorage.setMockInitialValues({
        AppConstants.keyAccessToken: 'shared-access-token',
        AppConstants.keyRefreshToken: 'shared-refresh-token',
      });

      bool authLostCalled = false;
      ApiClient.onAuthenticationLost = () => authLostCalled = true;

      ApiClient.setHttpClientForTesting(
        MockClient((request) async {
          if (request.url.toString() == 'http://127.0.0.1:5000/api/auth/me') {
            return http.Response(
              jsonEncode({
                'user': {
                  'id': 'usr-shared-1',
                  'email': 'shared@vertexdocs.com',
                  'role': 'USER',
                  'isActive': true,
                },
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );

      await pumpDialog(tester);
      await tester.tap(find.text('USB (ADB)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save & Apply'));
      await tester.pumpAndSettle();

      expect(await PreferenceStorage.getBaseUrl(), ApiConfig.usbDefaultUrl);
      expect(authLostCalled, isFalse);
      expect(await TokenStorage.getAccessToken(), 'shared-access-token');
      expect(find.textContaining('Connected to USB (127.0.0.1)'), findsOneWidget);
    });
  });
}

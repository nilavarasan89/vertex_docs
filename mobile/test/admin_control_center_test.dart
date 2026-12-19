import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vertexdoxs/core/localization/app_localizations.dart';
import 'package:vertexdoxs/core/localization/locale_provider.dart';
import 'package:vertexdoxs/core/theme/app_theme.dart';
import 'package:vertexdoxs/core/theme/theme_provider.dart';
import 'package:vertexdoxs/features/admin/screens/admin_dashboard_screen.dart';
import 'package:vertexdoxs/features/admin/services/admin_api_service.dart';
import 'package:vertexdoxs/features/auth/models/user_model.dart';
import 'package:vertexdoxs/features/auth/providers/auth_provider.dart';
import 'package:vertexdoxs/features/auth/screens/login_screen.dart';
import 'package:vertexdoxs/features/dashboard/widgets/dashboard_header.dart';
import 'package:vertexdoxs/features/documents/providers/document_provider.dart';
import 'package:vertexdoxs/features/notifications/widgets/notifications_sheet.dart';
import 'package:vertexdoxs/features/profile/models/user_profile_model.dart';
import 'package:vertexdoxs/features/profile/screens/profile_screen.dart';
import 'package:vertexdoxs/features/splash/screens/splash_screen.dart';

class _StubAuthProvider extends AuthProvider {
  UserModel? _stubUser;
  final bool _authResult;
  _StubAuthProvider(this._stubUser, {bool authResult = true})
    : _authResult = authResult;

  @override
  UserModel? get currentUser => _stubUser;

  @override
  bool get isAuthenticated => _stubUser != null;

  @override
  Future<bool> initializeAuth() async => _authResult && _stubUser != null;

  @override
  Future<bool> login({required String email, required String password}) async {
    return _stubUser != null;
  }

  @override
  Future<void> logout() async {
    _stubUser = null;
    notifyListeners();
  }
}

class _FakeAdminApiService implements AdminApiService {
  bool createCalled = false;
  String? createdRole;
  List<String>? createdPermissions;
  bool updatePermsCalled = false;
  List<String>? updatedPermissions;
  bool failStats = false;
  Duration statsDelay = Duration.zero;
  List<Map<String, dynamic>> stubRecentActivity = const [];
  bool stubPresenceEnabled = false;
  int loginHistoryCalls = 0;
  bool createAnnouncementCalled = false;
  bool supportReplyCalled = false;
  bool updateAdminDetailsCalled = false;
  String? updatedUserRoleId;
  String? updatedUserRoleValue;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<AdminDashboardStats> getDashboardStats({int days = 30}) async {
    if (statsDelay > Duration.zero) {
      await Future.delayed(statsDelay);
    }
    if (failStats) {
      throw Exception('Network timeout');
    }
    return AdminDashboardStats(
      totalUsers: 50,
      activeUsers: 48,
      suspendedUsers: 2,
      totalAdmins: 3,
      newRegistrations: 4,
      freeUsers: 40,
      premiumUsers: 10,
      verifiedRevenuePaise: 19900,
      successfulPayments: 2,
      failedPayments: 0,
      totalDocuments: 80,
      totalStorageBytes: 1024000,
      completedDocumentOps: 20,
      failedDocumentOps: 0,
      pdfConversions: 7,
      pdfCompressions: 5,
      pdfMerges: 8,
      aiRequests: 10,
      databaseStatus: 'ONLINE',
      aiStatus: 'ONLINE',
      storageStatus: 'LOCAL_ONLY',
      uptimeSeconds: 100,
      nodeVersion: 'v22.0.0',
      recentActivity: stubRecentActivity,
    );
  }

  @override
  Future<Map<String, dynamic>> getDocumentAnalytics({int days = 30}) async {
    return {
      'operationsByTool': [
        {'tool': 'MERGE_PDF', 'success': 12, 'failed': 0, 'avgDurationMs': 240},
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> getAiManagement() async {
    return {
      'configuredModel': 'qwen2.5:7b',
      'ollama': {'isOnline': true, 'latencyMs': 45},
      'metrics': {
        'totalRequests': 10,
        'dailyRequests': 4,
        'monthlyRequests': 10,
        'failedRequests': 0,
        'consentedUsers': 8,
        'nonConsentedUsers': 2,
      },
    };
  }

  @override
  Future<Map<String, dynamic>> getStorageOverview() async {
    return {
      'totals': {'totalDocumentBytes': 1024000, 'totalDocuments': 80},
      'service': {'driver': 'local', 'region': 'local', 'reachable': true},
    };
  }

  @override
  Future<Map<String, dynamic>> getSystemHealth() async {
    return {
      'services': [
        {'name': 'PostgreSQL', 'details': 'Connected', 'status': 'ONLINE'},
      ],
    };
  }

  @override
  Future<List<AdminAuditLogItem>> getAuditLogs({int limit = 50}) async {
    return [
      AdminAuditLogItem(
        id: 'log_1',
        action: 'ADMIN_LOGIN_SUCCESS',
        actorEmail: 'sa@example.com',
        actorRole: 'SUPER_ADMIN',
        result: 'SUCCESS',
        createdAt: DateTime(2026, 12, 2, 14, 0),
      ),
      AdminAuditLogItem(
        id: 'log_2',
        action: 'USER_STATUS_UPDATED',
        actorEmail: 'sa@example.com',
        actorRole: 'SUPER_ADMIN',
        result: 'SUCCESS',
        createdAt: DateTime(2026, 12, 2, 14, 5),
      ),
    ];
  }

  @override
  Future<Map<String, dynamic>> getRolesMatrix() async {
    return {
      'roles': [
        {
          'role': 'OPERATIONS_ADMIN',
          'label': 'Operations Administrator',
          'description': 'Ops role',
          'permissions': ['DASHBOARD_VIEW', 'USERS_VIEW', 'USERS_MANAGE'],
        },
        {
          'role': 'FINANCE_ADMIN',
          'label': 'Finance Administrator',
          'description': 'Finance role',
          'permissions': ['DASHBOARD_VIEW', 'PAYMENTS_VIEW', 'PAYMENTS_REFUND'],
        },
        {
          'role': 'SUPPORT_ADMIN',
          'label': 'Support Administrator',
          'description': 'Support role',
          'permissions': ['DASHBOARD_VIEW', 'USERS_VIEW', 'SUPPORT_VIEW'],
        },
      ],
    };
  }

  @override
  Future<Map<String, dynamic>> getUserDetail(String userId) async => {
    'id': userId,
    'email': 'ops@example.com',
    'fullName': 'Ops Admin',
    'role': 'OPERATIONS_ADMIN',
    'storagePlan': 'FREE',
    'subscriptionStatus': 'FREE',
    'documentCount': 3,
    'aiRequestsToday': 1,
    'deletionRequested': true,
    'deletionReason': 'No longer needed',
    'operationStats': {'completed': 5, 'failed': 0},
  };

  @override
  Future<List<AdminUserItem>> listUsers({
    int page = 1,
    int limit = 20,
    String? search,
    String? role,
    String? status,
  }) async {
    final all = [
      AdminUserItem(
        id: 'ops_1',
        email: 'ops@example.com',
        fullName: 'Ops Admin',
        role: 'OPERATIONS_ADMIN',
        isActive: true,
        storagePlan: 'FREE',
        subscriptionStatus: 'FREE',
        storageUsedBytes: '0',
        useCustomPermissions: true,
        customPermissions: const ['DASHBOARD_VIEW', 'USERS_VIEW'],
      ),
      AdminUserItem(
        id: 'user_1',
        email: 'regular@example.com',
        fullName: 'Regular User',
        role: 'USER',
        isActive: true,
        storagePlan: 'FREE',
        subscriptionStatus: 'FREE',
        storageUsedBytes: '0',
      ),
    ];
    if (role != null && role != 'ALL') {
      return all.where((u) => u.role.toUpperCase() == role.toUpperCase()).toList();
    }
    return all;
  }

  @override
  Future<void> updateUserRole(String userId, String role) async {
    updatedUserRoleId = userId;
    updatedUserRoleValue = role;
  }

  @override
  Future<Map<String, dynamic>> createAdmin({
    required String fullName,
    required String email,
    required String password,
    required String role,
    List<String>? permissions,
  }) async {
    createCalled = true;
    createdRole = role;
    createdPermissions = permissions;
    return {'id': 'new_admin_1', 'email': email, 'role': role};
  }

  @override
  Future<Map<String, dynamic>> updateAdminPermissions(
    String userId, {
    required List<String> permissions,
    bool useCustomPermissions = true,
  }) async {
    updatePermsCalled = true;
    updatedPermissions = permissions;
    return {'id': userId, 'effectivePermissions': permissions};
  }

  @override
  Future<List<AdminLoginHistoryItem>> getLoginHistory({
    int limit = 50,
    String? success,
  }) async {
    loginHistoryCalls += 1;
    return [
      AdminLoginHistoryItem(
        id: 'lh_1',
        email: 'user@example.com',
        role: 'USER',
        success: true,
        failureReason: null,
        createdAt: DateTime(2026, 12, 8, 15, 0),
      ),
      AdminLoginHistoryItem(
        id: 'lh_2',
        email: 'sa@example.com',
        role: 'SUPER_ADMIN',
        success: true,
        failureReason: 'LOGOUT',
        createdAt: DateTime(2026, 12, 8, 15, 5),
      ),
    ];
  }

  @override
  Future<List<AdminUserItem>> listAdmins() async =>
      (await listUsers(limit: 50))
          .where((u) => u.role.toUpperCase() != 'USER')
          .toList();

  @override
  Future<void> updateAdminDetails(
    String adminId, {
    String? fullName,
    bool? isActive,
  }) async {
    updateAdminDetailsCalled = true;
  }

  @override
  Future<List<Map<String, dynamic>>> getNotifications() async => [
    {
      'id': 'n1',
      'title': 'System Notice',
      'message': 'Scheduled maintenance window.',
      'status': 'DRAFT',
      'category': 'MAINTENANCE',
      'severity': 'WARNING',
    },
  ];

  @override
  Future<void> createAnnouncement({
    required String title,
    required String message,
    String category = 'GENERAL',
    String severity = 'INFO',
    String status = 'DRAFT',
  }) async {
    createAnnouncementCalled = true;
  }

  @override
  Future<void> deleteAnnouncement(String id) async {}

  @override
  Future<List<Map<String, dynamic>>> getSupportTickets({
    String? status,
  }) async => [
    {
      'id': 't1',
      'subject': 'PDF Export Help',
      'userEmail': 'user@example.com',
      'status': 'OPEN',
      'priority': 'HIGH',
    },
  ];

  @override
  Future<Map<String, dynamic>> getSupportTicketDetail(String id) async => {
    'id': id,
    'subject': 'PDF Export Help',
    'status': 'OPEN',
    'priority': 'HIGH',
    'messages': [
      {'senderRole': 'USER', 'message': 'Need help exporting', 'isInternalNote': false},
    ],
  };

  @override
  Future<void> updateSupportTicket(
    String id, {
    String? status,
    String? priority,
  }) async {}

  @override
  Future<void> replySupportTicket(
    String id,
    String message, {
    bool isInternalNote = false,
  }) async {
    supportReplyCalled = true;
  }

  @override
  Future<Map<String, dynamic>> getSystemSettings() async => {
    'maintenanceBannerEnabled': false,
    'maintenanceMessage': '',
  };

  @override
  Future<Map<String, dynamic>> updateSystemSettings({
    bool? maintenanceBannerEnabled,
    String? maintenanceMessage,
  }) async => {
    'maintenanceBannerEnabled': maintenanceBannerEnabled == true,
    'maintenanceMessage': maintenanceMessage ?? '',
  };

  @override
  Future<Map<String, dynamic>> getPresence() async {
    if (!stubPresenceEnabled) {
      throw UnimplementedError('Presence stub disabled for legacy snapshot test');
    }
    return {
      'onlineCount': 1,
      'offlineCount': 49,
      'activeSessionsCount': 1,
      'onlineUsers': [
        {
          'id': 'u_1',
          'fullName': 'Live User',
          'email': 'liveuser@example.com',
          'role': 'USER',
          'activeSessionCount': 1,
        },
      ],
      'recentAuthEvents': [
        {
          'id': 'ev_1',
          'eventType': 'LOGOUT',
          'email': 'liveuser@example.com',
          'role': 'USER',
          'createdAt': '2026-12-08T10:00:00Z',
        },
      ],
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});

  group('Flutter Admin Control Center RBAC & UI', () {
    test(
      'UserModel recognizes canonical and legacy admin roles & permissions',
      () {
        final regularUser = UserModel(
          id: '1',
          email: 'u@example.com',
          role: 'USER',
        );
        expect(regularUser.isAdmin, isFalse);
        expect(regularUser.hasAdminPermission('DASHBOARD_VIEW'), isFalse);

        final superAdmin = UserModel(
          id: '2',
          email: 'sa@example.com',
          role: 'SUPER_ADMIN',
        );
        expect(superAdmin.isAdmin, isTrue);
        expect(superAdmin.isSuperAdmin, isTrue);
        expect(superAdmin.hasAdminPermission('ROLES_MANAGE'), isTrue);

        final supportAdmin = UserModel(
          id: '3',
          email: 'sup@example.com',
          role: 'SUPPORT_ADMIN',
          adminPermissions: const [
            'DASHBOARD_VIEW',
            'USERS_VIEW',
            'SUPPORT_VIEW',
          ],
        );
        expect(supportAdmin.isAdmin, isTrue);
        expect(supportAdmin.isSuperAdmin, isFalse);
        expect(supportAdmin.hasAdminPermission('SUPPORT_VIEW'), isTrue);
        expect(supportAdmin.hasAdminPermission('PAYMENTS_VIEW'), isFalse);
      },
    );

    test('AdminDashboardStats parses backend /api/admin/dashboard JSON', () {
      final stats = AdminDashboardStats.fromJson({
        'generatedAt': '2026-11-29T12:00:00Z',
        'kpis': {
          'totalUsers': 90,
          'activeUsers': 88,
          'suspendedUsers': 2,
          'totalAdmins': 4,
          'newRegistrations': 5,
          'freeSubscriptions': 80,
          'premiumSubscriptions': 10,
          'verifiedRevenuePaise': 49900,
          'successfulPayments': 3,
          'failedPayments': 1,
          'totalDocuments': 120,
          'totalStorageBytes': 2048000,
          'completedDocumentOps': 40,
          'failedDocumentOps': 2,
          'pdfConversions': 12,
          'pdfCompressions': 14,
          'pdfMerges': 14,
          'aiRequests': 15,
        },
        'system': {
          'databaseStatus': 'ONLINE',
          'aiStatus': 'OFFLINE',
          'storageStatus': 'LOCAL_ONLY',
          'uptimeSeconds': 300,
          'nodeVersion': 'v22.0.0',
        },
        'recentActivity': [],
      });
      expect(stats.totalUsers, 90);
      expect(stats.totalAdmins, 4);
      expect(stats.pdfConversions, 12);
      expect(stats.pdfCompressions, 14);
      expect(stats.pdfMerges, 14);
      expect(stats.verifiedRevenuePaise, 49900);
      expect(stats.databaseStatus, 'ONLINE');
      expect(stats.aiStatus, 'OFFLINE');
    });

    testWidgets('Normal USER is blocked from AdminDashboardScreen', (
      tester,
    ) async {
      final auth = _StubAuthProvider(
        UserModel(id: 'u1', email: 'normal@example.com', role: 'USER'),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<AuthProvider>.value(value: auth),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const AdminDashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Administrator privileges required'), findsOneWidget);
      expect(find.text('Access Restricted'), findsOneWidget);
    });

    testWidgets(
      'SUPER_ADMIN renders AdminDashboardScreen in permanent Light Mode without Dark Mode toggle',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1080);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final auth = _StubAuthProvider(
          UserModel(
            id: 'sa1',
            email: 'aswinmuthuiya111424205006@prathyusha.edu.in',
            role: 'SUPER_ADMIN',
          ),
        );
        final key = GlobalKey();
        final themeProvider = ThemeProvider();

        final sampleOverview = AdminDashboardStats(
          totalUsers: 90,
          activeUsers: 88,
          suspendedUsers: 2,
          newRegistrations: 5,
          freeUsers: 80,
          premiumUsers: 10,
          verifiedRevenuePaise: 49900,
          successfulPayments: 3,
          failedPayments: 0,
          totalDocuments: 120,
          totalStorageBytes: 2048000,
          completedDocumentOps: 40,
          failedDocumentOps: 1,
          aiRequests: 15,
          databaseStatus: 'ONLINE',
          aiStatus: 'ONLINE',
          storageStatus: 'ONLINE',
          uptimeSeconds: 300,
          nodeVersion: 'v22.0.0',
          recentActivity: const [],
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider<ThemeProvider>.value(value: themeProvider),
            ],
            child: Consumer<ThemeProvider>(
              builder: (_, tp, _) => RepaintBoundary(
                key: key,
                child: MaterialApp(
                  theme: AppTheme.lightTheme,
                  themeMode: tp.themeMode,
                  home: AdminDashboardScreen(
                    enableAutoRefresh: false,
                    initialOverview: sampleOverview,
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.runAsync(
          () => themeProvider.setThemeMode(ThemeMode.light),
        );
        await tester.pumpAndSettle();
        expect(find.text('Overview'), findsOneWidget);
        expect(find.byTooltip('Switch to Dark Mode'), findsNothing);
        expect(find.byTooltip('Switch to Light Mode'), findsNothing);

        final outDir = Directory(
          r'C:\Users\aswin\.gemini\antigravity\brain\dede5056-190e-480c-b4c0-4f79389703fe\screenshots',
        );
        if (outDir.existsSync()) {
          await tester.runAsync(() async {
            final boundaryLight =
                key.currentContext!.findRenderObject() as RenderRepaintBoundary;
            final imgLight = await boundaryLight.toImage(pixelRatio: 1.0);
            final bytesLight = await imgLight.toByteData(
              format: ui.ImageByteFormat.png,
            );
            File('${outDir.path}\\admin_mobile_light.png')
                .writeAsBytesSync(bytesLight!.buffer.asUint8List());
          });
        }
      },
    );

    test('UserModel.toJson and fromJson preserve adminPermissions across cold-start cache', () {
      final original = UserModel(
        id: 'adm1',
        email: 'restricted@example.com',
        role: 'OPERATIONS_ADMIN',
        adminPermissions: const ['DASHBOARD_VIEW', 'USERS_VIEW'],
      );
      final restored = UserModel.fromJson(original.toJson());
      expect(restored.isAdmin, isTrue);
      expect(restored.isSuperAdmin, isFalse);
      expect(restored.adminPermissions, ['DASHBOARD_VIEW', 'USERS_VIEW']);
      expect(restored.hasAdminPermission('USERS_VIEW'), isTrue);
      expect(restored.hasAdminPermission('USERS_MANAGE'), isFalse);
    });

    testWidgets(
      'LoginScreen routes USER, ADMIN, and SUPER_ADMIN to unified /dashboard',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1280);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        Future<String?> runLoginRouting(UserModel user) async {
          String? navigatedTo;
          final auth = _StubAuthProvider(user);
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<AuthProvider>.value(value: auth),
                ChangeNotifierProvider(create: (_) => ThemeProvider()),
                ChangeNotifierProvider(create: (_) => LocaleProvider()),
                ChangeNotifierProvider(create: (_) => DocumentProvider()),
              ],
              child: MaterialApp(
                home: const LoginScreen(),
                routes: {
                  '/dashboard': (_) {
                    navigatedTo = '/dashboard';
                    return const Scaffold(body: Text('User Dashboard'));
                  },
                  '/admin': (_) {
                    navigatedTo = '/admin';
                    return const Scaffold(body: Text('Admin Dashboard'));
                  },
                },
              ),
            ),
          );
          await tester.pump();
          await tester.enterText(find.byType(TextFormField).at(0), user.email);
          await tester.enterText(
            find.byType(TextFormField).at(1),
            'Password123!',
          );
          await tester.ensureVisible(find.text('Sign In'));
          await tester.pump();
          await tester.tap(find.text('Sign In'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 300));
          // Clear widget tree before next sub-run
          await tester.pumpWidget(const SizedBox.shrink());
          return navigatedTo;
        }

        expect(
          await runLoginRouting(
            UserModel(id: 'u1', email: 'u@example.com', role: 'USER'),
          ),
          '/dashboard',
        );
        expect(
          await runLoginRouting(
            UserModel(id: 'a1', email: 'a@example.com', role: 'ADMIN'),
          ),
          '/dashboard',
        );
        expect(
          await runLoginRouting(
            UserModel(id: 's1', email: 's@example.com', role: 'SUPER_ADMIN'),
          ),
          '/dashboard',
        );
        expect(
          await runLoginRouting(
            UserModel(
              id: 'r1',
              email: 'r@example.com',
              role: 'SUPPORT_ADMIN',
              adminPermissions: const ['DASHBOARD_VIEW', 'SUPPORT_VIEW'],
            ),
          ),
          '/dashboard',
        );
      },
    );

    testWidgets(
      'SplashScreen cold-start routes authenticated SUPER_ADMIN, ADMIN, and USER to unified /dashboard',
      (tester) async {
        Future<String?> runSplash(UserModel user) async {
          String? landed;
          final auth = _StubAuthProvider(user, authResult: true);
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<AuthProvider>.value(value: auth),
                ChangeNotifierProvider(create: (_) => ThemeProvider()),
                ChangeNotifierProvider(create: (_) => LocaleProvider()),
                ChangeNotifierProvider(create: (_) => DocumentProvider()),
              ],
              child: MaterialApp(
                home: const SplashScreen(),
                routes: {
                  '/dashboard': (_) {
                    landed = '/dashboard';
                    return const Scaffold(body: Text('User Dashboard'));
                  },
                  '/admin': (_) {
                    landed = '/admin';
                    return const Scaffold(body: Text('Admin Dashboard'));
                  },
                  '/login': (_) {
                    landed = '/login';
                    return const Scaffold(body: Text('Login'));
                  },
                },
              ),
            ),
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 500));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          return landed;
        }

        expect(
          await runSplash(
            UserModel(id: 'sa1', email: 'sa@example.com', role: 'SUPER_ADMIN'),
          ),
          '/dashboard',
        );
        expect(
          await runSplash(
            UserModel(id: 'a1', email: 'a@example.com', role: 'ADMIN'),
          ),
          '/dashboard',
        );
        expect(
          await runSplash(
            UserModel(id: 'u1', email: 'u@example.com', role: 'USER'),
          ),
          '/dashboard',
        );
      },
    );

    testWidgets(
      'Restricted admin sees only permitted drawer modules and cannot see Roles & Permissions',
      (tester) async {
        final auth = _StubAuthProvider(
          UserModel(
            id: 'sup1',
            email: 'sup@example.com',
            role: 'SUPPORT_ADMIN',
            adminPermissions: const ['DASHBOARD_VIEW', 'SUPPORT_VIEW'],
          ),
        );
        final fakeApi = _FakeAdminApiService();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open drawer
        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();

        expect(find.text('Overview'), findsWidgets);
        expect(find.text('Support Tickets'), findsOneWidget);
        expect(find.text('Roles & Permissions'), findsNothing);
        expect(find.text('Payments'), findsNothing);
      },
    );

    testWidgets(
      'SUPER_ADMIN can create restricted admin and edit existing admin permissions',
      (tester) async {
        final auth = _StubAuthProvider(
          UserModel(id: 'sa1', email: 'sa@example.com', role: 'SUPER_ADMIN'),
        );
        final fakeApi = _FakeAdminApiService();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open drawer and tap Roles & Permissions
        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Roles & Permissions'));
        await tester.pumpAndSettle();

        expect(find.text('Create Administrator'), findsOneWidget);
        expect(
          find.text('ops@example.com • OPERATIONS_ADMIN (Restricted)'),
          findsOneWidget,
        );

        // Test Create Administrator dialog
        await tester.tap(find.text('Create Administrator'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(0), 'New Ops');
        await tester.enterText(
          find.byType(TextField).at(1),
          'newops@example.com',
        );
        await tester.enterText(find.byType(TextField).at(2), 'StrongPass123!');
        await tester.tap(find.text('Create Admin'));
        await tester.pumpAndSettle();

        expect(fakeApi.createCalled, isTrue);
        expect(fakeApi.createdRole, 'OPERATIONS_ADMIN');
        expect(fakeApi.createdPermissions, isNotEmpty);

        // Test Edit Permissions dialog
        await tester.tap(find.text('Permissions').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save Permissions'));
        await tester.pumpAndSettle();

        expect(fakeApi.updatePermsCalled, isTrue);
        expect(fakeApi.updatedPermissions, contains('DASHBOARD_VIEW'));
      },
    );

    testWidgets(
      'Session expiry / logout revokes AdminDashboardScreen access immediately',
      (tester) async {
        final auth = _StubAuthProvider(
          UserModel(id: 'sa1', email: 'sa@example.com', role: 'SUPER_ADMIN'),
        );
        final fakeApi = _FakeAdminApiService();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Overview'), findsOneWidget);

        await auth.logout();
        await tester.pumpAndSettle();
        expect(find.text('Access Restricted'), findsOneWidget);
      },
    );

    testWidgets(
      'Super Admin Overview renders branded header, welcome card, stats, quick actions, and bottom nav',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final auth = _StubAuthProvider(
          UserModel(
            id: 'sa1',
            email: 'sa@example.com',
            fullName: 'Super Admin',
            role: 'SUPER_ADMIN',
          ),
        );
        final fakeApi = _FakeAdminApiService()
          ..stubRecentActivity = [
            {
              'action': 'ADMIN_LOGIN_SUCCESS',
              'actorEmail': 'sa@example.com',
              'actorRole': 'SUPER_ADMIN',
              'result': 'SUCCESS',
              'createdAt': '2026-12-02T08:30:00Z',
            },
          ];

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('JM Vertex Docs'), findsOneWidget);
        expect(find.text('Admin Dashboard'), findsOneWidget);
        expect(find.text('SUPER ADMIN'), findsOneWidget);
        expect(find.text('Welcome, Super Admin!'), findsOneWidget);
        expect(find.text('Manage your platform efficiently.'), findsOneWidget);
        expect(find.text('Total Users'), findsOneWidget);
        expect(find.text('Verified Revenue'), findsOneWidget);
        expect(find.text('Subscriptions'), findsOneWidget);
        expect(find.text('Storage Used'), findsOneWidget);
        expect(find.text('Manage Users'), findsOneWidget);
        expect(find.text('View Documents'), findsOneWidget);
        expect(find.text('View Analytics'), findsOneWidget);
        expect(find.text('Settings'), findsWidgets);
        expect(find.text('Recent Admin Activity'), findsOneWidget);
        expect(find.text('ADMIN_LOGIN_SUCCESS'), findsOneWidget);
        expect(find.byType(NavigationBar), findsOneWidget);

        // Test bottom navigation switching: Analytics -> Logs (with Login History filter) -> Settings -> Overview
        await tester.tap(find.text('Analytics'));
        await tester.pumpAndSettle();
        expect(find.text('MERGE_PDF'), findsOneWidget);

        await tester.tap(find.text('Logs'));
        await tester.pumpAndSettle();
        expect(find.text('All Audit Logs'), findsOneWidget);
        expect(find.text('Login History'), findsOneWidget);
        expect(find.text('USER_STATUS_UPDATED'), findsOneWidget);

        await tester.tap(find.text('Login History'));
        await tester.pumpAndSettle();
        expect(fakeApi.loginHistoryCalls, greaterThanOrEqualTo(1));
        expect(find.text('LOGIN'), findsOneWidget);
        expect(find.text('LOGOUT'), findsWidgets);
        expect(find.textContaining('user@example.com'), findsOneWidget);
        expect(find.text('USER_STATUS_UPDATED'), findsNothing);

        await tester.tap(find.text('Settings').last);
        await tester.pumpAndSettle();
        expect(find.text('Administrator Profile'), findsOneWidget);
      },
    );

    testWidgets(
      'Users tab renders presence pills, search bar, filters, and user list without layout failure under AppTheme',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final auth = _StubAuthProvider(
          UserModel(
            id: 'sa1',
            email: 'sa@example.com',
            fullName: 'Super Admin',
            role: 'SUPER_ADMIN',
          ),
        );
        final fakeApi = _FakeAdminApiService()..stubPresenceEnabled = true;

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Users'));
        await tester.pumpAndSettle();

        expect(find.text('Admin • User Management'), findsOneWidget);
        expect(find.text('Online: 1'), findsOneWidget);
        expect(find.text('Active Sessions: 1'), findsOneWidget);
        expect(find.text('Search'), findsOneWidget);
        expect(find.text('Ops Admin'), findsOneWidget);

        // Verify tapping a user opens the detail bottom sheet without layout errors
        await tester.tap(find.text('Ops Admin'));
        await tester.pumpAndSettle();
        expect(find.text('Clear Request'), findsOneWidget);
        expect(find.text('Approve & Deactivate'), findsOneWidget);
      },
    );

    testWidgets(
      'Restricted admin only sees permitted bottom nav tabs and cannot access restricted modules',
      (tester) async {
        final auth = _StubAuthProvider(
          UserModel(
            id: 'sup1',
            email: 'support@example.com',
            role: 'SUPPORT_ADMIN',
            adminPermissions: const [
              'DASHBOARD_VIEW',
              'USERS_VIEW',
              'SUPPORT_VIEW',
            ],
          ),
        );
        final fakeApi = _FakeAdminApiService();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.text('Overview'), findsOneWidget);
        expect(find.text('Users'), findsOneWidget);
        expect(find.text('Analytics'), findsNothing);
        expect(find.text('Logs'), findsNothing);
      },
    );

    testWidgets(
      'AdminDashboardScreen handles loading, error + retry, and empty states cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final auth = _StubAuthProvider(
          UserModel(id: 'sa1', email: 'sa@example.com', role: 'SUPER_ADMIN'),
        );
        final fakeApi = _FakeAdminApiService()
          ..statsDelay = const Duration(milliseconds: 80)
          ..failStats = true;

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(CircularProgressIndicator), findsOneWidget);

        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(find.text('Retry'), findsOneWidget);

        fakeApi.failStats = false;
        await tester.tap(find.text('Retry'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pumpAndSettle();
        expect(find.text('No recent activity recorded.'), findsOneWidget);
      },
    );

    testWidgets(
      'Overview displays live presence and recent login/logout events when presence is available',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final auth = _StubAuthProvider(
          UserModel(id: 'sa1', email: 'sa@example.com', role: 'SUPER_ADMIN'),
        );
        final fakeApi = _FakeAdminApiService()..stubPresenceEnabled = true;

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Live Presence & Sessions'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Live Presence & Sessions'), findsOneWidget);
        expect(find.text('Online: 1'), findsOneWidget);
        expect(find.text('Active Sessions: 1'), findsOneWidget);

        await tester.scrollUntilVisible(
          find.text('Recent Login / Logout Events'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('Recent Login / Logout Events'), findsOneWidget);
        expect(find.text('LOGOUT'), findsOneWidget);
      },
    );

    testWidgets(
      'Admin can create announcements, reply to support tickets, and edit admin details',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final auth = _StubAuthProvider(
          UserModel(id: 'sa1', email: 'sa@example.com', role: 'SUPER_ADMIN'),
        );
        final fakeApi = _FakeAdminApiService();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Notifications: Create Announcement dialog
        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Notifications'));
        await tester.pumpAndSettle();
        expect(find.text('Create Announcement'), findsOneWidget);
        await tester.tap(find.text('Create Announcement'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).at(0), 'Security Patch');
        await tester.enterText(
          find.byType(TextField).at(1),
          'Please restart app to apply latest update.',
        );
        await tester.tap(find.text('Save Draft'));
        await tester.pumpAndSettle();
        expect(fakeApi.createAnnouncementCalled, isTrue);

        // Support: Open ticket conversation & send reply
        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Support Tickets'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('PDF Export Help'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).last, 'Try Save as PDF.');
        await tester.tap(find.text('Reply'));
        await tester.pumpAndSettle();
        expect(fakeApi.supportReplyCalled, isTrue);
        Navigator.of(tester.element(find.text('Reply'))).pop();
        await tester.pumpAndSettle();

        // Roles: Edit admin details
        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Roles & Permissions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Edit').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save Details'));
        await tester.pumpAndSettle();
        expect(fakeApi.updateAdminDetailsCalled, isTrue);
      },
    );

    testWidgets(
      'NotificationsSheet loads announcements from backend loader instead of hardcoded dummy data',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: NotificationsSheet(
                loader: () async => [
                  {
                    'id': 'ann_1',
                    'title': 'Live Maintenance Notice',
                    'message': 'Real server announcement delivered.',
                    'category': 'MAINTENANCE',
                    'severity': 'WARNING',
                    'publishedAt': '2026-12-09T09:00:00Z',
                  },
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Live Maintenance Notice'), findsOneWidget);
        expect(
          find.text('Real server announcement delivered.'),
          findsOneWidget,
        );
      },
    );

    test('AuthProvider lifecycle pauses heartbeat on paused without throwing', () {
      final auth = AuthProvider();
      auth.setCurrentUserForTesting(
        UserModel(id: 'u1', email: 'u1@example.com', role: 'USER'),
      );
      auth.handleAppLifecycleState(AppLifecycleState.paused);
      auth.handleAppLifecycleState(AppLifecycleState.detached);
      auth.dispose();
    });

    testWidgets(
      'DashboardHeader displays Profile & Settings for all roles instead of Admin shortcut',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1280);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        Future<void> pumpHeader(UserModel user, {VoidCallback? onProfileTap}) async {
          final auth = _StubAuthProvider(user);
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<AuthProvider>.value(value: auth),
                ChangeNotifierProvider(create: (_) => ThemeProvider()),
                ChangeNotifierProvider(create: (_) => LocaleProvider()),
              ],
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: Scaffold(
                  body: DashboardHeader(onProfileTap: onProfileTap),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        for (final role in ['USER', 'ADMIN', 'SUPER_ADMIN']) {
          bool tapped = false;
          await pumpHeader(
            UserModel(id: 'id_$role', email: '$role@example.com', role: role),
            onProfileTap: () => tapped = true,
          );
          expect(find.byKey(const Key('header_admin_dashboard_button')), findsNothing);
          final profileBtn = find.byKey(const Key('header_profile_settings_button'));
          expect(profileBtn, findsOneWidget);
          await tester.tap(profileBtn);
          await tester.pumpAndSettle();
          expect(tapped, isTrue);
        }
      },
    );

    testWidgets(
      'ProfileScreen renders profile info, account/app settings, and role-gated Administrative Access',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        Future<void> pumpProfile(UserModel user) async {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump();
          final auth = _StubAuthProvider(user);
          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<AuthProvider>.value(value: auth),
                ChangeNotifierProvider(create: (_) => ThemeProvider()),
                ChangeNotifierProvider(create: (_) => LocaleProvider()),
                ChangeNotifierProvider(create: (_) => DocumentProvider()),
              ],
              child: MaterialApp(
                localizationsDelegates: AppLocalizations.localizationsDelegates,
                supportedLocales: AppLocalizations.supportedLocales,
                home: ProfileScreen(
                  profileFetcher: () async => UserProfileModel(
                    id: user.id,
                    email: user.email,
                    fullName: user.fullName,
                    role: user.role,
                    preferences: const {
                      'notifications': {'push': true, 'email': false},
                    },
                    storagePlan: 'FREE',
                    subscriptionStatus: 'FREE',
                    storageQuotaBytes: 104857600,
                    storageUsedBytes: 0,
                    hasCloudAccess: false,
                    createdAt: DateTime(2026, 12, 1),
                  ),
                ),
                routes: {
                  '/admin': (_) => const Scaffold(body: Text('Admin Dashboard Screen')),
                },
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        // 1. Normal USER sees profile info & settings, NO Administrative Access
        await pumpProfile(
          UserModel(
            id: 'usr_900',
            email: 'normal.user@example.com',
            fullName: 'Normal User',
            role: 'USER',
          ),
        );
        expect(find.text('Profile & Settings'), findsOneWidget);
        expect(find.text('usr_900'), findsOneWidget);
        expect(find.text('USER'), findsOneWidget);
        expect(find.text('2026-12-01'), findsOneWidget);
        expect(find.text('Account Management'), findsOneWidget);
        expect(find.text('Application Settings'), findsOneWidget);
        expect(find.text('Dark'), findsNothing);
        expect(find.byKey(const Key('profile_admin_access_section')), findsNothing);
        expect(find.text('Admin Dashboard'), findsNothing);

        // 2. ADMIN sees Administrative Access -> Admin Dashboard (without Super Admin mgmt label)
        await pumpProfile(
          UserModel(
            id: 'adm_200',
            email: 'ops.admin@example.com',
            fullName: 'Ops Admin',
            role: 'ADMIN',
          ),
        );
        expect(find.byKey(const Key('profile_admin_access_section')), findsOneWidget);
        expect(find.textContaining('User & Administrator Management'), findsNothing);
        final adminItem = find.byKey(const Key('profile_screen_admin_dashboard_item'));
        expect(adminItem, findsOneWidget);
        await tester.ensureVisible(adminItem);
        await tester.tap(adminItem);
        await tester.pumpAndSettle();
        expect(find.text('Admin Dashboard Screen'), findsOneWidget);

        // 3. SUPER_ADMIN sees Administrative Access with full User & Administrator Management scope
        await pumpProfile(
          UserModel(
            id: 'sa_100',
            email: 'super@example.com',
            fullName: 'Super Admin',
            role: 'SUPER_ADMIN',
          ),
        );
        expect(find.byKey(const Key('profile_admin_access_section')), findsOneWidget);
        expect(find.textContaining('User & Administrator Management'), findsOneWidget);
      },
    );

    testWidgets(
      'AdminDashboardScreen switches back to User Dashboard without logging out',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1280);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final auth = _StubAuthProvider(
          UserModel(
            id: 'sa1',
            email: 'sa@example.com',
            role: 'SUPER_ADMIN',
            adminPermissions: const ['DASHBOARD_VIEW', 'USERS_VIEW', 'ROLES_VIEW'],
          ),
        );
        final fakeApi = _FakeAdminApiService();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
              ChangeNotifierProvider(create: (_) => LocaleProvider()),
            ],
            child: MaterialApp(
              initialRoute: '/admin',
              routes: {
                '/dashboard': (_) => const Scaffold(body: Text('Normal User Workspace')),
                '/admin': (_) => AdminDashboardScreen(
                  enableAutoRefresh: false,
                  apiService: fakeApi,
                ),
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const Key('admin_header_user_dashboard_btn')));
        await tester.pumpAndSettle();
        expect(find.text('Normal User Workspace'), findsOneWidget);
        expect(auth.isAuthenticated, isTrue);
      },
    );

    testWidgets(
      'SUPER_ADMIN can promote existing USER to ADMIN and revoke ADMIN back to USER',
      (tester) async {
        tester.view.physicalSize = const Size(540, 1280);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        final auth = _StubAuthProvider(
          UserModel(
            id: 'sa1',
            email: 'sa@example.com',
            role: 'SUPER_ADMIN',
            adminPermissions: const [
              'DASHBOARD_VIEW',
              'USERS_VIEW',
              'USERS_MANAGE',
              'ROLES_VIEW',
              'ROLES_MANAGE',
            ],
          ),
        );
        final fakeApi = _FakeAdminApiService();

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
              ChangeNotifierProvider(create: (_) => LocaleProvider()),
            ],
            child: MaterialApp(
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: fakeApi,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Open navigation menu'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Roles & Permissions'));
        await tester.pumpAndSettle();

        // Promote existing USER -> ADMIN
        await tester.tap(find.byKey(const Key('promote_user_to_admin_button')));
        await tester.pumpAndSettle();
        expect(find.text('Regular User'), findsOneWidget);
        await tester.tap(find.text('Regular User'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('confirm_promote_user_button')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(fakeApi.updatedUserRoleId, 'user_1');
        expect(fakeApi.updatedUserRoleValue, 'ADMIN');

        // Revoke existing admin -> USER
        await tester.tap(find.byKey(const Key('revoke_admin_ops_1')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm'));
        await tester.pumpAndSettle();
        expect(fakeApi.updatedUserRoleId, 'ops_1');
        expect(fakeApi.updatedUserRoleValue, 'USER');
      },
    );

    testWidgets(
      'AdminDashboardHeader fits cleanly without overflow on narrow 360dp phones',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final auth = _StubAuthProvider(
          UserModel(
            id: 'sup_jj',
            email: 'jj@example.com',
            fullName: 'Jay J',
            role: 'SUPER_ADMIN',
            adminPermissions: const [
              'DASHBOARD_VIEW',
              'USERS_VIEW',
              'DOCUMENTS_VIEW',
              'NOTIFICATIONS_VIEW',
              'AUDIT_LOGS_VIEW',
              'SETTINGS_SELF_MANAGE',
            ],
          ),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<AuthProvider>.value(value: auth),
              ChangeNotifierProvider(create: (_) => ThemeProvider()),
              ChangeNotifierProvider(create: (_) => LocaleProvider()),
            ],
            child: MaterialApp(
              home: AdminDashboardScreen(
                enableAutoRefresh: false,
                apiService: _FakeAdminApiService(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('SUPER ADMIN'), findsOneWidget);
        expect(find.text('JJ'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}

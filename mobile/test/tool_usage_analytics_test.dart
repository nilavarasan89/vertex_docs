import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vertexdoxs/core/services/tool_activity_tracker.dart';
import 'package:vertexdoxs/features/admin/screens/user_activity_detail_screen.dart';
import 'package:vertexdoxs/features/admin/services/admin_api_service.dart';
import 'package:vertexdoxs/features/admin/widgets/tool_analytics_charts.dart';
import 'package:vertexdoxs/features/admin/widgets/tool_usage_analytics_view.dart';

class _StubAnalyticsAdminApi implements AdminApiService {
  String lastPreset = '30d';
  String? lastSearch;
  String? lastRole;
  bool emptyMode;
  int overviewCalls = 0;

  _StubAnalyticsAdminApi({this.emptyMode = false});

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<ToolAnalyticsOverview> getToolAnalyticsOverview({
    String preset = '30d',
    String? startDate,
    String? endDate,
  }) async {
    lastPreset = preset;
    overviewCalls += 1;
    if (emptyMode) {
      return ToolAnalyticsOverview(
        range: ToolAnalyticsRange(preset: preset),
        totalRegisteredUsers: 12,
        totalActiveUsers: 11,
        totalToolSessions: 0,
        totalTimeSpentSeconds: 0,
        totalSuccessfulOperations: 0,
        mostUsedTool: null,
        totalDocumentsProcessed: 0,
        totalDocumentsInVault: 0,
      );
    }
    return ToolAnalyticsOverview(
      range: ToolAnalyticsRange(preset: preset),
      trackingStartedAt: DateTime(2026, 12, 1),
      totalRegisteredUsers: 120,
      totalActiveUsers: 98,
      totalToolSessions: 42,
      totalTimeSpentSeconds: 3720,
      totalSuccessfulOperations: 39,
      mostUsedTool: ToolUsageMetric(
        toolId: 'compress-pdf',
        toolName: 'PDF Compress',
        usageCount: 20,
        uniqueUsersCount: 15,
        completedCount: 19,
        failedCount: 1,
        totalDurationSeconds: 1800,
        lastUsedAt: DateTime(2026, 12, 14),
        sharePercent: 47.6,
        avgDurationSeconds: 90,
      ),
      totalDocumentsProcessed: 39,
      totalDocumentsInVault: 84,
    );
  }

  @override
  Future<ToolUsageDistributionData> getToolUsageDistribution({
    String preset = '30d',
    String? startDate,
    String? endDate,
  }) async {
    if (emptyMode) {
      return ToolUsageDistributionData(
        range: ToolAnalyticsRange(preset: preset),
        totalSessions: 0,
        previousTotalSessions: 0,
        tools: const [],
      );
    }
    return ToolUsageDistributionData(
      range: ToolAnalyticsRange(preset: preset),
      trackingStartedAt: DateTime(2026, 12, 1),
      totalSessions: 42,
      previousTotalSessions: 30,
      tools: [
        ToolUsageMetric(
          toolId: 'compress-pdf',
          toolName: 'PDF Compress',
          usageCount: 20,
          uniqueUsersCount: 15,
          completedCount: 19,
          failedCount: 1,
          totalDurationSeconds: 1800,
          lastUsedAt: DateTime(2026, 12, 14),
          sharePercent: 47.6,
          previousCount: 10,
          changePercent: 100.0,
          avgDurationSeconds: 90,
        ),
        ToolUsageMetric(
          toolId: 'merge-pdf',
          toolName: 'PDF Merge',
          usageCount: 14,
          uniqueUsersCount: 10,
          completedCount: 13,
          failedCount: 1,
          totalDurationSeconds: 1200,
          lastUsedAt: DateTime(2026, 12, 13),
          sharePercent: 33.3,
          previousCount: 12,
          changePercent: 16.7,
          avgDurationSeconds: 86,
        ),
        ToolUsageMetric(
          toolId: 'pdf-to-word',
          toolName: 'PDF to Word',
          usageCount: 8,
          uniqueUsersCount: 6,
          completedCount: 8,
          failedCount: 0,
          totalDurationSeconds: 720,
          lastUsedAt: DateTime(2026, 12, 12),
          sharePercent: 19.0,
          previousCount: 8,
          changePercent: 0.0,
          avgDurationSeconds: 90,
        ),
      ],
    );
  }

  @override
  Future<ToolTimeSpentData> getToolTimeSpent({
    String preset = '30d',
    String? startDate,
    String? endDate,
  }) async {
    if (emptyMode) {
      return ToolTimeSpentData(
        range: ToolAnalyticsRange(preset: preset),
        totalTimeSpentSeconds: 0,
        totalSessions: 0,
        tools: const [],
        dailyTrends: const [],
        monthlyTrends: const [],
      );
    }
    return ToolTimeSpentData(
      range: ToolAnalyticsRange(preset: preset),
      totalTimeSpentSeconds: 3720,
      totalSessions: 42,
      tools: const [
        ToolUsageMetric(
          toolId: 'compress-pdf',
          toolName: 'PDF Compress',
          usageCount: 20,
          uniqueUsersCount: 15,
          totalDurationSeconds: 1800,
          sharePercent: 47.6,
          avgDurationSeconds: 90,
        ),
        ToolUsageMetric(
          toolId: 'merge-pdf',
          toolName: 'PDF Merge',
          usageCount: 14,
          uniqueUsersCount: 10,
          totalDurationSeconds: 1200,
          sharePercent: 33.3,
          avgDurationSeconds: 86,
        ),
      ],
      dailyTrends: const [
        ToolTimeSeriesPoint(label: '2026-12-12', sessions: 12, durationSeconds: 900),
        ToolTimeSeriesPoint(label: '2026-12-13', sessions: 30, durationSeconds: 2820),
      ],
      monthlyTrends: const [
        ToolTimeSeriesPoint(label: '2026-12', sessions: 42, durationSeconds: 3720),
      ],
    );
  }

  @override
  Future<MostUsedToolsData> getMostUsedTools({
    String preset = '30d',
    String? startDate,
    String? endDate,
  }) async {
    if (emptyMode) {
      return MostUsedToolsData(
        range: ToolAnalyticsRange(preset: preset),
        totalSessions: 0,
        totalTimeSpentSeconds: 0,
        top5Tools: const [],
        tools: const [],
      );
    }
    const compress = ToolUsageMetric(
      toolId: 'compress-pdf',
      toolName: 'PDF Compress',
      usageCount: 20,
      uniqueUsersCount: 15,
      totalDurationSeconds: 1800,
      sharePercent: 47.6,
    );
    const merge = ToolUsageMetric(
      toolId: 'merge-pdf',
      toolName: 'PDF Merge',
      usageCount: 14,
      uniqueUsersCount: 10,
      totalDurationSeconds: 1200,
      sharePercent: 33.3,
    );
    const word = ToolUsageMetric(
      toolId: 'pdf-to-word',
      toolName: 'PDF to Word',
      usageCount: 8,
      uniqueUsersCount: 6,
      totalDurationSeconds: 720,
      sharePercent: 19.0,
    );
    return MostUsedToolsData(
      range: ToolAnalyticsRange(preset: preset),
      totalSessions: 42,
      totalTimeSpentSeconds: 3720,
      mostUsed: compress,
      secondMostUsed: merge,
      thirdMostUsed: word,
      leastUsed: word,
      top5Tools: const [compress, merge, word],
      tools: const [compress, merge, word],
    );
  }

  @override
  Future<UsersActivityPageData> getToolAnalyticsUsers({
    String preset = '30d',
    String? startDate,
    String? endDate,
    String? search,
    String? role,
    String? tool,
    String sortBy = 'usage',
    String sortOrder = 'desc',
    int page = 1,
    int limit = 20,
  }) async {
    lastSearch = search;
    lastRole = role;
    if (emptyMode) {
      return const UsersActivityPageData(
        availableTools: [],
        items: [],
        page: 1,
        limit: 15,
        total: 0,
        totalPages: 1,
      );
    }
    return UsersActivityPageData(
      availableTools: const ['PDF Compress', 'PDF Merge', 'PDF to Word'],
      items: [
        UserActivityRow(
          userId: 'user_42',
          fullName: 'Asha Menon',
          email: 'asha@example.com',
          role: 'USER',
          isActive: true,
          mostUsedTool: 'PDF Compress',
          totalSessions: 18,
          totalTimeSpentSeconds: 1440,
          lastActiveAt: DateTime(2026, 12, 14, 10, 30),
        ),
      ],
      page: 1,
      limit: 15,
      total: 1,
      totalPages: 1,
    );
  }

  @override
  Future<UserActivityDetailData> getUserActivityDetail(
    String userId, {
    String preset = '30d',
    String? startDate,
    String? endDate,
    int page = 1,
    int limit = 50,
  }) async {
    return UserActivityDetailData(
      range: ToolAnalyticsRange(preset: preset),
      userId: userId,
      fullName: 'Asha Menon',
      email: 'asha@example.com',
      role: 'USER',
      isActive: true,
      registrationDate: DateTime(2026, 11, 1),
      totalToolsUsed: 2,
      totalSessions: 18,
      totalTimeSpentSeconds: 1440,
      mostUsedTool: 'PDF Compress',
      lastActiveAt: DateTime(2026, 12, 14, 10, 30),
      toolBreakdown: [
        UserToolBreakdownItem(
          toolId: 'compress-pdf',
          toolName: 'PDF Compress',
          sessions: 12,
          totalTimeSpentSeconds: 960,
          avgDurationSeconds: 80,
          lastUsedAt: DateTime(2026, 12, 14, 10, 30),
          completedCount: 11,
          failedCount: 1,
        ),
      ],
      recentActivity: [
        UserActivitySessionItem(
          id: 'act_1',
          sessionId: 'sess_101',
          toolId: 'compress-pdf',
          toolName: 'PDF Compress',
          startedAt: DateTime(2026, 12, 14, 10, 15),
          endedAt: DateTime(2026, 12, 14, 10, 20),
          durationSeconds: 300,
          status: 'COMPLETED',
          operationResult: 'SUCCESS',
        ),
      ],
      page: 1,
      limit: 50,
      total: 1,
      totalPages: 1,
    );
  }
}

void main() {
  tearDown(() {
    ToolActivityTracker.enabled = true;
    ToolActivityTracker.startRequestOverride = null;
    ToolActivityTracker.updateRequestOverride = null;
  });

  test('ToolActivityTracker starts, deduplicates nested operations, and handles idle heartbeats', () async {
    final starts = <Map<String, dynamic>>[];
    final updates = <Map<String, dynamic>>[];

    ToolActivityTracker.startRequestOverride = (path, body) async {
      starts.add({'path': path, ...body});
      return {'ok': true};
    };
    ToolActivityTracker.updateRequestOverride = (path, body) async {
      updates.add({'path': path, ...body});
      return {'ok': true};
    };

    final result = await ToolActivityTracker.trackOperation(
      toolId: 'compress-pdf',
      toolName: 'PDF Compress',
      action: () async {
        return await ToolActivityTracker.trackOperation(
          toolId: 'compress-pdf',
          toolName: 'PDF Compress',
          action: () async => 'compressed_ok',
        );
      },
    );

    expect(result, 'compressed_ok');
    expect(starts.length, 1);
    expect(starts.first['toolId'], 'compress-pdf');
    expect(updates.length, 1);
    expect(updates.first['status'], 'COMPLETED');

    Object? caught;
    try {
      await ToolActivityTracker.trackOperation(
        toolId: 'merge-pdf',
        toolName: 'PDF Merge',
        action: () async => throw Exception('Corrupted file'),
      );
    } catch (e) {
      caught = e;
    }
    expect(caught, isNotNull);
    expect(starts.length, 2);
    expect(updates.last['status'], 'FAILED');

    updates.clear();
    final sessionId = await ToolActivityTracker.startInteractiveSession(
      toolId: 'ocr-pdf',
      toolName: 'OCR PDF',
    );
    expect(sessionId, isNotNull);
    ToolActivityTracker.handleAppLifecycleState(AppLifecycleState.paused);
    await Future<void>.delayed(Duration.zero);
    expect(updates.any((u) => u['active'] == false), isTrue);

    ToolActivityTracker.handleAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(Duration.zero);
    expect(updates.any((u) => u['active'] == true), isTrue);

    await ToolActivityTracker.endInteractiveSession(sessionId, status: 'COMPLETED');
  });

  testWidgets('ToolUsageAnalyticsView displays KPIs, 6 charts, tables and opens User Detail', (tester) async {
    final api = _StubAnalyticsAdminApi();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ToolUsageAnalyticsView(api: api),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Future<void> scrollToText(String text) async {
      final scrollable = find.byType(ListView).first;
      for (int i = 0; i < 18 && find.text(text).evaluate().isEmpty; i++) {
        await tester.drag(scrollable, const Offset(0, -350));
        await tester.pumpAndSettle();
      }
      // One extra gentle drag if near the bottom edge
      if (find.text(text).evaluate().isNotEmpty) {
        final center = tester.getCenter(find.text(text).first);
        if (center.dy > 540) {
          await tester.drag(scrollable, const Offset(0, -180));
          await tester.pumpAndSettle();
        }
      }
    }

    expect(find.text('Total Registered Users'), findsOneWidget);
    expect(find.text('120'), findsOneWidget);
    expect(find.text('Total Successful Operations'), findsOneWidget);
    expect(find.text('39'), findsOneWidget);
    expect(find.text('Most Used Tools'), findsOneWidget);
    expect(find.text('Most Used Tool: PDF Compress'), findsOneWidget);
    expect(find.byType(MostUsedToolsHorizontalBarChart), findsOneWidget);

    await scrollToText('Tool Usage Distribution – Donut Chart');
    expect(find.text('Tool Usage Distribution – Donut Chart'), findsOneWidget);
    expect(find.byType(ToolUsageDonutChart), findsOneWidget);

    await scrollToText('Individual Tool Usage Tracking');
    expect(find.text('Individual Tool Usage Tracking'), findsOneWidget);
    expect(find.byType(ToolUsageBarChart), findsOneWidget);

    await scrollToText('Daily Tool Usage – Line Chart');
    expect(find.text('Daily Tool Usage – Line Chart'), findsOneWidget);
    await scrollToText('Monthly Usage Trends – Line Chart');
    expect(find.text('Monthly Usage Trends – Line Chart'), findsOneWidget);
    expect(find.byType(ToolTrendLineChart), findsNWidgets(2));

    await scrollToText('User Activity Comparison – Bar Chart');
    expect(find.text('User Activity Comparison – Bar Chart'), findsOneWidget);
    expect(find.byType(UserActivityComparisonBarChart), findsOneWidget);
    await scrollToText('User Activity Details');
    expect(find.text('User Activity Details'), findsOneWidget);

    // Switch date range preset to Last 7D
    await tester.tap(find.text('Last 7D'));
    await tester.pumpAndSettle();
    expect(api.lastPreset, '7d');
    expect(api.overviewCalls, 2);

    // Tap user row inside User Activity Details table
    await scrollToText('Asha Menon');
    await tester.tap(find.text('Asha Menon'));
    await tester.pumpAndSettle();

    expect(find.byType(UserActivityDetailScreen), findsOneWidget);
    expect(find.text('Individual Tool Usage'), findsOneWidget);
    expect(find.text('12 sessions'), findsOneWidget);

    await scrollToText('Recent Activity History');
    expect(find.text('Recent Activity History'), findsOneWidget);
    expect(find.text('Start Time'), findsOneWidget);
    expect(find.text('End Time'), findsOneWidget);
    expect(find.text('COMPLETED'), findsOneWidget);
  });

  testWidgets('ToolUsageAnalyticsView displays No data available yet. when no sessions exist', (tester) async {
    final emptyApi = _StubAnalyticsAdminApi(emptyMode: true);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ToolUsageAnalyticsView(api: emptyApi),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('No data available yet.'), findsWidgets);
  });
}

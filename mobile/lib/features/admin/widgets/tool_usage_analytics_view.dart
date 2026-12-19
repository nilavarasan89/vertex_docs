import 'package:flutter/material.dart';

import '../screens/user_activity_detail_screen.dart';
import '../services/admin_api_service.dart';
import 'tool_analytics_charts.dart';

class ToolUsageAnalyticsView extends StatefulWidget {
  final AdminApiService api;

  const ToolUsageAnalyticsView({super.key, required this.api});

  @override
  State<ToolUsageAnalyticsView> createState() => _ToolUsageAnalyticsViewState();
}

class _ToolUsageAnalyticsViewState extends State<ToolUsageAnalyticsView> {
  static const List<(String, String)> _datePresets = [
    ('today', 'Today'),
    ('yesterday', 'Yesterday'),
    ('7d', 'Last 7D'),
    ('30d', 'Last 30D'),
    ('3m', 'Last 3M'),
    ('6m', 'Last 6M'),
    ('custom', 'Custom'),
  ];

  String _preset = '30d';
  String? _customStart;
  String? _customEnd;

  bool _loading = true;
  bool _usersLoading = false;
  String? _error;

  ToolAnalyticsOverview? _overview;
  ToolUsageDistributionData? _distribution;
  ToolTimeSpentData? _timeSpent;
  MostUsedToolsData? _mostUsed;
  UsersActivityPageData? _usersPage;

  final TextEditingController _searchCtrl = TextEditingController();
  String _roleFilter = 'ALL';
  String _toolFilter = 'ALL';
  String _sortBy = 'usage';
  String _sortOrder = 'desc';
  int _page = 1;
  bool _showDurationOnTrend = false;
  int _activeSubTab = 0; // 0: All, 1: Most Used, 2: Individual Tools, 3: Trends & Users

  @override
  void initState() {
    super.initState();
    _loadAllAnalytics();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAllAnalytics() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      ToolAnalyticsBundleData? bundle;
      try {
        bundle = await widget.api.getToolAnalyticsBundle(
          preset: _preset,
          startDate: _customStart,
          endDate: _customEnd,
          search: _searchCtrl.text,
          role: _roleFilter,
          tool: _toolFilter,
          sortBy: _sortBy,
          sortOrder: _sortOrder,
          page: _page,
          limit: 15,
        );
      } on NoSuchMethodError {
        // Test stubs without getToolAnalyticsBundle fall back cleanly.
        bundle = null;
      } catch (e) {
        final msg = e.toString().toLowerCase();
        if (msg.contains('404') ||
            msg.contains('not exist') ||
            msg.contains('notfound')) {
          bundle = null;
        } else {
          rethrow;
        }
      }

      if (bundle != null) {
        if (!mounted) return;
        setState(() {
          _overview = bundle!.overview;
          _distribution = bundle.distribution;
          _timeSpent = bundle.timeSpent;
          _mostUsed = bundle.mostUsed;
          _usersPage = bundle.usersPage;
          _loading = false;
        });
        return;
      }

      final overview = await widget.api.getToolAnalyticsOverview(
        preset: _preset,
        startDate: _customStart,
        endDate: _customEnd,
      );
      final distribution = await widget.api.getToolUsageDistribution(
        preset: _preset,
        startDate: _customStart,
        endDate: _customEnd,
      );
      final timeSpent = await widget.api.getToolTimeSpent(
        preset: _preset,
        startDate: _customStart,
        endDate: _customEnd,
      );
      final mostUsed = await widget.api.getMostUsedTools(
        preset: _preset,
        startDate: _customStart,
        endDate: _customEnd,
      );
      final usersPage = await widget.api.getToolAnalyticsUsers(
        preset: _preset,
        startDate: _customStart,
        endDate: _customEnd,
        search: _searchCtrl.text,
        role: _roleFilter,
        tool: _toolFilter,
        sortBy: _sortBy,
        sortOrder: _sortOrder,
        page: _page,
        limit: 15,
      );

      if (!mounted) return;
      setState(() {
        _overview = overview;
        _distribution = distribution;
        _timeSpent = timeSpent;
        _mostUsed = mostUsed;
        _usersPage = usersPage;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  Future<void> _reloadUsersTable({int? page}) async {
    setState(() {
      _usersLoading = true;
      if (page != null) _page = page;
    });
    try {
      final res = await widget.api.getToolAnalyticsUsers(
        preset: _preset,
        startDate: _customStart,
        endDate: _customEnd,
        search: _searchCtrl.text,
        role: _roleFilter,
        tool: _toolFilter,
        sortBy: _sortBy,
        sortOrder: _sortOrder,
        page: _page,
        limit: 15,
      );
      if (!mounted) return;
      setState(() {
        _usersPage = res;
        _usersLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _usersLoading = false);
    }
  }

  Future<void> _onPresetSelected(String preset) async {
    if (preset == 'custom') {
      final now = DateTime.now();
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(now.year - 2),
        lastDate: now,
      );
      if (picked == null) return;
      setState(() {
        _preset = 'custom';
        _customStart = picked.start.toIso8601String().split('T').first;
        _customEnd = picked.end.toIso8601String().split('T').first;
        _page = 1;
      });
      await _loadAllAnalytics();
      return;
    }

    setState(() {
      _preset = preset;
      _customStart = null;
      _customEnd = null;
      _page = 1;
    });
    await _loadAllAnalytics();
  }

  void _openUserDetail(UserActivityRow row) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => UserActivityDetailScreen(
          api: widget.api,
          userId: row.userId,
          initialPreset: _preset,
          initialStartDate: _customStart,
          initialEndDate: _customEnd,
          previewUser: row,
        ),
      ),
    );
  }

  String _formatDate(DateTime? dt) {
    if (dt == null) return 'Never';
    final l = dt.toLocal();
    final m = l.month.toString().padLeft(2, '0');
    final d = l.day.toString().padLeft(2, '0');
    return '${l.year}-$m-$d';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFFF8FAFC),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 900;
          final mainContent = _buildMainBody();
          if (!isWide) return mainContent;

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildNavySectionRail(),
              Expanded(child: mainContent),
            ],
          );
        },
      ),
    );
  }

  Widget _buildNavySectionRail() {
    const items = [
      (0, 'All Analytics', Icons.dashboard_customize_rounded),
      (1, 'Most Used Tools', Icons.emoji_events_rounded),
      (2, 'Individual Tools', Icons.build_circle_rounded),
      (3, 'Trends & Users', Icons.manage_accounts_rounded),
    ];

    return Container(
      width: 220,
      height: double.infinity,
      color: const Color(0xFF0F172A),
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Text(
              'TOOL USAGE & TIME',
              style: TextStyle(
                color: Color(0xFF94A3B8),
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
              ),
            ),
          ),
          const SizedBox(height: 8),
          ...items.map((item) {
            final active = _activeSubTab == item.$1;
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: active
                    ? const Color(0xFF2563EB).withValues(alpha: 0.24)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
              ),
              child: ListTile(
                dense: true,
                leading: Icon(
                  item.$3,
                  size: 18,
                  color: active ? const Color(0xFF93C5FD) : const Color(0xFF94A3B8),
                ),
                title: Text(
                  item.$2,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? Colors.white : const Color(0xFFCBD5E1),
                  ),
                ),
                onTap: () => setState(() => _activeSubTab = item.$1),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildMainBody() {
    return Column(
      children: [
        _buildDateFilterBar(),
        const Divider(height: 1, color: Color(0xFFE2E8F0)),
        Expanded(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : _error != null
                  ? _buildErrorState()
                  : RefreshIndicator(
                      onRefresh: _loadAllAnalytics,
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          _buildTrackingNoticeBanner(),
                          if (_activeSubTab == 0 || _activeSubTab == 1) ...[
                            _buildKpiCardsGrid(),
                            const SizedBox(height: 18),
                            _buildMostUsedToolsSection(),
                            const SizedBox(height: 18),
                            _buildDistributionDonutSection(),
                            const SizedBox(height: 18),
                          ],
                          if (_activeSubTab == 0 || _activeSubTab == 2) ...[
                            _buildIndividualToolsTrackingSection(),
                            const SizedBox(height: 18),
                          ],
                          if (_activeSubTab == 0 || _activeSubTab == 3) ...[
                            _buildDailyAndMonthlyTrendsSection(),
                            const SizedBox(height: 18),
                            _buildUserActivityDetailsSection(),
                          ],
                        ],
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildDateFilterBar() {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _datePresets.map((entry) {
                  final selected = _preset == entry.$1;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(
                        entry.$1 == 'custom' && _customStart != null && _customEnd != null
                            ? '${_customStart!} → ${_customEnd!}'
                            : entry.$2,
                      ),
                      selected: selected,
                      selectedColor: const Color(0xFF2563EB),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: selected ? Colors.white : const Color(0xFF334155),
                      ),
                      onSelected: (_) => _onPresetSelected(entry.$1),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Refresh analytics',
            onPressed: _loadAllAnalytics,
            icon: const Icon(Icons.refresh_rounded, color: Color(0xFF2563EB)),
          ),
        ],
      ),
    );
  }

  Widget _buildTrackingNoticeBanner() {
    final startedAt = _overview?.trackingStartedAt;
    final hasSessions = (_overview?.totalToolSessions ?? 0) > 0;
    final text = startedAt != null
        ? 'Real database telemetry collected since ${_formatDate(startedAt)}'
        : 'Real database telemetry active · No data available yet.';

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: hasSessions ? const Color(0xFFEFF6FF) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasSessions ? const Color(0xFFBFDBFE) : const Color(0xFFCBD5E1),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.verified_outlined,
            size: 16,
            color: hasSessions ? const Color(0xFF2563EB) : const Color(0xFF64748B),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: hasSessions ? const Color(0xFF1E40AF) : const Color(0xFF475569),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off_rounded, size: 44, color: Color(0xFFDC2626)),
            const SizedBox(height: 10),
            Text(
              _error ?? 'Failed to load tool usage & time tracking analytics.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF334155)),
            ),
            const SizedBox(height: 12),
            ElevatedButton.icon(
              onPressed: _loadAllAnalytics,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCardsGrid() {
    final o = _overview;
    final items = [
      (
        'Total Registered Users',
        '${o?.totalRegisteredUsers ?? 0}',
        Icons.people_alt_rounded,
        const Color(0xFF2563EB),
      ),
      (
        'Total Active Users',
        '${o?.totalActiveUsers ?? 0}',
        Icons.verified_user_rounded,
        const Color(0xFF10B981),
      ),
      (
        'Total Tool Sessions',
        '${o?.totalToolSessions ?? 0}',
        Icons.bolt_rounded,
        const Color(0xFF7C3AED),
      ),
      (
        'Total Time Spent',
        formatAnalyticsDuration(o?.totalTimeSpentSeconds ?? 0),
        Icons.timer_rounded,
        const Color(0xFF0EA5E9),
      ),
      (
        'Total Successful Operations',
        '${o?.totalSuccessfulOperations ?? 0}',
        Icons.check_circle_rounded,
        const Color(0xFF059669),
      ),
      (
        'Most Used Tool',
        o?.mostUsedTool?.toolName ?? 'No data available yet.',
        Icons.star_rounded,
        const Color(0xFFF59E0B),
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 760 ? 3 : 2;
        final cardW = (constraints.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: items.map((item) {
            return SizedBox(
              width: cardW,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: item.$4.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(item.$3, size: 17, color: item.$4),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.$1,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      item.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }

  Widget _buildMostUsedToolsSection() {
    final m = _mostUsed;
    final top = m?.mostUsed;
    final top5 = (m?.top5Tools.isNotEmpty == true)
        ? m!.top5Tools
        : (m?.tools.take(5).toList() ?? const <ToolUsageMetric>[]);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF0F172A), Color(0xFF1E3A8A), Color(0xFF5B21B6)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Most Used Tools',
                style: TextStyle(
                  color: Color(0xFFBFDBFE),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.6,
                ),
              ),
              const SizedBox(height: 8),
              if (top == null)
                const Text(
                  'No data available yet.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                )
              else ...[
                Text(
                  'Most Used Tool: ${top.toolName}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  children: [
                    _HighlightStat(label: 'Total Sessions', value: '${top.usageCount}'),
                    _HighlightStat(
                      label: 'Usage Share',
                      value: '${top.sharePercent.toStringAsFixed(1)}%',
                    ),
                    _HighlightStat(
                      label: 'Total Time Spent',
                      value: formatAnalyticsDuration(top.totalDurationSeconds),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (m?.secondMostUsed != null)
                      _RankBadge(rank: '2nd', tool: m!.secondMostUsed!),
                    if (m?.thirdMostUsed != null)
                      _RankBadge(rank: '3rd', tool: m!.thirdMostUsed!),
                    if (m?.leastUsed != null && (m?.tools.length ?? 0) > 1)
                      _RankBadge(rank: 'Least Used', tool: m!.leastUsed!),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFFE2E8F0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Most Used Tools – Horizontal Bar Chart',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 12),
              MostUsedToolsHorizontalBarChart(tools: top5),
              if (top5.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Divider(color: Color(0xFFE2E8F0)),
                const SizedBox(height: 8),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                    columnSpacing: 18,
                    columns: const [
                      DataColumn(label: Text('Rank')),
                      DataColumn(label: Text('Tool')),
                      DataColumn(label: Text('Sessions')),
                      DataColumn(label: Text('Total Time')),
                      DataColumn(label: Text('Share %')),
                      DataColumn(label: Text('vs Prev Period')),
                    ],
                    rows: List.generate(top5.length, (idx) {
                      final t = top5[idx];
                      final change = t.changePercent;
                      final changeText = change == null
                          ? 'Baseline'
                          : '${change >= 0 ? '+' : ''}${change.toStringAsFixed(1)}%';
                      return DataRow(
                        cells: [
                          DataCell(Text('#${idx + 1}', style: const TextStyle(fontWeight: FontWeight.w700))),
                          DataCell(Text(t.toolName, style: const TextStyle(fontWeight: FontWeight.w700))),
                          DataCell(Text('${t.usageCount}')),
                          DataCell(Text(formatAnalyticsDuration(t.totalDurationSeconds))),
                          DataCell(Text('${t.sharePercent.toStringAsFixed(1)}%')),
                          DataCell(Text(changeText)),
                        ],
                      );
                    }),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDistributionDonutSection() {
    final dist = _distribution;
    final tools = dist?.tools ?? const [];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Tool Usage Distribution – Donut Chart',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Usage frequency share across tracked tools in this period',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 16),
          ToolUsageDonutChart(
            tools: tools,
            totalSessions: dist?.totalSessions ?? 0,
          ),
        ],
      ),
    );
  }

  Widget _buildIndividualToolsTrackingSection() {
    final ts = _timeSpent;
    final timeTools = ts?.tools ?? const [];
    final rankedTools = _distribution?.tools ?? timeTools;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Individual Tool Usage Tracking',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Time Spent by Tool – Bar Chart & complete per-tool session breakdown',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 14),
          ToolUsageBarChart(tools: timeTools, measureDuration: true),
          const SizedBox(height: 16),
          if (rankedTools.isEmpty)
            const Text(
              'No data available yet.',
              style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                columnSpacing: 16,
                columns: const [
                  DataColumn(label: Text('Tool Name')),
                  DataColumn(label: Text('Users')),
                  DataColumn(label: Text('Sessions')),
                  DataColumn(label: Text('Total Time')),
                  DataColumn(label: Text('Avg Time')),
                  DataColumn(label: Text('Success')),
                  DataColumn(label: Text('Failed')),
                  DataColumn(label: Text('Last Used')),
                ],
                rows: rankedTools.map((t) {
                  return DataRow(
                    cells: [
                      DataCell(
                        Text(
                          t.toolName,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      DataCell(Text('${t.uniqueUsersCount}')),
                      DataCell(Text('${t.usageCount}')),
                      DataCell(Text(formatAnalyticsDuration(t.totalDurationSeconds))),
                      DataCell(Text(formatAnalyticsDuration(t.avgDurationSeconds))),
                      DataCell(
                        Text(
                          '${t.completedCount}',
                          style: const TextStyle(
                            color: Color(0xFF15803D),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          '${t.failedCount}',
                          style: TextStyle(
                            color: t.failedCount > 0
                                ? const Color(0xFFB91C1C)
                                : const Color(0xFF64748B),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      DataCell(Text(_formatDate(t.lastUsedAt))),
                    ],
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDailyAndMonthlyTrendsSection() {
    final ts = _timeSpent;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Usage Trends Over Time',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
              ),
              ActionChip(
                label: Text(_showDurationOnTrend ? 'Metric: Duration' : 'Metric: Sessions'),
                onPressed: () =>
                    setState(() => _showDurationOnTrend = !_showDurationOnTrend),
              ),
            ],
          ),
          const SizedBox(height: 14),
          const Text(
            'Daily Tool Usage – Line Chart',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 8),
          ToolTrendLineChart(
            points: ts?.dailyTrends ?? const [],
            showDuration: _showDurationOnTrend,
          ),
          const SizedBox(height: 18),
          const Text(
            'Monthly Usage Trends – Line Chart',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: Color(0xFF1E293B),
            ),
          ),
          const SizedBox(height: 8),
          ToolTrendLineChart(
            points: ts?.monthlyTrends ?? const [],
            showDuration: _showDurationOnTrend,
          ),
        ],
      ),
    );
  }

  Widget _buildUserActivityDetailsSection() {
    final usersPage = _usersPage;
    final rows = usersPage?.items ?? const [];
    final availableTools = usersPage?.availableTools ?? const [];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'User Activity Comparison – Bar Chart',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 10),
          UserActivityComparisonBarChart(users: rows),
          const SizedBox(height: 18),
          const Divider(color: Color(0xFFE2E8F0)),
          const SizedBox(height: 12),
          const Text(
            'User Activity Details',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Tap any user to open their Individual User Activity page.',
            style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchCtrl,
            decoration: InputDecoration(
              hintText: 'Search by user name or email...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: IconButton(
                icon: const Icon(Icons.arrow_forward_rounded),
                onPressed: () => _reloadUsersTable(page: 1),
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
              isDense: true,
            ),
            onSubmitted: (_) => _reloadUsersTable(page: 1),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              DropdownButton<String>(
                value: _roleFilter,
                items: const [
                  DropdownMenuItem(value: 'ALL', child: Text('Role: All')),
                  DropdownMenuItem(value: 'USER', child: Text('Role: USER')),
                  DropdownMenuItem(value: 'ADMIN', child: Text('Role: ADMIN')),
                  DropdownMenuItem(value: 'SUPER_ADMIN', child: Text('Role: SUPER_ADMIN')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _roleFilter = v);
                  _reloadUsersTable(page: 1);
                },
              ),
              DropdownButton<String>(
                value: availableTools.contains(_toolFilter) ? _toolFilter : 'ALL',
                items: [
                  const DropdownMenuItem(value: 'ALL', child: Text('Tool: All')),
                  ...availableTools.map(
                    (t) => DropdownMenuItem(value: t, child: Text(t)),
                  ),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _toolFilter = v);
                  _reloadUsersTable(page: 1);
                },
              ),
              DropdownButton<String>(
                value: _sortBy,
                items: const [
                  DropdownMenuItem(value: 'usage', child: Text('Sort: Sessions')),
                  DropdownMenuItem(value: 'timeSpent', child: Text('Sort: Time Spent')),
                  DropdownMenuItem(value: 'lastActive', child: Text('Sort: Last Active')),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  setState(() => _sortBy = v);
                  _reloadUsersTable(page: 1);
                },
              ),
              IconButton(
                tooltip: _sortOrder == 'desc' ? 'Descending' : 'Ascending',
                icon: Icon(
                  _sortOrder == 'desc'
                      ? Icons.south_rounded
                      : Icons.north_rounded,
                ),
                onPressed: () {
                  setState(
                    () => _sortOrder = _sortOrder == 'desc' ? 'asc' : 'desc',
                  );
                  _reloadUsersTable(page: 1);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (_usersLoading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (rows.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text(
                'No data available yet.',
                style: TextStyle(color: Color(0xFF64748B)),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                columnSpacing: 16,
                columns: const [
                  DataColumn(label: Text('User')),
                  DataColumn(label: Text('Role')),
                  DataColumn(label: Text('Most Used Tool')),
                  DataColumn(label: Text('Sessions')),
                  DataColumn(label: Text('Time Spent')),
                  DataColumn(label: Text('Last Active')),
                  DataColumn(label: Text('Status')),
                ],
                rows: rows.map((u) {
                  return DataRow(
                    cells: [
                      DataCell(
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              u.fullName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF2563EB),
                              ),
                            ),
                            Text(
                              u.email,
                              style: const TextStyle(
                                fontSize: 11,
                                color: Color(0xFF64748B),
                              ),
                            ),
                          ],
                        ),
                        onTap: () => _openUserDetail(u),
                      ),
                      DataCell(Text(u.role)),
                      DataCell(Text(u.mostUsedTool ?? 'None')),
                      DataCell(Text('${u.totalSessions}')),
                      DataCell(
                        Text(formatAnalyticsDuration(u.totalTimeSpentSeconds)),
                      ),
                      DataCell(Text(_formatDate(u.lastActiveAt))),
                      DataCell(
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: u.isActive
                                ? const Color(0xFFDCFCE7)
                                : const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            u.isActive ? 'Active' : 'Suspended',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: u.isActive
                                  ? const Color(0xFF15803D)
                                  : const Color(0xFFB91C1C),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          if (usersPage != null && usersPage.totalPages > 1) ...[
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: usersPage.page > 1
                      ? () => _reloadUsersTable(page: usersPage.page - 1)
                      : null,
                  child: const Text('Prev'),
                ),
                Text('Page ${usersPage.page} of ${usersPage.totalPages}'),
                TextButton(
                  onPressed: usersPage.page < usersPage.totalPages
                      ? () => _reloadUsersTable(page: usersPage.page + 1)
                      : null,
                  child: const Text('Next'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _HighlightStat extends StatelessWidget {
  final String label;
  final String value;
  const _HighlightStat({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11),
          ),
          Text(
            value,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _RankBadge extends StatelessWidget {
  final String rank;
  final ToolUsageMetric tool;
  const _RankBadge({required this.rank, required this.tool});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Text(
        '$rank: ${tool.toolName} (${tool.usageCount} · ${tool.sharePercent.toStringAsFixed(1)}%)',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

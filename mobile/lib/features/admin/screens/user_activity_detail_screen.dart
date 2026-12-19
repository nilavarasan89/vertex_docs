import 'package:flutter/material.dart';

import '../services/admin_api_service.dart';
import '../widgets/tool_analytics_charts.dart';

class UserActivityDetailScreen extends StatefulWidget {
  final AdminApiService api;
  final String userId;
  final String initialPreset;
  final String? initialStartDate;
  final String? initialEndDate;
  final UserActivityRow? previewUser;

  const UserActivityDetailScreen({
    super.key,
    required this.api,
    required this.userId,
    this.initialPreset = '30d',
    this.initialStartDate,
    this.initialEndDate,
    this.previewUser,
  });

  @override
  State<UserActivityDetailScreen> createState() =>
      _UserActivityDetailScreenState();
}

class _UserActivityDetailScreenState extends State<UserActivityDetailScreen> {
  static const List<(String, String)> _presets = [
    ('today', 'Today'),
    ('yesterday', 'Yesterday'),
    ('7d', 'Last 7D'),
    ('30d', 'Last 30D'),
    ('3m', 'Last 3M'),
    ('6m', 'Last 6M'),
    ('custom', 'Custom'),
  ];

  late String _preset;
  String? _customStart;
  String? _customEnd;
  bool _loading = true;
  String? _error;
  UserActivityDetailData? _detail;

  @override
  void initState() {
    super.initState();
    _preset = widget.initialPreset;
    _customStart = widget.initialStartDate;
    _customEnd = widget.initialEndDate;
    _loadDetail();
  }

  Future<void> _loadDetail() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await widget.api.getUserActivityDetail(
        widget.userId,
        preset: _preset,
        startDate: _customStart,
        endDate: _customEnd,
      );
      if (!mounted) return;
      setState(() {
        _detail = data;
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

  Future<void> _selectPreset(String preset) async {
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
      });
      await _loadDetail();
      return;
    }

    setState(() {
      _preset = preset;
      _customStart = null;
      _customEnd = null;
    });
    await _loadDetail();
  }

  String _formatDateTime(DateTime? dt) {
    if (dt == null) return 'Never';
    final l = dt.toLocal();
    final hh = l.hour % 12 == 0 ? 12 : l.hour % 12;
    final mm = l.minute.toString().padLeft(2, '0');
    final ampm = l.hour >= 12 ? 'PM' : 'AM';
    final month = l.month.toString().padLeft(2, '0');
    final day = l.day.toString().padLeft(2, '0');
    return '${l.year}-$month-$day $hh:$mm $ampm';
  }

  String _formatDateOnly(DateTime? dt) {
    if (dt == null) return 'N/A';
    final l = dt.toLocal();
    final month = l.month.toString().padLeft(2, '0');
    final day = l.day.toString().padLeft(2, '0');
    return '${l.year}-$month-$day';
  }

  @override
  Widget build(BuildContext context) {
    final name = _detail?.fullName ?? widget.previewUser?.fullName ?? 'User Activity';
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F172A),
        foregroundColor: Colors.white,
        title: Text(
          '$name · Activity',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loadDetail,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _presets.map((entry) {
                  final selected = _preset == entry.$1;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(entry.$2),
                      selected: selected,
                      selectedColor: const Color(0xFF2563EB),
                      labelStyle: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: selected ? Colors.white : const Color(0xFF334155),
                      ),
                      onSelected: (_) => _selectPreset(entry.$1),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
          const Divider(height: 1, color: Color(0xFFE2E8F0)),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.error_outline,
                                size: 42,
                                color: Color(0xFFDC2626),
                              ),
                              const SizedBox(height: 10),
                              Text(
                                _error!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Color(0xFF334155)),
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton.icon(
                                onPressed: _loadDetail,
                                icon: const Icon(Icons.refresh),
                                label: const Text('Retry'),
                              ),
                            ],
                          ),
                        ),
                      )
                    : RefreshIndicator(
                        onRefresh: _loadDetail,
                        child: ListView(
                          padding: const EdgeInsets.all(16),
                          children: [
                            _buildUserInfoCard(_detail!),
                            const SizedBox(height: 16),
                            _buildUserStatsGrid(_detail!),
                            const SizedBox(height: 20),
                            _buildToolBreakdownSection(_detail!),
                            const SizedBox(height: 20),
                            _buildRecentActivitySection(_detail!),
                          ],
                        ),
                      ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserInfoCard(UserActivityDetailData d) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.12),
            child: Text(
              d.fullName.isNotEmpty ? d.fullName[0].toUpperCase() : 'U',
              style: const TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: Color(0xFF2563EB),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  d.fullName,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF0F172A),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  d.email,
                  style: const TextStyle(fontSize: 13, color: Color(0xFF475569)),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _TagChip(
                      label: d.role,
                      bgColor: const Color(0xFFEEF2FF),
                      textColor: const Color(0xFF4338CA),
                    ),
                    _TagChip(
                      label: d.isActive ? 'Active' : 'Suspended',
                      bgColor: d.isActive
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFEE2E2),
                      textColor: d.isActive
                          ? const Color(0xFF15803D)
                          : const Color(0xFFB91C1C),
                    ),
                    _TagChip(
                      label: 'Registered: ${_formatDateOnly(d.registrationDate)}',
                      bgColor: const Color(0xFFF1F5F9),
                      textColor: const Color(0xFF334155),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUserStatsGrid(UserActivityDetailData d) {
    final cards = [
      ('Tools Used', '${d.totalToolsUsed}', Icons.widgets_rounded, const Color(0xFF2563EB)),
      ('Total Sessions', '${d.totalSessions}', Icons.bolt_rounded, const Color(0xFF7C3AED)),
      ('Time Spent', formatAnalyticsDuration(d.totalTimeSpentSeconds), Icons.timer_outlined, const Color(0xFF0EA5E9)),
      ('Most-Used Tool', d.mostUsedTool ?? 'None yet', Icons.star_rounded, const Color(0xFF10B981)),
      ('Last Active', _formatDateTime(d.lastActiveAt), Icons.schedule_rounded, const Color(0xFF475569)),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth > 620 ? 3 : 2;
        final itemWidth = (constraints.maxWidth - (cols - 1) * 10) / cols;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: cards.map((c) {
            return SizedBox(
              width: itemWidth,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(c.$3, size: 17, color: c.$4),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            c.$1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      c.$2,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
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

  Widget _buildToolBreakdownSection(UserActivityDetailData d) {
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
            'Individual Tool Usage',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 10),
          if (d.toolBreakdown.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No tool operations recorded for this user in the selected period.',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
            )
          else
            ...d.toolBreakdown.map(
              (t) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            t.toolName,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Last used: ${_formatDateTime(t.lastUsedAt)} · '
                            '${t.completedCount} ok / ${t.failedCount} failed',
                            style: const TextStyle(
                              fontSize: 11,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          '${t.sessions} sessions',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF2563EB),
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${formatAnalyticsDuration(t.totalTimeSpentSeconds)} '
                          '(avg ${formatAnalyticsDuration(t.avgDurationSeconds)})',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF475569),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildRecentActivitySection(UserActivityDetailData d) {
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
            'Recent Activity History',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 12),
          if (d.recentActivity.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'No data available yet.',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 13),
              ),
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(const Color(0xFFF1F5F9)),
                columnSpacing: 18,
                columns: const [
                  DataColumn(label: Text('Tool', style: TextStyle(fontWeight: FontWeight.w700))),
                  DataColumn(label: Text('Start Time', style: TextStyle(fontWeight: FontWeight.w700))),
                  DataColumn(label: Text('End Time', style: TextStyle(fontWeight: FontWeight.w700))),
                  DataColumn(label: Text('Duration', style: TextStyle(fontWeight: FontWeight.w700))),
                  DataColumn(label: Text('Status', style: TextStyle(fontWeight: FontWeight.w700))),
                ],
                rows: d.recentActivity.map((item) {
                  final ok = item.status == 'COMPLETED';
                  final failed = item.status == 'FAILED';
                  return DataRow(
                    cells: [
                      DataCell(Text(item.toolName, style: const TextStyle(fontWeight: FontWeight.w600))),
                      DataCell(Text(_formatDateTime(item.startedAt))),
                      DataCell(Text(item.endedAt != null ? _formatDateTime(item.endedAt) : 'In Progress')),
                      DataCell(Text(formatAnalyticsDuration(item.durationSeconds))),
                      DataCell(
                        _TagChip(
                          label: item.status,
                          bgColor: ok
                              ? const Color(0xFFDCFCE7)
                              : (failed
                                  ? const Color(0xFFFEE2E2)
                                  : const Color(0xFFFEF3C7)),
                          textColor: ok
                              ? const Color(0xFF15803D)
                              : (failed
                                  ? const Color(0xFFB91C1C)
                                  : const Color(0xFFB45309)),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  final String label;
  final Color bgColor;
  final Color textColor;

  const _TagChip({
    required this.label,
    required this.bgColor,
    required this.textColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: textColor,
        ),
      ),
    );
  }
}

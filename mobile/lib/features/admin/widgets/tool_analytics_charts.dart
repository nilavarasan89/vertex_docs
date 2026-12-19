import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../services/admin_api_service.dart';

/// Blue & Purple accent palette aligned with the Vertex Docs Light-Only Admin Design.
const List<Color> kAnalyticsPalette = [
  Color(0xFF2563EB), // Royal Blue
  Color(0xFF7C3AED), // Vibrant Purple
  Color(0xFF0EA5E9), // Sky Blue
  Color(0xFF8B5CF6), // Soft Violet
  Color(0xFF10B981), // Emerald
  Color(0xFFF59E0B), // Amber
  Color(0xFFEC4899), // Rose
  Color(0xFF64748B), // Slate
];

String formatAnalyticsDuration(int seconds) {
  if (seconds <= 0) return '0s';
  if (seconds < 60) return '${seconds}s';
  final hours = seconds ~/ 3600;
  final mins = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  if (hours > 0) {
    return mins > 0 ? '${hours}h ${mins}m' : '${hours}h';
  }
  return secs > 0 && mins < 10 ? '${mins}m ${secs}s' : '${mins}m';
}

/// 1. Tool Usage Distribution – Donut Chart
class ToolUsageDonutChart extends StatelessWidget {
  final List<ToolUsageMetric> tools;
  final int totalSessions;

  const ToolUsageDonutChart({
    super.key,
    required this.tools,
    required this.totalSessions,
  });

  @override
  Widget build(BuildContext context) {
    if (tools.isEmpty || totalSessions == 0) {
      return const _EmptyChartBox(message: 'No data available yet.');
    }

    final display = tools.take(6).toList();
    return Row(
      children: [
        SizedBox(
          width: 132,
          height: 132,
          child: CustomPaint(
            painter: _DonutPainter(tools: display, total: totalSessions),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$totalSessions',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF0F172A),
                    ),
                  ),
                  const Text(
                    'Sessions',
                    style: TextStyle(
                      fontSize: 10,
                      color: Color(0xFF64748B),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: List.generate(display.length, (i) {
              final t = display[i];
              final color = kAnalyticsPalette[i % kAnalyticsPalette.length];
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        t.toolName,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF1E293B),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Text(
                      '${t.sharePercent.toStringAsFixed(1)}%',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ],
                ),
              );
            }),
          ),
        ),
      ],
    );
  }
}

class _DonutPainter extends CustomPainter {
  final List<ToolUsageMetric> tools;
  final int total;

  _DonutPainter({required this.tools, required this.total});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 10;
    const stroke = 18.0;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final bgPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = const Color(0xFFE2E8F0);
    canvas.drawArc(rect, 0, math.pi * 2, false, bgPaint);

    double startAngle = -math.pi / 2;
    for (int i = 0; i < tools.length; i++) {
      final sweep = (tools[i].usageCount / total) * math.pi * 2;
      if (sweep <= 0) continue;
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt
        ..color = kAnalyticsPalette[i % kAnalyticsPalette.length];
      canvas.drawArc(rect, startAngle, sweep, false, paint);
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter oldDelegate) =>
      oldDelegate.tools != tools || oldDelegate.total != total;
}

/// 2. Most Used Tools – Horizontal Bar Chart (Top 5)
class MostUsedToolsHorizontalBarChart extends StatelessWidget {
  final List<ToolUsageMetric> tools;

  const MostUsedToolsHorizontalBarChart({super.key, required this.tools});

  @override
  Widget build(BuildContext context) {
    final top = tools.take(5).toList();
    if (top.isEmpty) {
      return const _EmptyChartBox(message: 'No data available yet.');
    }

    final maxSessions = top.fold<int>(1, (m, t) => math.max(m, t.usageCount));

    return Column(
      children: List.generate(top.length, (i) {
        final t = top[i];
        final ratio = t.usageCount / maxSessions;
        final color = kAnalyticsPalette[i % kAnalyticsPalette.length];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '#${i + 1} ${t.toolName}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  Text(
                    '${t.usageCount} sessions (${t.sharePercent.toStringAsFixed(1)}%)',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF475569),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: ratio.clamp(0.03, 1.0),
                  minHeight: 9,
                  backgroundColor: const Color(0xFFE2E8F0),
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}

/// 3. Time Spent by Tool – Vertical Bar Chart (Duration in Seconds)
class ToolUsageBarChart extends StatelessWidget {
  final List<ToolUsageMetric> tools;
  final bool measureDuration;

  const ToolUsageBarChart({
    super.key,
    required this.tools,
    this.measureDuration = true,
  });

  @override
  Widget build(BuildContext context) {
    final top = tools.take(6).toList();
    if (top.isEmpty) {
      return const _EmptyChartBox(message: 'No data available yet.');
    }

    final entries = top
        .map(
          (t) => _BarEntry(
            label: t.toolName,
            value: (measureDuration ? t.totalDurationSeconds : t.usageCount).toDouble(),
            displayText: measureDuration
                ? formatAnalyticsDuration(t.totalDurationSeconds)
                : '${t.usageCount}',
          ),
        )
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 190,
          child: CustomPaint(
            painter: _GenericBarPainter(
              entries: entries,
              labelColor: const Color(0xFF475569),
              gridColor: const Color(0xFFE2E8F0),
              yAxisFormatDuration: measureDuration,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: List.generate(top.length, (i) {
            final color = kAnalyticsPalette[i % kAnalyticsPalette.length];
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '${entries[i].label} (${entries[i].displayText})',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF334155),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            );
          }),
        ),
      ],
    );
  }
}

/// Horizontal Time Spent bar list kept for compact breakdown
class ToolTimeHorizontalBarChart extends StatelessWidget {
  final List<ToolUsageMetric> tools;

  const ToolTimeHorizontalBarChart({super.key, required this.tools});

  @override
  Widget build(BuildContext context) {
    final top = tools.take(6).toList();
    if (top.isEmpty) {
      return const _EmptyChartBox(message: 'No data available yet.');
    }

    final maxDur = top.fold<int>(
      1,
      (m, t) => math.max(m, t.totalDurationSeconds),
    );

    return Column(
      children: List.generate(top.length, (i) {
        final t = top[i];
        final ratio = t.totalDurationSeconds / maxDur;
        final color = kAnalyticsPalette[i % kAnalyticsPalette.length];
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      t.toolName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1E293B),
                      ),
                    ),
                  ),
                  Text(
                    '${formatAnalyticsDuration(t.totalDurationSeconds)}  '
                    '(avg ${formatAnalyticsDuration(t.avgDurationSeconds)} · ${t.usageCount}x)',
                    style: const TextStyle(
                      fontSize: 11,
                      color: Color(0xFF475569),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: LinearProgressIndicator(
                  value: ratio.clamp(0.02, 1.0),
                  minHeight: 8,
                  backgroundColor: const Color(0xFFE2E8F0),
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}

/// 4 & 5. Daily Tool Usage / Monthly Usage Trends – Line Chart
class ToolTrendLineChart extends StatelessWidget {
  final List<ToolTimeSeriesPoint> points;
  final bool showDuration;

  const ToolTrendLineChart({
    super.key,
    required this.points,
    this.showDuration = false,
  });

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) {
      return const _EmptyChartBox(message: 'No data available yet.');
    }

    return SizedBox(
      height: 170,
      width: double.infinity,
      child: CustomPaint(
        painter: _TrendLinePainter(
          points: points,
          showDuration: showDuration,
        ),
      ),
    );
  }
}

/// 6. User Activity Comparison – Bar Chart
class UserActivityComparisonBarChart extends StatelessWidget {
  final List<UserActivityRow> users;

  const UserActivityComparisonBarChart({super.key, required this.users});

  @override
  Widget build(BuildContext context) {
    final activeUsers = users.where((u) => u.totalSessions > 0).take(6).toList();
    if (activeUsers.isEmpty) {
      return const _EmptyChartBox(message: 'No data available yet.');
    }

    final entries = activeUsers
        .map(
          (u) => _BarEntry(
            label: u.fullName.trim().isNotEmpty ? u.fullName.trim() : u.email,
            value: u.totalSessions.toDouble(),
            displayText: '${u.totalSessions} · ${formatAnalyticsDuration(u.totalTimeSpentSeconds)}',
          ),
        )
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 185,
          child: CustomPaint(
            painter: _GenericBarPainter(
              entries: entries,
              labelColor: const Color(0xFF475569),
              gridColor: const Color(0xFFE2E8F0),
              yAxisFormatDuration: false,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 6,
          children: List.generate(activeUsers.length, (i) {
            final color = kAnalyticsPalette[i % kAnalyticsPalette.length];
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(width: 5),
                Text(
                  '${entries[i].label} (${entries[i].displayText})',
                  style: const TextStyle(
                    fontSize: 11,
                    color: Color(0xFF334155),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            );
          }),
        ),
      ],
    );
  }
}

class _BarEntry {
  final String label;
  final double value;
  final String displayText;

  _BarEntry({
    required this.label,
    required this.value,
    required this.displayText,
  });
}

class _GenericBarPainter extends CustomPainter {
  final List<_BarEntry> entries;
  final Color labelColor;
  final Color gridColor;
  final bool yAxisFormatDuration;

  _GenericBarPainter({
    required this.entries,
    required this.labelColor,
    required this.gridColor,
    required this.yAxisFormatDuration,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final maxVal = entries.fold<double>(0.0, (m, e) => math.max(m, e.value));
    final effectiveMax = maxVal > 0 ? maxVal : 1.0;

    const topPad = 20.0;
    const bottomPad = 28.0;
    const leftPad = 36.0;
    final chartH = size.height - topPad - bottomPad;
    final chartW = size.width - leftPad - 8;
    if (chartH <= 0 || chartW <= 0) return;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    for (int step = 0; step <= 3; step++) {
      final y = topPad + chartH - (chartH * step / 3);
      canvas.drawLine(Offset(leftPad, y), Offset(size.width - 4, y), gridPaint);
      final raw = ((effectiveMax * step) / 3).round();
      final valLabel =
          yAxisFormatDuration ? formatAnalyticsDuration(raw) : raw.toString();
      final tp = TextPainter(
        text: TextSpan(
          text: valLabel,
          style: TextStyle(fontSize: 9, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 6, y - tp.height / 2));
    }

    final slotW = chartW / entries.length;
    final barW = math.min(28.0, slotW * 0.56);

    for (int i = 0; i < entries.length; i++) {
      final e = entries[i];
      final h = (e.value / effectiveMax) * chartH;
      final cx = leftPad + slotW * (i + 0.5);
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTWH(cx - barW / 2, topPad + chartH - h, barW, math.max(2, h)),
        topLeft: const Radius.circular(6),
        topRight: const Radius.circular(6),
      );

      final paint = Paint()
        ..color = kAnalyticsPalette[i % kAnalyticsPalette.length];
      canvas.drawRRect(rect, paint);

      final topText = yAxisFormatDuration
          ? formatAnalyticsDuration(e.value.round())
          : e.value.round().toString();
      final countPainter = TextPainter(
        text: TextSpan(
          text: topText,
          style: const TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: Color(0xFF0F172A),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      countPainter.paint(
        canvas,
        Offset(cx - countPainter.width / 2, topPad + chartH - h - 14),
      );

      final shortName =
          e.label.length > 8 ? '${e.label.substring(0, 7)}…' : e.label;
      final namePainter = TextPainter(
        text: TextSpan(
          text: shortName,
          style: TextStyle(fontSize: 10, color: labelColor),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: slotW);
      namePainter.paint(
        canvas,
        Offset(cx - namePainter.width / 2, topPad + chartH + 6),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _GenericBarPainter oldDelegate) =>
      oldDelegate.entries != entries;
}

class _TrendLinePainter extends CustomPainter {
  final List<ToolTimeSeriesPoint> points;
  final bool showDuration;

  _TrendLinePainter({required this.points, required this.showDuration});

  @override
  void paint(Canvas canvas, Size size) {
    const topPad = 18.0;
    const bottomPad = 26.0;
    const leftPad = 36.0;
    const rightPad = 12.0;

    final chartH = size.height - topPad - bottomPad;
    final chartW = size.width - leftPad - rightPad;
    if (chartH <= 0 || chartW <= 0) return;

    final values = points
        .map((p) => (showDuration ? p.durationSeconds : p.sessions).toDouble())
        .toList();
    final maxVal = values.fold<double>(1.0, (m, v) => math.max(m, v));

    final gridPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1;

    for (int s = 0; s <= 3; s++) {
      final y = topPad + chartH - (chartH * s / 3);
      canvas.drawLine(Offset(leftPad, y), Offset(size.width - rightPad, y), gridPaint);
      final labelVal = (maxVal * s / 3).round();
      final label = showDuration
          ? formatAnalyticsDuration(labelVal)
          : labelVal.toString();
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(fontSize: 9, color: Color(0xFF64748B)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 5, y - tp.height / 2));
    }

    final coords = <Offset>[];
    for (int i = 0; i < points.length; i++) {
      final x = points.length == 1
          ? leftPad + chartW / 2
          : leftPad + (chartW * i / (points.length - 1));
      final y = topPad + chartH - (values[i] / maxVal) * chartH;
      coords.add(Offset(x, y));
    }

    final areaPath = Path()..moveTo(coords.first.dx, topPad + chartH);
    for (final c in coords) {
      areaPath.lineTo(c.dx, c.dy);
    }
    areaPath.lineTo(coords.last.dx, topPad + chartH);
    areaPath.close();

    final areaPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0x442563EB), Color(0x057C3AED)],
      ).createShader(Rect.fromLTWH(leftPad, topPad, chartW, chartH));
    canvas.drawPath(areaPath, areaPaint);

    final linePath = Path()..moveTo(coords.first.dx, coords.first.dy);
    for (int i = 1; i < coords.length; i++) {
      linePath.lineTo(coords[i].dx, coords[i].dy);
    }
    final linePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..color = const Color(0xFF2563EB);
    canvas.drawPath(linePath, linePaint);

    final dotPaint = Paint()..color = const Color(0xFF7C3AED);
    for (final c in coords) {
      canvas.drawCircle(c, 3.5, dotPaint);
    }

    final labelIndexes = <int>{0, points.length - 1};
    if (points.length > 2) labelIndexes.add(points.length ~/ 2);
    for (final idx in labelIndexes) {
      final raw = points[idx].label;
      final shortLabel = raw.length >= 10 ? raw.substring(5) : raw;
      final tp = TextPainter(
        text: TextSpan(
          text: shortLabel,
          style: const TextStyle(fontSize: 9, color: Color(0xFF64748B)),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final dx = (coords[idx].dx - tp.width / 2)
          .clamp(leftPad, size.width - rightPad - tp.width);
      tp.paint(canvas, Offset(dx, topPad + chartH + 6));
    }
  }

  @override
  bool shouldRepaint(covariant _TrendLinePainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.showDuration != showDuration;
}

class _EmptyChartBox extends StatelessWidget {
  final String message;
  const _EmptyChartBox({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          const Icon(Icons.bar_chart_rounded, size: 32, color: Color(0xFF94A3B8)),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }
}

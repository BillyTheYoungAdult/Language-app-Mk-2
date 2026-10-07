// A course's progress graph: words learned over time (solid), the goal
// (dashed: where the daily goal says you'd be), and where your actual pace
// is heading (dotted), up to the end date or the projected finish. Drawn by
// hand with a CustomPainter (Flutter's canvas, like drawing on a Python
// turtle or a matplotlib axes), so no charting package is needed.

import 'dart:math';

import 'package:flutter/material.dart';

import '../courses/course_progress.dart';
import '../data/models.dart';
import 'core_screens.dart';
import 'course_look.dart';

/// The points of the graph, worked out from the course's learned words.
class ProgressSeries {
  ProgressSeries({
    required this.progress,
    required List<DateTime> learnedTimes,
  }) {
    final p = progress;
    final course = p.course;
    final created = course.createdAt.toLocal();
    start = _day(
      [created, ?course.baseDate].reduce((a, b) => a.isBefore(b) ? a : b),
    );
    final today = p.today;
    final projected = p.projectedFinish;
    final ends = [
      DateTime(today.year, today.month, today.day + 7),
      ?course.endDate,
      ?projected,
    ];
    var last = ends.reduce((a, b) => a.isAfter(b) ? a : b);
    // A very slow pace would stretch the graph for years; keep it readable.
    if (daysBetween(start, last) > 366) {
      last = DateTime(start.year, start.month, start.day + 366);
    }
    end = last;

    // Words learned by the end of each day, from the start to today.
    final perDay = List.filled(max(1, daysBetween(start, today) + 1), 0);
    for (final time in learnedTimes) {
      final index = daysBetween(start, time.toLocal());
      if (index < 0) {
        perDay[0]++;
      } else if (index < perDay.length) {
        perDay[index]++;
      }
    }
    var sum = 0;
    actual = [
      for (final (i, n) in perDay.indexed) Point(i.toDouble(), (sum += n).toDouble()),
    ];
  }

  final CourseProgress progress;

  /// The first and last days on the graph.
  late final DateTime start;
  late final DateTime end;

  /// (day number, words learned) from the start to today.
  late final List<Point<double>> actual;

  int get days => daysBetween(start, end);

  /// The goal line: from where progress was measured from, at the daily
  /// goal, until it reaches every word. Empty without a goal.
  List<Point<double>> get goal {
    final p = progress;
    final daily = p.dailyGoal;
    final base = p.course.baseDate;
    if (daily == null || daily <= 0 || base == null || p.total == 0) {
      return const [];
    }
    final from = daysBetween(start, base).toDouble();
    final startWords = p.course.baseLearned.toDouble();
    final toGo = max(0, p.total - startWords);
    final until = min(days.toDouble(), from + toGo / daily);
    return [
      // The line passes the day before the base at its starting count, so
      // the base day itself shows a full day's goal.
      Point(from - 1, startWords),
      Point(until, min(p.total.toDouble(), startWords + (until - from + 1) * daily)),
    ];
  }

  /// Where your actual pace is heading: from today to the finish. Empty if
  /// you haven't started, or have finished.
  List<Point<double>> get projected {
    final p = progress;
    final finish = p.projectedFinish;
    if (finish == null || actual.isEmpty) return const [];
    final today = actual.last;
    final x = min(days.toDouble(), daysBetween(start, finish).toDouble());
    final y = min(p.total.toDouble(), today.y + p.actualPace * (x - today.x));
    return [today, Point(x, y)];
  }

  static DateTime _day(DateTime t) => DateTime(t.year, t.month, t.day);
}

class ProgressScreen extends StatefulWidget {
  const ProgressScreen({super.key, required this.screens, required this.course});

  final CoreScreens screens;
  final Course course;

  @override
  State<ProgressScreen> createState() => _ProgressScreenState();
}

class _ProgressScreenState extends State<ProgressScreen> {
  late final Future<(CourseSummary, ProgressSeries)> _data = _load();

  Future<(CourseSummary, ProgressSeries)> _load() async {
    final screens = widget.screens;
    final course = await screens.courses.course(widget.course.id) ??
        widget.course;
    final summary = await summarise(screens, course);
    final times = await screens.courses.learnedTimes(course.id);
    return (
      summary,
      ProgressSeries(progress: summary.progress, learnedTimes: times),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Progress · ${widget.course.title}')),
      body: FutureBuilder(
        future: _data,
        builder: (context, snapshot) {
          final data = snapshot.data;
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final (summary, series) = data;
          final p = summary.progress;
          final theme = Theme.of(context);
          final color = trackColor(p.track);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                p.track == Track.untracked ? 'No daily goal' : p.track.label,
                style: theme.textTheme.titleLarge?.copyWith(color: color),
              ),
              Text(summary.line),
              for (final line in paceLines(p)) Text(line),
              const SizedBox(height: 16),
              AspectRatio(
                aspectRatio: 1.3,
                child: CustomPaint(
                  painter: _GraphPainter(
                    series: series,
                    actualColor: color,
                    goalColor: theme.colorScheme.outline,
                    textStyle: theme.textTheme.labelSmall!,
                    gridColor: theme.colorScheme.outlineVariant,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _Legend(color: color, label: 'Words learned', dash: false),
              if (series.goal.isNotEmpty)
                _Legend(
                  color: theme.colorScheme.outline,
                  label: 'Your goal',
                  dash: true,
                ),
              if (series.projected.isNotEmpty)
                _Legend(color: color, label: 'At your pace so far', dash: true),
              const SizedBox(height: 12),
              Text(
                'Learned means answered at least once, or marked "I know '
                'this". Changing the pace (⋮ → Pace and decks) starts the '
                'goal afresh from that day.',
                style: theme.textTheme.bodySmall,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.color, required this.label, required this.dash});

  final Color color;
  final String label;
  final bool dash;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 28,
        height: 12,
        child: CustomPaint(painter: _LinePainter(color, dash)),
      ),
      const SizedBox(width: 8),
      Expanded(child: Text(label)),
    ],
  );
}

class _LinePainter extends CustomPainter {
  _LinePainter(this.color, this.dash);

  final Color color;
  final bool dash;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.5;
    final y = size.height / 2;
    if (!dash) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
      return;
    }
    for (var x = 0.0; x < size.width; x += 8) {
      canvas.drawLine(Offset(x, y), Offset(min(x + 4, size.width), y), paint);
    }
  }

  @override
  bool shouldRepaint(_LinePainter old) => false;
}

class _GraphPainter extends CustomPainter {
  _GraphPainter({
    required this.series,
    required this.actualColor,
    required this.goalColor,
    required this.textStyle,
    required this.gridColor,
  });

  final ProgressSeries series;
  final Color actualColor;
  final Color goalColor;
  final TextStyle textStyle;
  final Color gridColor;

  @override
  void paint(Canvas canvas, Size size) {
    const left = 36.0;
    const bottom = 22.0;
    final width = size.width - left - 8;
    final height = size.height - bottom - 8;
    final maxX = max(1, series.days).toDouble();
    final maxY = max(1, series.progress.total).toDouble();
    Offset at(Point<double> p) => Offset(
      left + (p.x.clamp(-1, maxX) / maxX) * width,
      8 + height - (p.y.clamp(0, maxY) / maxY) * height,
    );

    // Axes, and grid lines at quarters of the total.
    final grid = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    for (var i = 0; i <= 4; i++) {
      final words = (maxY * i / 4).round();
      final y = 8 + height - height * i / 4;
      canvas.drawLine(Offset(left, y), Offset(left + width, y), grid);
      _label(canvas, '$words', Offset(0, y - 6));
    }
    // Start, today and end dates along the bottom.
    final todayX = daysBetween(series.start, series.progress.today).toDouble();
    for (final (x, day) in [
      (0.0, series.start),
      (todayX, series.progress.today),
      (maxX, series.end),
    ]) {
      final offset = at(Point(x, 0));
      canvas.drawLine(offset, offset.translate(0, 4), grid);
      _label(
        canvas,
        x == todayX && x != 0 && x != maxX ? 'Today' : _date(day),
        Offset(
          (offset.dx - 18).clamp(0, size.width - 40),
          8 + height + 6,
        ),
      );
    }

    _drawDashed(canvas, [for (final p in series.goal) at(p)], goalColor, 6);
    _drawDashed(
      canvas,
      [for (final p in series.projected) at(p)],
      actualColor.withValues(alpha: 0.7),
      3,
    );
    final actual = Paint()
      ..color = actualColor
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    final path = Path();
    for (final (i, p) in series.actual.indexed) {
      final o = at(p);
      i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
    }
    canvas.drawPath(path, actual);
  }

  void _drawDashed(Canvas canvas, List<Offset> points, Color color, double dash) {
    if (points.length < 2) return;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    for (var i = 0; i < points.length - 1; i++) {
      final a = points[i];
      final b = points[i + 1];
      final length = (b - a).distance;
      if (length == 0) continue;
      final step = (b - a) / length;
      for (var d = 0.0; d < length; d += dash * 2) {
        canvas.drawLine(a + step * d, a + step * min(d + dash, length), paint);
      }
    }
  }

  void _label(Canvas canvas, String text, Offset at) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: textStyle),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, at);
  }

  static String _date(DateTime d) => '${d.day}/${d.month}';

  @override
  bool shouldRepaint(_GraphPainter old) => old.series != series;
}

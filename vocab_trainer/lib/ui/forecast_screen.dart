// "Week ahead": how many reviews are due on each of the next seven days in one
// language, as a bar chart drawn with plain widgets (no chart package needed
// for this). Each bar is its own small widget (_Bar), so it can later be
// swapped for an animated one without touching the rest.

import 'package:flutter/material.dart';

import '../scheduling/workload.dart';
import 'workload_warning.dart';

class ForecastScreen extends StatelessWidget {
  const ForecastScreen({
    super.key,
    required this.guard,
    required this.language,
    required this.name,
  });

  final WorkloadGuard guard;

  /// The base language to chart (the home screen's), e.g. `fr`.
  final String language;

  /// Its display name, e.g. "French".
  final String name;

  static const _days = 7;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Week ahead · $name')),
      body: FutureBuilder<WorkloadForecast>(
        future: guard.forecast(language: language, days: _days),
        builder: (context, snapshot) {
          final forecast = snapshot.data;
          if (forecast == null) {
            return const Center(child: CircularProgressIndicator());
          }
          return _Chart(
            perDay: forecast.perDay,
            threshold: guard.threshold,
            now: guard.now(),
            languageName: name,
          );
        },
      ),
    );
  }
}

class _Chart extends StatelessWidget {
  const _Chart({
    required this.perDay,
    required this.threshold,
    required this.now,
    required this.languageName,
  });

  final List<int> perDay;
  final int threshold;
  final DateTime now;
  final String languageName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The longest bar fills the width. The threshold counts too, so on a
    // quiet week the bars stay short, showing how far below it you are.
    final scale = [...perDay, threshold].reduce((a, b) => a > b ? a : b);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          'Reviews due each day in your $languageName decks (decks left out '
          'of Review don\'t count). Today includes anything overdue. Days at '
          'or above your warning threshold ($threshold) are red.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 16),
        for (var day = 0; day < perDay.length; day++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                SizedBox(width: 72, child: Text(dayLabel(day, now))),
                Expanded(
                  child: _Bar(
                    fraction: scale == 0 ? 0 : perDay[day] / scale,
                    busy: perDay[day] >= threshold,
                  ),
                ),
                SizedBox(
                  width: 36,
                  child: Text('${perDay[day]}', textAlign: TextAlign.end),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One bar: [fraction] of the available width, red when [busy].
class _Bar extends StatelessWidget {
  const _Bar({required this.fraction, required this.busy});

  final double fraction;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // LayoutBuilder says how wide the space is, so the bar can be drawn as
    // a fraction of it.
    return LayoutBuilder(
      builder: (context, box) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          height: 20,
          width: box.maxWidth * fraction,
          decoration: BoxDecoration(
            color: busy ? colors.error : colors.primary,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      ),
    );
  }
}

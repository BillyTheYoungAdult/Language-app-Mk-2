// The workload warning shown before learning more cards when lots of reviews
// are already coming up. The rules are in CLAUDE.md (step 5b); the forecast
// itself is in lib/scheduling/workload.dart.

import 'package:flutter/material.dart';

import '../data/card_store.dart';
import '../data/settings.dart';
import '../scheduling/workload.dart';

enum _Choice { fine, later, never }

class WorkloadGuard {
  WorkloadGuard({
    required this._store,
    required this._settings,
    this._clock = DateTime.now,
  });

  final CardStore _store;
  final Settings _settings;
  final DateTime Function() _clock;

  /// How many days the forecast covers: today plus the next three.
  static const days = 4;

  /// Reviews due on each of the next [days] days in [language] (a base
  /// language such as `fr`), starting with today. Decks left out of Review
  /// don't count. Also used by the week-ahead chart.
  Future<WorkloadForecast> forecast({
    required String language,
    int days = WorkloadGuard.days,
  }) async {
    final now = _clock();
    final today = startOfDay(now);
    // Midnight after the last forecast day. Built from the date (not by
    // adding hours) so clock changes can't shift it.
    final until = DateTime(today.year, today.month, today.day + days);
    return WorkloadForecast.fromDueTimes(
        await _store.dueTimesBefore(until, language: language), now,
        days: days);
  }

  /// The warning to show before learning more [language], or null if
  /// there's nothing to warn about (or the warning is switched off).
  Future<String?> pendingWarning({required String language}) async {
    if (!_settings.workloadWarning) return null;
    return (await forecast(language: language))
        .warningMessage(_settings.warningThreshold);
  }

  /// The threshold, for the chart to mark busy days.
  int get threshold => _settings.warningThreshold;

  DateTime now() => _clock();

  /// Shows the warning if it applies to learning more [language]. Returns
  /// true to go ahead with learning (including when there was nothing to
  /// warn about), false to hold off.
  Future<bool> confirm(BuildContext context, {required String language}) async {
    final message = await pendingWarning(language: language);
    if (message == null) return true;
    if (!context.mounted) return false;
    final choice = await showDialog<_Choice>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Lots of reviews coming up'),
        content: Text(message),
        // Three long labels don't fit side by side on a small screen, so
        // they stack.
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Choice.fine),
            child: const Text('Yes, I\'m fine with that'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Choice.later),
            child: const Text('On second thought, I\'ll learn some more later'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(_Choice.never),
            child: const Text('Please don\'t show me this again'),
          ),
        ],
      ),
    );
    switch (choice) {
      case _Choice.fine:
        return true;
      case _Choice.never:
        await _settings.setWorkloadWarning(false);
        return true;
      case _Choice.later:
      case null: // Dismissed by tapping outside the message.
        return false;
    }
  }
}

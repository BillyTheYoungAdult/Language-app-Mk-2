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

  /// The warning to show right now, or null if there's nothing to warn about
  /// (or the warning is switched off).
  Future<String?> pendingWarning() async {
    if (!_settings.workloadWarning) return null;
    final now = _clock();
    final today = startOfDay(now);
    // Midnight after the last forecast day. Built from the date (not by
    // adding 96 hours) so clock changes can't shift it.
    final until = DateTime(today.year, today.month, today.day + days);
    final forecast = WorkloadForecast.fromDueTimes(
        await _store.dueTimesBefore(until), now,
        days: days);
    return forecast.warningMessage(_settings.warningThreshold);
  }

  /// Shows the warning if it applies. Returns true to go ahead with learning
  /// (including when there was nothing to warn about), false to hold off.
  Future<bool> confirm(BuildContext context) async {
    final message = await pendingWarning();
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

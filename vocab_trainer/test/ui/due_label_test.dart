// Tests the "when is it due" labels in the deck list.

import 'package:flutter_test/flutter_test.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/ui/due_label.dart';

void main() {
  final now = DateTime.utc(2026, 10, 1, 12);

  String label(Duration dueIn) => describeDue(
      CardSchedule(
        state: 2,
        step: null,
        stability: 3,
        difficulty: 5,
        due: now.add(dueIn),
        lastReview: now,
      ),
      now);

  test('labels', () {
    expect(describeDue(null, now), 'new');
    expect(label(-const Duration(minutes: 5)), 'due now');
    expect(label(const Duration(seconds: 30)), 'in 30 s');
    expect(label(const Duration(minutes: 10)), 'in 10 min');
    expect(label(const Duration(hours: 5)), 'in 5 h');
    expect(label(const Duration(days: 1)), 'in 1 day');
    expect(label(const Duration(days: 3, hours: 2)), 'in 3 days');
  });
}

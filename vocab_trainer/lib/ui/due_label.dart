// Short human descriptions of when a card is due, for the deck list.

import '../data/models.dart';

/// "new", "due now", "in 30 s", "in 10 min", "in 5 h", "in 3 days".
String describeDue(CardSchedule? schedule, DateTime now) {
  if (schedule == null) return 'new';
  final wait = schedule.due.difference(now);
  if (wait <= Duration.zero) return 'due now';
  if (wait < const Duration(minutes: 1)) return 'in ${wait.inSeconds} s';
  if (wait < const Duration(hours: 1)) return 'in ${wait.inMinutes} min';
  if (wait < const Duration(days: 1)) return 'in ${wait.inHours} h';
  final days = wait.inDays;
  return 'in $days day${days == 1 ? '' : 's'}';
}

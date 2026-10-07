// A course's daily goal and end date, as form fields (Make a course, Import
// a course, Pace and decks).

import 'package:flutter/material.dart';

import 'course_look.dart';

/// The daily goal typed in ("10", "6.5"), or null if blank or not a number
/// above 0.
double? parseGoal(String text) {
  final value = double.tryParse(text.trim().replaceAll(',', '.'));
  return value == null || value <= 0 ? null : value;
}

class PaceFields extends StatelessWidget {
  const PaceFields({
    super.key,
    required this.goal,
    required this.endDate,
    required this.onEndDate,
  });

  /// Holds the daily goal's text.
  final TextEditingController goal;
  final DateTime? endDate;
  final ValueChanged<DateTime?> onEndDate;

  Future<void> _pick(BuildContext context) async {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = await showDatePicker(
      context: context,
      initialDate: endDate ?? today.add(const Duration(days: 30)),
      firstDate: today,
      lastDate: today.add(const Duration(days: 365 * 5)),
      helpText: 'Finish by',
    );
    if (picked != null) onEndDate(picked);
  }

  @override
  Widget build(BuildContext context) {
    final end = endDate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: goal,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Daily goal: new words a day',
            helperText: 'For tracking your progress. Blank: not tracked.',
            helperMaxLines: 2,
          ),
        ),
        const SizedBox(height: 8),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Finish by'),
          subtitle: Text(end == null ? 'No end date' : shortDate(end)),
          onTap: () => _pick(context),
          trailing: end == null
              ? const Icon(Icons.calendar_today)
              : IconButton(
                  tooltip: 'No end date',
                  icon: const Icon(Icons.clear),
                  onPressed: () => onEndDate(null),
                ),
        ),
      ],
    );
  }
}

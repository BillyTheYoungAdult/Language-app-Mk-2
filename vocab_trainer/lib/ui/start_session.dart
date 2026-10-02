// Starting a Learn or Review session, shared by the home and deck screens.

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../scheduling/study_queues.dart';
import 'workload_warning.dart';

/// Builds the session screen for a plan and its first batch of cards.
/// Passed down from main.dart, so these screens don't need to know about the
/// audio handler.
typedef SessionBuilder = Widget Function(
    SessionPlan plan, List<VocabCard> cards);

/// Checks the workload warning (Learn only), fetches the first batch and
/// opens the session. Does nothing if there are no cards or you hold off.
Future<void> startSession(
  BuildContext context, {
  required SessionPlan plan,
  required StudyQueues queues,
  required WorkloadGuard guard,
  required SessionBuilder buildSession,
}) async {
  if (plan.kind == SessionKind.learn && !await guard.confirm(context)) return;
  final cards = await queues.batchFor(plan);
  if (cards.isEmpty || !context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => buildSession(plan, cards),
  ));
}

// Starting a Learn or Review session, shared by the home and deck screens.

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/settings.dart';
import '../scheduling/study_queues.dart';
import 'workload_warning.dart';

/// Builds the session screen for a plan and its first batch of cards.
/// Passed down from main.dart, so these screens don't need to know about the
/// audio handler.
typedef SessionBuilder = Widget Function(
    SessionPlan plan, List<VocabCard> cards);

/// Shows the buttons intro (first two sessions), checks the workload warning
/// (Learn only), offers continuous mode (3rd Review in a row), fetches the
/// first batch and opens the session. Does nothing if there are no cards or
/// you hold off.
Future<void> startSession(
  BuildContext context, {
  required SessionPlan plan,
  required StudyQueues queues,
  required WorkloadGuard guard,
  required Settings settings,
  required WidgetBuilder buildButtons,
  required SessionBuilder buildSession,
}) async {
  if (settings.showButtonsIntro) {
    await _showButtonsIntro(context, buildButtons);
    if (!context.mounted) return;
  }
  if (plan.kind == SessionKind.learn &&
      !await guard.confirm(context, language: plan.language!)) {
    return;
  }
  if (settings.noteSessionStart(isReviewAll: plan.isReviewAll) &&
      context.mounted) {
    await offerContinuousMode(context, settings);
  }
  final cards = await queues.batchFor(plan);
  if (cards.isEmpty || !context.mounted) return;
  await settings.recordSessionStart();
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute<void>(
    builder: (_) => buildSession(plan, cards),
  ));
}

/// On the 3rd Review in a row: offer continuous mode. "Yes" turns it on, so
/// the session about to start already takes everything due. "No thanks"
/// means no more asking until the app is next opened.
Future<void> offerContinuousMode(
    BuildContext context, Settings settings) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Try continuous mode?'),
      content: const Text(
          'That\'s three Review sessions in a row. In continuous mode, '
          'Review plays everything that\'s due in one go, until it\'s done or '
          'you stop (your progress is saved after every card). You can turn '
          'it off again in Settings.'),
      actionsOverflowDirection: VerticalDirection.down,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('No thanks'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Yes, turn it on'),
        ),
      ],
    ),
  );
  if (yes == true) {
    await settings.setContinuousReview(true);
  } else {
    settings.declineContinuousOffer();
  }
}

/// Before the first two sessions: explain the default buttons and offer
/// Customise buttons. Afterwards, the session goes ahead either way.
Future<void> _showButtonsIntro(
    BuildContext context, WidgetBuilder buildButtons) async {
  final customise = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Your hands-free buttons'),
      content: const Text(
          'During a session:\n'
          '• Play/pause button: pause, continue, and hear the answer again\n'
          '• Volume up: correct\n'
          '• Volume down: wrong\n\n'
          'If your headphones have different buttons, or these don\'t work '
          'with them, you can choose your own in Settings → Customise '
          'buttons.'),
      actionsOverflowDirection: VerticalDirection.down,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Use these for now'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Customise buttons first'),
        ),
      ],
    ),
  );
  if (customise == true && context.mounted) {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: buildButtons));
  }
}

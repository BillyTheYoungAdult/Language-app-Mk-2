// The settings screen. Every change is saved straight away.

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/settings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.buildButtons,
  });

  final Settings settings;

  /// Builds the Customise buttons screen (it needs the audio handler, which
  /// this screen doesn't).
  final WidgetBuilder buildButtons;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      // Redraw whenever a setting changes (Settings is a ChangeNotifier).
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => ListView(
          children: [
            const _Heading('Buttons'),
            ListTile(
              title: const Text('Customise buttons'),
              subtitle: const Text(
                  'Choose which headphone or phone button does what.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: buildButtons)),
            ),
            const _Heading('Sessions'),
            _SliderTile(
              title: 'Cards per session',
              valueLabel: '${settings.cardsPerSession}',
              value: settings.cardsPerSession,
              min: 1,
              max: 50,
              onChanged: settings.setCardsPerSession,
            ),
            SwitchListTile(
              title: const Text('Continuous review'),
              subtitle: const Text(
                  'Review plays everything that\'s due in one go, until it\'s '
                  'done or you stop. Off: a session\'s worth at a time.'),
              value: settings.continuousReview,
              onChanged: settings.setContinuousReview,
            ),
            ListTile(
              title: const Text('Review order'),
              subtitle: const Text('Which due cards come first'),
              trailing: DropdownButton<ReviewOrder>(
                value: settings.reviewOrder,
                onChanged: (order) {
                  if (order != null) settings.setReviewOrder(order);
                },
                items: [
                  for (final order in ReviewOrder.values)
                    DropdownMenuItem(value: order, child: Text(order.label)),
                ],
              ),
            ),
            SwitchListTile(
              title: const Text('Auto-play the answer'),
              subtitle: const Text(
                  'After "your turn", play the answer automatically. Off: '
                  'wait for play.'),
              value: settings.autoPlay,
              onChanged: settings.setAutoPlay,
            ),
            SwitchListTile(
              title: const Text('Grade at any time'),
              subtitle: const Text(
                  'Let Correct and Wrong count at any point in a card, from '
                  'the screen or your headphones. Off: grades only count once '
                  'the answer has played, so stray presses can\'t grade a '
                  'card.'),
              value: settings.gradeAnytime,
              onChanged: settings.setGradeAnytime,
            ),
            _SliderTile(
              title: 'Countdown',
              valueLabel: '${settings.countdownSeconds} s',
              value: settings.countdownSeconds,
              min: 1,
              max: 10,
              enabled: settings.autoPlay,
              onChanged: settings.setCountdownSeconds,
            ),
            const _Heading('Workload warning'),
            SwitchListTile(
              title: const Text('Warn before learning more'),
              subtitle: const Text(
                  'When lots of reviews are coming up in the next few days.'),
              value: settings.workloadWarning,
              onChanged: settings.setWorkloadWarning,
            ),
            _SliderTile(
              title: 'Warn at',
              valueLabel: '${settings.warningThreshold} reviews a day',
              value: settings.warningThreshold,
              min: 5,
              max: 200,
              step: 5,
              enabled: settings.workloadWarning,
              onChanged: settings.setWarningThreshold,
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text,
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );
}

/// A setting with a whole-number slider underneath its title.
class _SliderTile extends StatelessWidget {
  const _SliderTile({
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    this.step = 1,
    this.enabled = true,
  });

  final String title;
  final String valueLabel;
  final int value;
  final int min;
  final int max;
  final int step;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      enabled: enabled,
      title: Text(title),
      trailing: Text(valueLabel),
      subtitle: Slider(
        // clamp keeps a saved value outside the slider's range from crashing
        // it.
        value: value.clamp(min, max).toDouble(),
        min: min.toDouble(),
        max: max.toDouble(),
        // One stop per step.
        divisions: (max - min) ~/ step,
        label: valueLabel,
        onChanged: enabled ? (v) => onChanged(v.round()) : null,
      ),
    );
  }
}

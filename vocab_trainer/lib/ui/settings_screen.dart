// The settings screen. Every change is saved straight away. Add-ons can add
// a section of their own at the end (the AI app's "AI features").

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';
import '../data/models.dart';
import '../data/settings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({
    super.key,
    required this.settings,
    required this.buildButtons,
    this.addOns = const [],
  });

  final Settings settings;

  /// Builds the Customise buttons screen (it needs the audio handler, which
  /// this screen doesn't).
  final WidgetBuilder buildButtons;

  /// Add-ons whose settings sections are shown at the end.
  final List<AddOn> addOns;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      // Redraw whenever a setting changes (Settings is a ChangeNotifier).
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => ListView(
          children: [
            const SettingsHeading('Buttons'),
            ListTile(
              title: const Text('Customise buttons'),
              subtitle: const Text(
                  'Choose which headphone or phone button does what.'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: buildButtons)),
            ),
            const SettingsHeading('Sessions'),
            SettingsSlider(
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
            SettingsDropdown<ReviewOrder>(
              title: 'Review order',
              description: 'Which due cards come first.',
              value: settings.reviewOrder,
              options: {for (final o in ReviewOrder.values) o: o.label},
              onChanged: settings.setReviewOrder,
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
            SettingsSlider(
              title: 'Countdown',
              valueLabel: '${settings.countdownSeconds} s',
              value: settings.countdownSeconds,
              min: 1,
              max: 10,
              enabled: settings.autoPlay,
              onChanged: settings.setCountdownSeconds,
            ),
            const SettingsHeading('Workload warning'),
            SwitchListTile(
              title: const Text('Warn before learning more'),
              subtitle: const Text(
                  'When lots of reviews are coming up in the next few days.'),
              value: settings.workloadWarning,
              onChanged: settings.setWorkloadWarning,
            ),
            SettingsSlider(
              title: 'Warn at',
              valueLabel: '${settings.warningThreshold} reviews a day',
              value: settings.warningThreshold,
              min: 5,
              max: 200,
              step: 5,
              enabled: settings.workloadWarning,
              onChanged: settings.setWarningThreshold,
            ),
            for (final addOn in addOns) ?addOn.buildSettings(context),
          ],
        ),
      ),
    );
  }
}

/// A section heading in Settings, e.g. "Sessions".
class SettingsHeading extends StatelessWidget {
  const SettingsHeading(this.text, {super.key});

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

/// A setting chosen from a list, with the list on its own full-width line
/// under the title. (Squeezed in at the end of the title's line, a long
/// choice such as "Chinese (Mandarin, Simplified)" doesn't fit on a small
/// phone with large text, and the screen fails to draw.)
class SettingsDropdown<T> extends StatelessWidget {
  const SettingsDropdown({
    super.key,
    required this.title,
    this.description,
    required this.value,
    required this.options,
    required this.onChanged,
    this.enabled = true,
  });

  final String title;
  final String? description;

  /// The current choice; null shows nothing chosen.
  final T? value;

  /// Each choice and its label, in the order shown.
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      enabled: enabled,
      title: Text(title),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (description != null) Text(description!),
          DropdownButton<T>(
            isExpanded: true, // As wide as the screen allows, no wider.
            value: value,
            onChanged: enabled
                ? (choice) {
                    if (choice != null) onChanged(choice);
                  }
                : null,
            items: [
              for (final MapEntry(key: choice, value: label)
                  in options.entries)
                DropdownMenuItem(
                  value: choice,
                  // Cut short with "…" rather than overflow.
                  child: Text(label, overflow: TextOverflow.ellipsis),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A setting with a whole-number slider underneath its title.
class SettingsSlider extends StatelessWidget {
  const SettingsSlider({
    super.key,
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

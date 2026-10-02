// The settings screen. Every change is saved straight away.

import 'package:flutter/material.dart';

import '../data/settings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.settings});

  final Settings settings;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      // Redraw whenever a setting changes (Settings is a ChangeNotifier).
      body: ListenableBuilder(
        listenable: settings,
        builder: (context, _) => ListView(
          children: [
            SwitchListTile(
              title: const Text('Auto-play the answer'),
              subtitle: const Text(
                  'After "your turn", play the answer automatically. Off: '
                  'wait for play.'),
              value: settings.autoPlay,
              onChanged: settings.setAutoPlay,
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
            _SliderTile(
              title: 'New cards per day',
              valueLabel: '${settings.newCardsPerDay} per deck',
              value: settings.newCardsPerDay,
              min: 0,
              max: 50,
              onChanged: settings.setNewCardsPerDay,
            ),
          ],
        ),
      ),
    );
  }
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
    this.enabled = true,
  });

  final String title;
  final String valueLabel;
  final int value;
  final int min;
  final int max;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      enabled: enabled,
      title: Text(title),
      trailing: Text(valueLabel),
      subtitle: Slider(
        value: value.toDouble(),
        min: min.toDouble(),
        max: max.toDouble(),
        // One stop per whole number.
        divisions: max - min,
        label: valueLabel,
        onChanged: enabled ? (v) => onChanged(v.round()) : null,
      ),
    );
  }
}

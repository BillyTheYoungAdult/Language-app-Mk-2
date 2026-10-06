// The "AI features" section at the end of Settings (the AI app only).

import 'package:flutter/material.dart';

import '../data/languages.dart';
import '../ui/settings_screen.dart';
import 'ai_keys.dart';
import 'ai_settings.dart';
import 'microphone.dart';

class AiSettingsSection extends StatelessWidget {
  const AiSettingsSection({
    super.key,
    required this.settings,
    required this.mic,
  });

  final AiSettings settings;
  final Microphone mic;

  /// Turning grading on: the first time, explains how it works (and lets you
  /// back out); then asks for the microphone.
  Future<void> _setGrading(BuildContext context, bool on) async {
    if (on && !settings.gradingExplained) {
      final goAhead = await _explain(context, firstTime: true);
      if (goAhead != true || !context.mounted) return;
      await settings.markGradingExplained();
    }
    if (on && !await mic.requestPermission()) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Grading needs the microphone. If no question appeared, '
            'allow it in Android\'s settings for this app.',
          ),
        ),
      );
      return;
    }
    await settings.setGrading(on);
  }

  /// "How pronunciation grading works". The first time grading is turned
  /// on ([firstTime]) it offers "Turn it on" / "Not now" and returns which;
  /// from the ⓘ button it just closes.
  Future<bool?> _explain(BuildContext context, {required bool firstTime}) {
    final silence = '${settings.silenceMs / 1000}';
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('How pronunciation grading works'),
        content: SingleChildScrollView(
          child: Text(
            '1. Listening. During your turn, the app records you through '
            'the phone\'s microphone. It only listens then, never for more '
            'than 15 seconds, and doesn\'t keep the recordings.\n\n'
            '2. Knowing you\'ve finished. Either when you\'ve been quiet '
            'for a moment (the "Silence before grading" setting, now '
            '$silence s), or when you press Done speaking: you choose which '
            'below.\n\n'
            '3. Scoring. The recording and the card\'s answer are sent to '
            'Microsoft\'s Azure speech service, which scores how closely '
            'what you said matches the answer, from 0 to 100. A different '
            'word scores low; the right word with an accent can still '
            'score well.\n\n'
            '4. Grading. A score of ${settings.passMark} or more (the pass '
            'mark, which you can change) counts as correct; anything lower '
            'counts as wrong.\n\n'
            '5. You have the last word. The answer still plays as usual. '
            'If you disagree with the score, press your own Correct or '
            'Wrong as the answer ends: yours counts instead.\n\n'
            'It needs an internet connection and the card\'s text, which '
            'AI-made decks have. When it can\'t grade a card, it says so and '
            'leaves it to your buttons.',
          ),
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: firstTime
            ? [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Not now'),
                ),
                TextButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Turn it on'),
                ),
              ]
            : [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Got it'),
                ),
              ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final grading = settings.grading;
        final bySilence = settings.finishMode == FinishMode.silence;
        String keyState(bool present) =>
            present ? 'Key added' : 'No key yet: add it to ai_keys.json';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SettingsHeading('AI features'),
            ListTile(
              title: const Text('Claude (writes word lists)'),
              subtitle: Text(keyState(anthropicApiKey.isNotEmpty)),
            ),
            ListTile(
              title: const Text('Azure (speech)'),
              subtitle: Text(
                keyState(
                  azureSpeechKey.isNotEmpty && azureSpeechRegion.isNotEmpty,
                ),
              ),
            ),
            SettingsDropdown<String>(
              title: 'Your language',
              description: 'AI lists\' prompts are written and spoken in it.',
              value: commonLanguages.any((o) => o.code == settings.yourLanguage)
                  ? settings.yourLanguage
                  : null,
              options: {for (final o in commonLanguages) o.code: o.name},
              onChanged: settings.setYourLanguage,
            ),
            SwitchListTile(
              // The ⓘ before the title explains how grading works.
              secondary: IconButton(
                icon: const Icon(Icons.info_outline),
                tooltip: 'How pronunciation grading works',
                onPressed: () => _explain(context, firstTime: false),
              ),
              title: const Text('Grade my pronunciation'),
              subtitle: const Text(
                'During your turn, the app listens and scores how you said '
                'the answer. Your own buttons still work, and win. Tap ⓘ for '
                'how it works.',
              ),
              value: grading,
              onChanged: (on) => _setGrading(context, on),
            ),
            SettingsDropdown<FinishMode>(
              enabled: grading,
              title: 'When you\'ve finished answering',
              description: bySilence
                  ? 'Grades you after a pause.'
                  : 'Press Done speaking (on screen, or a button set in '
                        'Customise buttons).',
              value: settings.finishMode,
              options: {for (final m in FinishMode.values) m: m.label},
              onChanged: settings.setFinishMode,
            ),
            SettingsSlider(
              title: 'Silence before grading',
              valueLabel: '${settings.silenceMs / 1000} s',
              value: settings.silenceMs,
              min: 500,
              max: 3000,
              step: 250,
              enabled: grading && bySilence,
              onChanged: settings.setSilenceMs,
            ),
            SettingsSlider(
              title: 'Pass mark',
              valueLabel: '${settings.passMark} / 100',
              value: settings.passMark,
              min: 30,
              max: 95,
              step: 5,
              enabled: grading,
              onChanged: settings.setPassMark,
            ),
          ],
        );
      },
    );
  }
}

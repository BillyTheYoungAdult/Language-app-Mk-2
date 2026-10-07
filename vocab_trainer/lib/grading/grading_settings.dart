// Pronunciation grading's settings. They live in the settings table like
// the rest; their keys start `ai_` because grading began in the AI app, and
// keeping the names keeps what you'd already chosen.

import 'package:flutter/foundation.dart';

import '../data/card_store.dart';

/// How the pronunciation grader knows you've finished answering.
enum FinishMode {
  silence('Wait for silence'),
  button('Press a button');

  const FinishMode(this.label);

  final String label;
}

class GradingSettings extends ChangeNotifier {
  GradingSettings._(this._store);

  final CardStore _store;

  static const _gradingKey = 'ai_grading';
  static const _finishModeKey = 'ai_finish_mode';
  static const _silenceKey = 'ai_silence_ms';
  static const _passMarkKey = 'ai_pass_mark';
  static const _explainedKey = 'ai_grading_explained';

  static Future<GradingSettings> load(CardStore store) async {
    final s = GradingSettings._(store);
    Future<int?> readInt(String key) async =>
        int.tryParse(await store.getSetting(key) ?? '');
    s._grading = (await store.getSetting(_gradingKey)) == 'true';
    final mode = await store.getSetting(_finishModeKey);
    s._finishMode =
        FinishMode.values.where((m) => m.name == mode).firstOrNull ??
        FinishMode.silence;
    s._silenceMs = await readInt(_silenceKey) ?? defaultSilenceMs;
    s._passMark = await readInt(_passMarkKey) ?? 60;
    s._gradingExplained = (await store.getSetting(_explainedKey)) == 'true';
    return s;
  }

  bool _grading = false;
  FinishMode _finishMode = FinishMode.silence;
  int _silenceMs = defaultSilenceMs;
  int _passMark = 60;
  bool _gradingExplained = false;

  /// Whether "How pronunciation grading works" has been shown and accepted
  /// (it pops up the first time grading is turned on).
  bool get gradingExplained => _gradingExplained;

  /// Whether sessions listen to your answers and grade your pronunciation.
  bool get grading => _grading;

  /// How the grader knows you've finished answering.
  FinishMode get finishMode => _finishMode;

  /// With [FinishMode.silence]: how long a pause counts as finished, in
  /// milliseconds (500 to 10,000).
  int get silenceMs => _silenceMs;

  /// 3 seconds: long enough to think mid-answer without being cut off.
  static const defaultSilenceMs = 3000;

  /// Pronunciation scores (0–100) from this up count as correct.
  int get passMark => _passMark;

  Future<void> setGrading(bool value) =>
      _save(_gradingKey, value, () => _grading = value);

  Future<void> setFinishMode(FinishMode value) =>
      _save(_finishModeKey, value.name, () => _finishMode = value);

  Future<void> setSilenceMs(int value) =>
      _save(_silenceKey, value, () => _silenceMs = value);

  Future<void> setPassMark(int value) =>
      _save(_passMarkKey, value, () => _passMark = value);

  Future<void> markGradingExplained() =>
      _save(_explainedKey, true, () => _gradingExplained = true);

  Future<void> _save(String key, Object value, void Function() apply) async {
    apply();
    notifyListeners();
    await _store.setSetting(key, '$value');
  }
}

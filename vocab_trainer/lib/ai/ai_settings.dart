// The AI features' own settings. They live in the same settings table as the
// core app's (keys starting `ai_`), but the core app never reads them, so the
// plain app has no trace of them.

import 'package:flutter/foundation.dart';

import '../data/card_store.dart';

/// How the pronunciation grader knows you've finished answering.
enum FinishMode {
  silence('Wait for silence'),
  button('Press a button');

  const FinishMode(this.label);

  final String label;
}

class AiSettings extends ChangeNotifier {
  AiSettings._(this._store);

  final CardStore _store;

  static const _yourLanguageKey = 'ai_your_language';
  static const _gradingKey = 'ai_grading';
  static const _finishModeKey = 'ai_finish_mode';
  static const _silenceKey = 'ai_silence_ms';
  static const _passMarkKey = 'ai_pass_mark';
  static const _explainedKey = 'ai_grading_explained';

  static Future<AiSettings> load(CardStore store) async {
    final s = AiSettings._(store);
    Future<int?> readInt(String key) async =>
        int.tryParse(await store.getSetting(key) ?? '');
    s._yourLanguage = await store.getSetting(_yourLanguageKey) ?? 'en-GB';
    s._grading = (await store.getSetting(_gradingKey)) == 'true';
    final mode = await store.getSetting(_finishModeKey);
    s._finishMode =
        FinishMode.values.where((m) => m.name == mode).firstOrNull ??
        FinishMode.silence;
    s._silenceMs = await readInt(_silenceKey) ?? 1000;
    s._passMark = await readInt(_passMarkKey) ?? 60;
    s._gradingExplained = (await store.getSetting(_explainedKey)) == 'true';
    return s;
  }

  String _yourLanguage = 'en-GB';
  bool _grading = false;
  FinishMode _finishMode = FinishMode.silence;
  int _silenceMs = 1000;
  int _passMark = 60;
  bool _gradingExplained = false;

  /// Whether "How pronunciation grading works" has been shown and accepted
  /// (it pops up the first time grading is turned on).
  bool get gradingExplained => _gradingExplained;

  /// The language you know (e.g. `en-GB`): AI lists' prompts are written and
  /// spoken in it.
  String get yourLanguage => _yourLanguage;

  /// Whether sessions listen to your answers and grade your pronunciation.
  bool get grading => _grading;

  /// How the grader knows you've finished answering.
  FinishMode get finishMode => _finishMode;

  /// With [FinishMode.silence]: how long a pause counts as finished, in
  /// milliseconds (500 to 3000).
  int get silenceMs => _silenceMs;

  /// Pronunciation scores (0–100) from this up count as correct.
  int get passMark => _passMark;

  Future<void> setYourLanguage(String value) =>
      _save(_yourLanguageKey, value, () => _yourLanguage = value);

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

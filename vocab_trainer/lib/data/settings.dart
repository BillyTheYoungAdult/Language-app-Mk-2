// The user's settings, saved in the database's `settings` table.
//
// Loaded once at startup, then read directly (no waiting) anywhere in the
// app. Changing a setting saves it and notifies listeners, so the settings
// screen redraws.

import 'package:flutter/foundation.dart';

import 'card_store.dart';

/// DEBUG: a low default warning threshold, so the workload warning is easy
/// to trigger while testing. The agreed default is 50. Set this to false
/// before using the app for real. (A threshold you've set yourself in
/// Settings is saved and wins over the default either way.)
const debugLowWarningThreshold = true;

class Settings extends ChangeNotifier {
  Settings._(this._store);

  final CardStore _store;

  static const _autoPlayKey = 'auto_play';
  static const _countdownKey = 'countdown_seconds';
  static const _cardsPerSessionKey = 'cards_per_session';
  static const _warningOnKey = 'workload_warning';
  static const _thresholdKey = 'workload_threshold';
  static const _gradeAnytimeKey = 'grade_anytime';

  static const defaultThreshold = debugLowWarningThreshold ? 5 : 50;

  /// Reads the saved settings, falling back to the defaults from CLAUDE.md.
  static Future<Settings> load(CardStore store) async {
    final s = Settings._(store);
    Future<int?> readInt(String key) async =>
        int.tryParse(await store.getSetting(key) ?? '');
    s._autoPlay = (await store.getSetting(_autoPlayKey)) != 'false';
    s._countdownSeconds = await readInt(_countdownKey) ?? 4;
    s._cardsPerSession = await readInt(_cardsPerSessionKey) ?? 10;
    s._workloadWarning = (await store.getSetting(_warningOnKey)) != 'false';
    s._warningThreshold = await readInt(_thresholdKey) ?? defaultThreshold;
    s._gradeAnytime = (await store.getSetting(_gradeAnytimeKey)) == 'true';
    return s;
  }

  bool _autoPlay = true;
  int _countdownSeconds = 4;
  int _cardsPerSession = 10;
  bool _workloadWarning = true;
  int _warningThreshold = defaultThreshold;
  bool _gradeAnytime = false;

  /// When on, "your turn" counts down and then plays the answer. When off,
  /// it waits for play.
  bool get autoPlay => _autoPlay;

  /// Length of the "your turn" countdown.
  int get countdownSeconds => _countdownSeconds;

  /// How many cards a Learn or Review session takes.
  int get cardsPerSession => _cardsPerSession;

  /// Whether to warn before learning more when lots of reviews are coming.
  bool get workloadWarning => _workloadWarning;

  /// Warn when any of the next few days has this many reviews due, or more.
  int get warningThreshold => _warningThreshold;

  /// When on, a grade counts at any point in a card, from any input. When
  /// off (the default), grades only count once the answer has played to the
  /// end, so stray presses can't grade a card.
  bool get gradeAnytime => _gradeAnytime;

  Future<void> setAutoPlay(bool value) =>
      _save(_autoPlayKey, value, () => _autoPlay = value);

  Future<void> setCountdownSeconds(int value) =>
      _save(_countdownKey, value, () => _countdownSeconds = value);

  Future<void> setCardsPerSession(int value) =>
      _save(_cardsPerSessionKey, value, () => _cardsPerSession = value);

  Future<void> setWorkloadWarning(bool value) =>
      _save(_warningOnKey, value, () => _workloadWarning = value);

  Future<void> setWarningThreshold(int value) =>
      _save(_thresholdKey, value, () => _warningThreshold = value);

  Future<void> setGradeAnytime(bool value) =>
      _save(_gradeAnytimeKey, value, () => _gradeAnytime = value);

  /// Applies a change, redraws listeners, and saves it.
  Future<void> _save(String key, Object value, void Function() apply) async {
    apply();
    notifyListeners();
    await _store.setSetting(key, '$value');
  }
}

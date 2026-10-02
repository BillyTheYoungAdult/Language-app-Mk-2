// The user's settings, saved in the database's `settings` table.
//
// Loaded once at startup, then read directly (no waiting) anywhere in the
// app. Changing a setting saves it and notifies listeners, so the settings
// screen redraws.

import 'package:flutter/foundation.dart';

import 'card_store.dart';

class Settings extends ChangeNotifier {
  Settings._(this._store);

  final CardStore _store;

  static const _autoPlayKey = 'auto_play';
  static const _countdownKey = 'countdown_seconds';
  static const _newPerDayKey = 'new_cards_per_day';

  /// Reads the saved settings, falling back to the defaults from CLAUDE.md.
  static Future<Settings> load(CardStore store) async {
    final settings = Settings._(store);
    settings._autoPlay = (await store.getSetting(_autoPlayKey)) != 'false';
    settings._countdownSeconds =
        int.tryParse(await store.getSetting(_countdownKey) ?? '') ?? 4;
    settings._newCardsPerDay =
        int.tryParse(await store.getSetting(_newPerDayKey) ?? '') ?? 10;
    return settings;
  }

  bool _autoPlay = true;
  int _countdownSeconds = 4;
  int _newCardsPerDay = 10;

  /// When on, "your turn" counts down and then plays the answer. When off,
  /// it waits for play.
  bool get autoPlay => _autoPlay;

  /// Length of the "your turn" countdown.
  int get countdownSeconds => _countdownSeconds;

  /// How many never-seen cards each deck introduces per day.
  int get newCardsPerDay => _newCardsPerDay;

  Future<void> setAutoPlay(bool value) async {
    _autoPlay = value;
    notifyListeners();
    await _store.setSetting(_autoPlayKey, '$value');
  }

  Future<void> setCountdownSeconds(int value) async {
    _countdownSeconds = value;
    notifyListeners();
    await _store.setSetting(_countdownKey, '$value');
  }

  Future<void> setNewCardsPerDay(int value) async {
    _newCardsPerDay = value;
    notifyListeners();
    await _store.setSetting(_newPerDayKey, '$value');
  }
}

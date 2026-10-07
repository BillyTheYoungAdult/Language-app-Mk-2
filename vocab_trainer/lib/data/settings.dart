// The user's settings, saved in the database's `settings` table.
//
// Loaded once at startup, then read directly (no waiting) anywhere in the
// app. Changing a setting saves it and notifies listeners, so the settings
// screen redraws.

import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../controls/button_mapping.dart';
import 'card_store.dart';
import 'models.dart';

/// DEBUG: when true, the default warning threshold drops to 5 so the
/// workload warning is easy to trigger while testing. Off for real use: the
/// agreed default is 50. (A threshold you've set yourself in Settings is
/// saved and wins over the default either way.)
const debugLowWarningThreshold = false;

class Settings extends ChangeNotifier {
  Settings._(this._store);

  final CardStore _store;

  static const _autoPlayKey = 'auto_play';
  static const _countdownKey = 'countdown_seconds';
  static const _cardsPerSessionKey = 'cards_per_session';
  static const _warningOnKey = 'workload_warning';
  static const _thresholdKey = 'workload_threshold';
  static const _gradeAnytimeKey = 'grade_anytime';
  static const _buttonsKey = 'button_mapping';
  static const _onScreenOnlyKey = 'on_screen_only';
  static const _sessionsStartedKey = 'sessions_started';
  static const _buttonsIntroDoneKey = 'buttons_intro_done';
  static const _reviewOrderKey = 'review_order';
  static const _continuousKey = 'continuous_review';
  static const _homeLanguageKey = 'home_language';
  static const _customLanguagesKey = 'custom_languages';
  static const _yourLanguageKey = 'your_language';
  // Where the AI app kept it before it moved here.
  static const _oldYourLanguageKey = 'ai_your_language';
  static const _keepNextDeckReadyKey = 'keep_next_deck_ready';
  static const _notificationsAskedKey = 'notifications_asked';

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
    s._buttonMapping = ButtonMapping.decode(
      await store.getSetting(_buttonsKey),
    );
    s._onScreenOnly = (await store.getSetting(_onScreenOnlyKey)) == 'true';
    s._sessionsStarted = await readInt(_sessionsStartedKey) ?? 0;
    s._buttonsIntroDone =
        (await store.getSetting(_buttonsIntroDoneKey)) == 'true';
    final order = await store.getSetting(_reviewOrderKey);
    s._reviewOrder =
        ReviewOrder.values.where((o) => o.name == order).firstOrNull ??
        ReviewOrder.mostOverdue;
    s._continuousReview = (await store.getSetting(_continuousKey)) == 'true';
    s._homeLanguage = await store.getSetting(_homeLanguageKey);
    s._customLanguages = _decodeLanguages(
      await store.getSetting(_customLanguagesKey),
    );
    s._yourLanguage = await store.getSetting(_yourLanguageKey) ??
        await store.getSetting(_oldYourLanguageKey) ??
        'en-GB';
    s._keepNextDeckReady =
        (await store.getSetting(_keepNextDeckReadyKey)) != 'false';
    s._notificationsAsked =
        (await store.getSetting(_notificationsAskedKey)) == 'true';
    return s;
  }

  /// {code: name} from JSON such as {"gd": "Scottish Gaelic"}. Anything
  /// unreadable counts as none, rather than stopping the app from opening.
  static Map<String, String> _decodeLanguages(String? json) {
    if (json == null) return const {};
    try {
      return Map.unmodifiable({
        for (final MapEntry(:key, :value) in (jsonDecode(json) as Map).entries)
          key as String: value as String,
      });
    } catch (_) {
      return const {};
    }
  }

  bool _autoPlay = true;
  int _countdownSeconds = 4;
  int _cardsPerSession = 10;
  bool _workloadWarning = true;
  int _warningThreshold = defaultThreshold;
  bool _gradeAnytime = false;
  ButtonMapping _buttonMapping = ButtonMapping.defaults;
  bool _onScreenOnly = false;
  int _sessionsStarted = 0;
  bool _buttonsIntroDone = false;
  ReviewOrder _reviewOrder = ReviewOrder.mostOverdue;
  bool _continuousReview = false;
  String? _homeLanguage;
  Map<String, String> _customLanguages = const {};
  String _yourLanguage = 'en-GB';
  bool _keepNextDeckReady = true;
  bool _notificationsAsked = false;

  // Not saved: they only last until the app is closed.
  int _reviewAllInARow = 0;
  bool _continuousOfferDeclined = false;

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

  /// Which headphone/volume button press does what.
  ButtonMapping get buttonMapping => _buttonMapping;

  /// When on, headphone and phone buttons do nothing in sessions (and the
  /// volume keys stay ordinary volume keys); only the screen controls work.
  bool get onScreenOnly => _onScreenOnly;

  /// How many sessions have been started from Review or Learn.
  int get sessionsStarted => _sessionsStarted;

  /// Whether to show the "your buttons" intro message: before the first two
  /// sessions, until Customise buttons has been opened.
  bool get showButtonsIntro => !_buttonsIntroDone && _sessionsStarted < 2;

  /// The order Review plays due cards in.
  ReviewOrder get reviewOrder => _reviewOrder;

  /// When on, Review plays every due card in one session (until done or you
  /// quit) instead of "cards per session" at a time.
  bool get continuousReview => _continuousReview;

  /// The base language the home screen shows (e.g. `fr`), or null before
  /// one is chosen.
  String? get homeLanguage => _homeLanguage;

  /// Languages added with "Custom…" when importing, {code: name}, e.g.
  /// {gd: Scottish Gaelic, qaa: Klingon} (qaa is a made-up code).
  Map<String, String> get customLanguages => _customLanguages;

  /// The language you know (e.g. `en-GB`): cards' prompts are read aloud in
  /// it (and, in the AI app, written in it).
  String get yourLanguage => _yourLanguage;

  /// When on, the app makes the audio for the deck you're learning and the
  /// one after it, so Learn never has to wait.
  bool get keepNextDeckReady => _keepNextDeckReady;

  /// Whether the app has asked for permission to show notifications (it
  /// asks once, the first time it makes audio).
  bool get notificationsAsked => _notificationsAsked;

  /// Counts "Review" sessions (the home screen's, over a whole language)
  /// started in a row, for the continuous-mode offer. Any other kind of
  /// session resets it. Returns true when it's time to offer continuous
  /// mode: the 3rd in a row, continuous mode off, not already declined
  /// since the app was opened.
  bool noteSessionStart({required bool isReviewAll}) {
    _reviewAllInARow = isReviewAll ? _reviewAllInARow + 1 : 0;
    return isReviewAll &&
        _reviewAllInARow >= 3 &&
        !_continuousReview &&
        !_continuousOfferDeclined;
  }

  /// "No thanks" to the continuous-mode offer: don't ask again until the app
  /// is next opened.
  void declineContinuousOffer() => _continuousOfferDeclined = true;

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

  Future<void> setButtonMapping(ButtonMapping value) =>
      _save(_buttonsKey, value.encode(), () => _buttonMapping = value);

  Future<void> setOnScreenOnly(bool value) =>
      _save(_onScreenOnlyKey, value, () => _onScreenOnly = value);

  /// Called each time a session starts from Review or Learn.
  Future<void> recordSessionStart() => _save(
    _sessionsStartedKey,
    _sessionsStarted + 1,
    () => _sessionsStarted++,
  );

  /// Called when the intro has done its job (Customise buttons was opened).
  Future<void> markButtonsIntroDone() =>
      _save(_buttonsIntroDoneKey, true, () => _buttonsIntroDone = true);

  Future<void> setReviewOrder(ReviewOrder value) =>
      _save(_reviewOrderKey, value.name, () => _reviewOrder = value);

  Future<void> setContinuousReview(bool value) =>
      _save(_continuousKey, value, () => _continuousReview = value);

  Future<void> setHomeLanguage(String value) =>
      _save(_homeLanguageKey, value, () => _homeLanguage = value);

  Future<void> setYourLanguage(String value) =>
      _save(_yourLanguageKey, value, () => _yourLanguage = value);

  Future<void> setKeepNextDeckReady(bool value) =>
      _save(_keepNextDeckReadyKey, value, () => _keepNextDeckReady = value);

  Future<void> markNotificationsAsked() =>
      _save(_notificationsAskedKey, true, () => _notificationsAsked = true);

  /// Remembers a language added with "Custom…" (or renames it, if the code
  /// is already there).
  Future<void> addCustomLanguage(String code, String name) {
    final updated = Map<String, String>.unmodifiable({
      ..._customLanguages,
      code: name,
    });
    return _save(
      _customLanguagesKey,
      jsonEncode(updated),
      () => _customLanguages = updated,
    );
  }

  /// Applies a change, redraws listeners, and saves it.
  Future<void> _save(String key, Object value, void Function() apply) async {
    apply();
    notifyListeners();
    await _store.setSetting(key, '$value');
  }
}

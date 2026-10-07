// Makes decks' audio in the background, one deck at a time: Generate on a
// deck, Generate all on a course, or "keep the next deck ready" while you
// learn. The queue is saved in the database (decks.audio_queued), so it
// carries on after the app is closed:
//
//   next queued deck → DeckAudioMaker reads its text-only cards aloud
//   (Azure), saving each card as it's done → out of the queue → the next.
//
// While it works, BackgroundWork shows a "Making audio" notification so
// Android lets it carry on with the screen off. Stop generating lets the
// current clip finish, keeps every card already made, and empties the queue.

import 'package:flutter/foundation.dart';

import '../data/card_store.dart';
import '../data/course_store.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../support/background_work.dart';
import '../support/service_exception.dart';
import 'deck_audio.dart';

class AudioQueue extends ChangeNotifier {
  AudioQueue({
    required this._store,
    required this._courses,
    required this._maker,
    required this._settings,
    this._work = const NoBackgroundWork(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final CardStore _store;
  final CourseStore _courses;

  /// Null without an Azure key.
  final DeckAudioMaker? _maker;
  final Settings _settings;
  final BackgroundWork _work;
  final DateTime Function() _clock;

  /// Bumped when a deck's audio state changes (queued, made, failed,
  /// stopped), so screens reload their decks. (The queue itself notifies on
  /// every clip too, for progress bars, which is too often for reloading.)
  final decksChanged = ValueNotifier(0);

  bool _running = false;
  bool _stopping = false;
  int? _deckId;
  int _made = 0;
  int _total = 0;

  /// Whether audio is being made right now.
  bool get running => _running;

  /// False without an Azure key.
  bool get canMakeAudio => _maker != null;

  /// The deck being made, and how far it's got (clips, two per card).
  int? get currentDeckId => _deckId;
  int get clipsMade => _made;
  int get clipsTotal => _total;

  void _decksChanged() => decksChanged.value++;

  /// Generate (one deck) or Generate all: queues [decks] that are missing
  /// audio, then works through the queue.
  Future<void> generate(Iterable<Deck> decks) async {
    if (_maker == null) return; // No Azure key: nothing could be made.
    final ids = [
      for (final deck in decks)
        if (deck.needsAudio) deck.id,
    ];
    if (ids.isEmpty) return;
    await _store.queueAudio(ids, _clock());
    _decksChanged();
    notifyListeners();
    await _run();
  }

  /// "Keep the next deck ready" (a setting, on by default): makes the audio
  /// for the course's deck you're on and the one after it, if they need it.
  /// The deck you're on is the first with words still to learn.
  Future<void> keepAhead(int courseId) async {
    if (_maker == null || !_settings.keepNextDeckReady) return;
    final decks = await _courses.decks(courseId);
    final progress = await _courses.deckProgress(courseId, _clock());
    final current = decks.indexWhere((d) {
      final p = progress[d.id];
      return p != null && p.learned < p.cards;
    });
    if (current < 0) return;
    await generate([
      for (final deck in decks.skip(current).take(2))
        // One that failed waits for you to press Retry.
        if (!deck.audioQueued && deck.audioError == null) deck,
    ]);
  }

  /// Carries on with anything left in the queue when the app was closed.
  Future<void> resume() async {
    if (await _store.queuedDeckCount() > 0) await _run();
  }

  /// "Stop generating".
  Future<void> stop() async {
    if (!_running) return;
    _stopping = true;
    await _store.unqueueAllAudio();
    _decksChanged();
    notifyListeners();
  }

  Future<void> _run() async {
    final maker = _maker;
    if (_running || maker == null) return;
    _running = true;
    _stopping = false;
    notifyListeners();
    await _work.start('Getting ready…');
    try {
      while (!_stopping) {
        final deck = await _store.nextQueuedDeck();
        if (deck == null) break;
        _deckId = deck.id;
        _made = 0;
        _total = deck.withoutAudio * 2;
        notifyListeners();
        final waiting = await _store.queuedDeckCount();
        await _work.update(
          '${deck.name}'
          '${waiting > 1 ? ' (${waiting - 1} more after this)' : ''}',
        );
        String? error;
        try {
          await maker.fill(
            deck,
            onClip: (made, total) {
              _made = made;
              _total = total;
              notifyListeners();
            },
            stopped: () => _stopping,
          );
        } on ServiceException catch (e) {
          error = e.message;
        } on Object catch (e) {
          error = '$e';
        }
        // Stopped: the queue's already empty, and what was made is kept.
        if (!_stopping) await _store.finishAudio(deck.id, error: error);
        _decksChanged();
        notifyListeners();
      }
    } finally {
      _running = false;
      _stopping = false;
      _deckId = null;
      await _work.stop();
      _decksChanged();
      notifyListeners();
    }
  }

  @override
  void dispose() {
    decksChanged.dispose();
    super.dispose();
  }
}

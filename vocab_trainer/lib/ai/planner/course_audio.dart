// Makes the audio for course decks (stage 3): Generate on a deck, or
// Generate all. Decks wait in a queue (saved, so it survives the app being
// closed) and are made one at a time, first to learn first:
//
//   mark the deck "making audio" → AudioMaker reads every card aloud
//   (Azure) → saved as a real deck → linked to its course deck ("ready")
//   → Home is told, so it shows up there.
//
// While it works, BackgroundWork shows a "Making your course's audio"
// notification so Android lets it carry on with the screen off. Stop
// generating lets the current clip finish, throws that deck's half-made
// audio away, and empties the queue.

import 'package:flutter/foundation.dart';

import '../ai_keys.dart';
import '../ai_settings.dart';
import '../audio_maker.dart';
import '../background_work.dart';
import 'planner_store.dart';

class CourseAudio extends ChangeNotifier {
  CourseAudio({
    required this._store,
    required this._maker,
    required this._settings,
    this._work = const NoBackgroundWork(),
    this._onDeckMade,
  });

  final PlannerStore _store;

  /// Null without an Azure key.
  final AudioMaker? _maker;
  final AiSettings _settings;
  final BackgroundWork _work;

  /// Called when a deck's audio is made (the Home screen reloads).
  final VoidCallback? _onDeckMade;

  bool _running = false;
  bool _stopping = false;
  int? _deckId;
  int _made = 0;
  int _total = 0;

  /// Whether audio is being made right now.
  bool get running => _running;
  bool get canMakeAudio => _maker != null;

  /// The deck being made, and how far it's got (clips, two per card).
  int? get currentDeckId => _deckId;
  int get clipsMade => _made;
  int get clipsTotal => _total;

  /// Generate (one deck) or Generate all: queues [decks] that have their
  /// words and no audio yet, then works through the queue.
  Future<void> generate(Iterable<CourseDeck> decks) async {
    if (_maker == null) return; // No Azure key: nothing could be made.
    await _store.queueAudio([
      for (final deck in decks)
        if (deck.canMakeAudio) deck.id,
    ]);
    notifyListeners();
    await _run();
  }

  /// Carries on with anything left in the queue when the app was closed.
  Future<void> resume() async {
    if (await _store.audioWaiting() > 0) await _run();
  }

  /// "Stop generating".
  Future<void> stop() async {
    if (!_running) return;
    _stopping = true;
    await _store.unqueueAudio();
    notifyListeners();
  }

  Future<void> _run() async {
    if (_running || _maker == null) return;
    _running = true;
    _stopping = false;
    notifyListeners();
    await _work.start('Getting ready…');
    try {
      while (!_stopping) {
        final deck = await _store.nextForAudio();
        if (deck == null) break;
        final course = await _store.course(deck.courseId);
        final overview = course?.overview;
        if (overview == null) {
          await _store.setDeckStatus(deck.id, DeckStatus.audioFailed);
          continue;
        }
        await _store.setDeckStatus(deck.id, DeckStatus.makingAudio);
        _deckId = deck.id;
        _made = 0;
        _total = deck.wordCount * 2;
        notifyListeners();
        final waiting = await _store.audioWaiting();
        await _work.update(
          '${deck.title}'
          '${waiting > 1 ? ' (${waiting - 1} more after this)' : ''}',
        );
        try {
          final words = await _store.words(deck.id);
          final result = await _maker.makeDeck(
            name: deck.title,
            languageCode: overview.languageCode,
            yourLanguage: _settings.yourLanguage,
            cards: [
              for (final w in words) (prompt: w.prompt, answer: w.answer),
            ],
            onClip: (made, total) {
              _made = made;
              _total = total;
              notifyListeners();
            },
            stopped: () => _stopping,
          );
          if (result == null) break; // Stopped: the queue is already empty.
          final deckId = result.deckId;
          if (deckId == null) {
            await _store.setDeckStatus(
              deck.id,
              DeckStatus.audioFailed,
              error: 'None of the audio could be played.',
            );
          } else {
            await _store.linkDeck(deck.id, deckId);
            _onDeckMade?.call();
          }
        } on AiException catch (e) {
          await _store.setDeckStatus(
            deck.id,
            DeckStatus.audioFailed,
            error: e.message,
          );
        } on Object catch (e) {
          await _store.setDeckStatus(
            deck.id,
            DeckStatus.audioFailed,
            error: '$e',
          );
        }
        notifyListeners();
      }
    } finally {
      _running = false;
      _stopping = false;
      _deckId = null;
      await _work.stop();
      notifyListeners();
    }
  }
}

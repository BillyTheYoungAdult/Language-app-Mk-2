// Tests the pronunciation grader with the real session controller, a fake
// player, a fake microphone (fed made-up sound) and a fake Azure.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fsrs/fsrs.dart' show Rating;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/grading/grading_settings.dart';
import 'package:vocab_trainer/grading/microphone.dart';
import 'package:vocab_trainer/grading/pronunciation_grader.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/session/commands.dart';
import 'package:vocab_trainer/session/review_recorder.dart';
import 'package:vocab_trainer/session/session_audio.dart';
import 'package:vocab_trainer/session/session_controller.dart';
import 'package:vocab_trainer/session/session_queue.dart';

import 'speech_detector_test.dart' show quiet, speech;

final now = DateTime.utc(2026, 10, 4, 12);

class FakeRecorder implements ReviewRecorder {
  final reviews = <String>[];

  @override
  Future<VocabCard> record(
    VocabCard card,
    Grade grade,
    DateTime reviewedAt, {
    double? aiScore,
  }) async {
    reviews.add(
      'card ${card.id}: ${grade.rating.name} via ${grade.via.name}, '
      'AI score $aiScore',
    );
    return card.withSchedule(
      CardSchedule(
        state: 2,
        step: null,
        stability: 5,
        difficulty: 5,
        due: reviewedAt.add(const Duration(days: 3)),
        lastReview: reviewedAt,
      ),
    );
  }
}

class FakeAudio implements SessionAudio {
  final calls = <String>[];
  final _finished = StreamController<void>.broadcast(sync: true);

  void finish() => _finished.add(null);

  @override
  Stream<void> get finished => _finished.stream;

  @override
  Future<void> play(String path) async => calls.add('play $path');

  @override
  Future<void> pause() async {}

  @override
  Future<void> resume() async {}

  @override
  Future<void> stop() async {}
}

class FakeTimer implements Timer {
  FakeTimer(this._onTick);

  final void Function(Timer) _onTick;
  bool _active = true;

  void fire() {
    if (_active) _onTick(this);
  }

  @override
  void cancel() => _active = false;

  @override
  bool get isActive => _active;

  @override
  int get tick => 0;
}

class FakeMic implements Microphone {
  StreamController<Uint8List>? _sound;
  final calls = <String>[];

  bool get on => _sound != null;

  /// What the microphone "hears".
  void hear(Uint8List chunk) => _sound!.add(chunk);

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<bool> requestPermission() async => true;

  @override
  Future<Stream<Uint8List>> start() async {
    calls.add('start');
    return (_sound = StreamController<Uint8List>()).stream;
  }

  @override
  Future<void> stop() async {
    calls.add('stop');
    await _sound?.close();
    _sound = null;
  }

  @override
  Future<void> sessionStarted() async => calls.add('service on');

  @override
  Future<void> sessionEnded() async => calls.add('service off');
}

/// Lets queued work (stream events, zero-length timers) run.
Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late Database db;
  late GradingSettings settings;
  late FakeAudio audio;
  late FakeRecorder recorder;
  late FakeMic mic;
  FakeTimer? countdown;
  late List<String> assessed;
  double? nextScore;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    // In memory: each test gets a fresh one, as long as the last was closed.
    db = await openAppDatabase(
      factory: databaseFactoryFfi,
      path: inMemoryDatabasePath,
    );
    settings = await GradingSettings.load(CardStore(db));
    await settings.setGrading(true);
    await settings.setSilenceMs(500);
    audio = FakeAudio();
    recorder = FakeRecorder();
    mic = FakeMic();
    countdown = null;
    assessed = [];
    nextScore = 85;
  });

  tearDown(() => db.close());

  VocabCard card({String? answerText = 'la cuisine'}) => VocabCard(
    id: 1,
    deckId: 1,
    promptAudioPath: 'p1',
    answerAudioPath: 'a1',
    promptText: 'the kitchen',
    answerText: answerText,
    languageCode: 'fr-FR',
    origin: CardOrigin.ai,
    createdAt: DateTime(2026),
  );

  /// A one-card session with the grader joined, as the session screen does.
  Future<(SessionController, PronunciationGrader)> start({
    VocabCard? only,
    Duration grace = Duration.zero,
  }) async {
    final session = SessionController(
      queue: SessionQueue([only ?? card()], clock: () => now),
      audio: audio,
      recorder: recorder,
      resolvePath: (relative) => relative,
      periodicTimer: (_, onTick) => countdown = FakeTimer(onTick),
      clock: () => now,
    );
    final grader = PronunciationGrader(
      session: session,
      settings: settings,
      mic: mic,
      assess: (wav, text, locale) async {
        assessed.add(
          '${wav.length > 44 ? 'sound' : 'empty'} · $text · '
          '$locale',
        );
        return nextScore;
      },
      grace: grace,
    );
    grader.commands.listen(session.handle);
    await session.start();
    audio.finish(); // The prompt ends: your turn.
    await settle();
    return (session, grader);
  }

  test('wait for silence: listens, holds, ends the turn, grades', () async {
    final (session, grader) = await start();
    expect(mic.on, isTrue);
    expect(grader.stage, GraderStage.listening);
    expect(session.countdownRemaining, 4); // Counting down to start with.

    mic.hear(quiet(300));
    mic.hear(speech(600));
    await settle();
    expect(grader.stage, GraderStage.hearing);
    expect(session.countdownRemaining, isNull); // Held while you speak.
    expect(audio.calls, ['play p1']);

    mic.hear(quiet(600)); // A long enough pause: you've finished.
    await settle();
    expect(audio.calls, ['play p1', 'play a1']); // The answer plays...
    expect(mic.on, isFalse); // ...and the microphone is off.
    expect(assessed, ['sound · la cuisine · fr-FR']);
    expect(grader.stage, GraderStage.scored);
    expect(recorder.reviews, isEmpty); // Not until the answer has played.

    audio.finish(); // The answer ends.
    await settle();
    expect(recorder.reviews, ['card 1: good via ai, AI score 85.0']);
    expect(session.phase, SessionPhase.finished);

    await grader.close();
    expect(mic.calls, ['service on', 'start', 'stop', 'service off']);
  });

  test('a score under the pass mark counts as wrong', () async {
    nextScore = 40;
    final (_, grader) = await start();
    mic.hear(speech(600));
    mic.hear(quiet(600));
    await settle();
    audio.finish();
    await settle();
    expect(recorder.reviews, ['card 1: again via ai, AI score 40.0']);
    await grader.close();
  });

  test('your own grade in the moment after the answer wins', () async {
    final (session, grader) = await start(
      grace: const Duration(hours: 1),
    ); // Never runs out.
    mic.hear(speech(600));
    mic.hear(quiet(600));
    await settle();
    audio.finish();
    await settle();
    await session.handle(const Grade(Rating.again, InputMethod.button));
    // Yours counts, with the AI's score saved beside it for comparison.
    expect(recorder.reviews, ['card 1: again via button, AI score 85.0']);
    await grader.close();
  });

  test('press a button mode: waits for Done speaking', () async {
    await settings.setFinishMode(FinishMode.button);
    final (session, grader) = await start();
    await settle();
    expect(session.countdownRemaining, isNull); // Held from the start.

    mic.hear(speech(600));
    mic.hear(quiet(2000)); // A pause doesn't end it in this mode.
    await settle();
    expect(audio.calls, ['play p1']);

    await session.handle(const EndTurn()); // Done speaking.
    await settle();
    expect(audio.calls, ['play p1', 'play a1']);
    expect(grader.stage, GraderStage.scored);
    await grader.close();
  });

  test(
    'no answer: the countdown plays the answer, nothing is graded',
    () async {
      final (session, grader) = await start();
      mic.hear(quiet(1000));
      await settle();
      for (var i = 0; i < 4; i++) {
        countdown!.fire();
      }
      await settle();
      expect(audio.calls, ['play p1', 'play a1']);
      expect(grader.stage, GraderStage.noSpeech);
      expect(assessed, isEmpty);
      audio.finish();
      await settle();
      expect(recorder.reviews, isEmpty); // Waiting for your buttons.
      await session.handle(const Grade(Rating.good, InputMethod.button));
      expect(recorder.reviews, ['card 1: good via button, AI score null']);
      await grader.close();
    },
  );

  test('a card without answer text isn\'t listened to', () async {
    final (_, grader) = await start(only: card(answerText: null));
    expect(grader.stage, GraderStage.unavailable);
    expect(mic.calls, ['service on']); // No 'start'.
    await grader.close();
  });
}

// The core app put together for tests: a real database in a temporary
// folder, the stores and services on top of it, and CoreScreens (so screens
// can be opened as in the app). Azure is a fake (see [fakeAzure]), and
// notifications are always allowed.
//
// In widget tests, open it inside tester.runAsync (it does real file and
// database work).

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:vocab_trainer/add_ons/add_on.dart';
import 'package:vocab_trainer/audio/app_audio_handler.dart';
import 'package:vocab_trainer/data/card_store.dart';
import 'package:vocab_trainer/data/course_store.dart';
import 'package:vocab_trainer/data/database.dart';
import 'package:vocab_trainer/data/deck_library.dart';
import 'package:vocab_trainer/data/models.dart';
import 'package:vocab_trainer/data/settings.dart';
import 'package:vocab_trainer/import/audio_check.dart';
import 'package:vocab_trainer/probe/probe_log.dart';
import 'package:vocab_trainer/scheduling/card_marks.dart';
import 'package:vocab_trainer/scheduling/card_scheduler.dart';
import 'package:vocab_trainer/scheduling/study_queues.dart';
import 'package:vocab_trainer/session/review_recorder.dart';
import 'package:vocab_trainer/speech/audio_queue.dart';
import 'package:vocab_trainer/speech/azure_speech.dart';
import 'package:vocab_trainer/speech/deck_audio.dart';
import 'package:vocab_trainer/support/background_work.dart';
import 'package:vocab_trainer/support/notifications.dart';
import 'package:vocab_trainer/ui/core_screens.dart';
import 'package:vocab_trainer/ui/workload_warning.dart';

class AllPlayable implements AudioChecker {
  @override
  Future<Set<String>> unplayable(List<String> paths) async => {};
}

/// Remembers what the "Making audio" notification was told.
class FakeWork implements BackgroundWork {
  final calls = <String>[];

  @override
  Future<void> start(String text) async => calls.add('start');

  @override
  Future<void> update(String text) async => calls.add('update: $text');

  @override
  Future<void> stop() async => calls.add('stop');
}

/// A fake Azure: Spanish, French and English voices, and every clip is the
/// three bytes [1, 2, 3] unless [speak] says otherwise.
AzureSpeech fakeAzure({
  Future<http.Response> Function(http.Request request)? speak,
}) => AzureSpeech(
  key: 'k',
  region: 'uksouth',
  wait: (_) async {},
  client: MockClient((r) async {
    if (r.url.path.endsWith('/voices/list')) {
      return http.Response(
        jsonEncode([
          {'ShortName': 'es-ES-ElviraNeural', 'Locale': 'es-ES'},
          {'ShortName': 'fr-FR-DeniseNeural', 'Locale': 'fr-FR'},
          {'ShortName': 'en-GB-SoniaNeural', 'Locale': 'en-GB'},
        ]),
        200,
      );
    }
    return speak?.call(r) ?? http.Response.bytes([1, 2, 3], 200);
  }),
);

class CoreHarness {
  CoreHarness._({
    required this.temp,
    required this.db,
    required this.store,
    required this.settings,
    required this.library,
    required this.courses,
    required this.marks,
    required this.audio,
    required this.work,
    required this.screens,
  });

  final Directory temp;
  final Database db;
  final CardStore store;
  final Settings settings;
  final DeckLibrary library;
  final CourseStore courses;
  final CardMarks marks;
  final AudioQueue audio;
  final FakeWork work;
  final CoreScreens screens;

  /// [azure] null means no Azure key. [clock] fixes "now" for the queues.
  static Future<CoreHarness> open({
    List<AddOn> addOns = const [],
    AzureSpeech? azure,
    bool withAzure = true,
    DateTime Function()? clock,
  }) async {
    // The audio player needs Flutter's test setup, even outside widget
    // tests.
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    final temp = await Directory.systemTemp.createTemp('core_harness');
    final db = await openAppDatabase(
      factory: databaseFactoryFfi,
      path: p.join(temp.path, 'test.db'),
    );
    final store = CardStore(db);
    final settings = await Settings.load(store);
    final library = DeckLibrary(
      store: store,
      root: await Directory(p.join(temp.path, 'app')).create(),
      audioChecker: AllPlayable(),
    );
    final courses = CourseStore(db);
    final scheduler = CardScheduler(enableFuzzing: false);
    final marks = CardMarks(store, clock: clock);
    final speech = withAzure ? (azure ?? fakeAzure()) : null;
    final work = FakeWork();
    final audio = AudioQueue(
      store: store,
      courses: courses,
      maker: speech == null
          ? null
          : DeckAudioMaker(
              azure: speech,
              library: library,
              settings: settings,
            ),
      settings: settings,
      work: work,
      clock: clock,
    );
    final tabs = HomeTabsController();
    final screens = CoreScreens(
      handler: AppAudioHandler(),
      library: library,
      settings: settings,
      courses: courses,
      queues: StudyQueues(
        store: store,
        settings: settings,
        clock: clock ?? DateTime.now,
      ),
      guard: WorkloadGuard(store: store, settings: settings),
      reviews: ReviewService(
        store,
        scheduler,
        graduating: CardScheduler(enableFuzzing: false, graduating: true),
      ),
      marks: marks,
      audio: audio,
      notifications: const AllowedNotifications(),
      log: ProbeLog(),
      addOns: addOns,
      tabs: tabs,
    );
    for (final addOn in addOns) {
      await addOn.start(
        AppServices(
          library: library,
          settings: settings,
          courses: courses,
          audio: audio,
          marks: marks,
          notifications: const AllowedNotifications(),
          azure: speech,
          ui: screens,
          tabs: tabs,
        ),
      );
    }
    return CoreHarness._(
      temp: temp,
      db: db,
      store: store,
      settings: settings,
      library: library,
      courses: courses,
      marks: marks,
      audio: audio,
      work: work,
      screens: screens,
    );
  }

  /// A deck of [answers] in [language], text only unless [withAudio] (then
  /// each card's audio is a made-up path, as if imported).
  Future<int> deck(
    String name,
    List<String> answers, {
    String language = 'es-ES',
    bool withAudio = false,
  }) async {
    final deckId = await store.insertDeck(
      name: name,
      languageCode: language,
      createdAt: DateTime.now(),
    );
    await store.insertCards(
      deckId: deckId,
      languageCode: language,
      origin: CardOrigin.imported,
      cards: [
        for (final (i, a) in answers.indexed)
          NewCardRow(
            promptAudioPath: withAudio ? 'p$deckId-$i.mp3' : '',
            answerAudioPath: withAudio ? 'a$deckId-$i.mp3' : '',
            promptText: 'en: $a',
            answerText: a,
          ),
      ],
      createdAt: DateTime.now(),
    );
    return deckId;
  }

  Future<void> close() async {
    await db.close();
    await temp.delete(recursive: true);
  }
}

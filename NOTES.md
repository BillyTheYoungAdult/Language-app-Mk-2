# Project notes

Plain-language explanations of how this project works, collected as we build it. `CLAUDE.md` holds the design and the rules; this file holds the "what is this and why" explanations.

## Tools and commands

**`flutter analyze`** reads the Dart code without running it and reports mistakes: type errors, unused variables, style problems. It's the equivalent of running `mypy` plus a linter such as `ruff` in Python. We keep it at "No issues found".

**`flutter test`** runs the tests in `vocab_trainer/test/` on the laptop, like `pytest`. Tests cover logic that doesn't need a phone, so they're fast and don't depend on the phone being connected.

**The build.** Python runs straight from source, but an Android phone can't run Dart source, so it has to be turned into an installable app file (an APK) first. Gradle, Android's build tool, does this:

- **Compile:** the Dart code, the small Kotlin launcher and the Flutter engine.
- **Download:** any Android libraries or SDK parts that are missing.
- **Package:** zip everything into an APK and sign it with a debug key.

The first build, or the first after adding packages, is slow because of the downloads and full compile. After that, results are cached and builds take well under a minute. **Hot reload** skips the build entirely: it sends only the changed Dart code to the running app.

### Putting the app on a phone by hand (no developer mode needed)

An Android app is a single file, an **APK**. You can install it on any Android phone without developer mode:

1. **Build it** on the laptop, from `vocab_trainer/`. There are two apps (see "AI features: two apps from one codebase"):
   - Plain: `flutter build apk --release --flavor plain`, giving `build/app/outputs/flutter-apk/app-plain-release.apk`.
   - AI: `flutter build apk --release --flavor ai -t lib/main_ai.dart --dart-define-from-file=ai_keys.json`, giving `app-ai-release.apk`. This copy contains your API keys.

   The first build takes a while; later ones are quicker.
2. **Get the file onto the phone** by any route:
   - A USB cable, in "File transfer" mode: copy it into the phone's Download folder.
   - Email or a messaging app: send it to yourself or the other person.
   - Google Drive or similar: upload, then download on the phone.
3. **Install it.** On the phone, open the APK (from the Files app's Downloads, or straight from the email or chat).
   - Android will say this app isn't allowed to install unknown apps and offer **Settings**. Turn on **Allow from this source** for that app (Files, Chrome, Gmail...), go back, and tap **Install**.
   - **Google Play Protect** may warn that the app is from an unknown developer. That's because it didn't come from the Play Store. Tap **More details → Install anyway**.
   - Afterwards you can switch "Allow from this source" back off.
4. **Updates:** install a newer APK the same way. It replaces the old app and keeps its data, as long as both are signed with the same key (see Signing).

### Signing: what the key is

**The idea.** Every Android app is *signed*: stamped with a digital seal that only the holder of a secret key can make, like a wax seal from a signet ring. Anyone can check the seal; only the ring's owner can make it. Android uses it for one rule:

> An app can only be updated by an APK carrying the **same seal** as the installed one.

That stops someone else publishing a fake "update" of your app that steals its data. It also means the key *is* the app's identity. If you lose it, you can never update the copies already on people's phones; they'd have to uninstall (losing their data) and install a new app.

**The pieces:**

- **Keystore** (`vocab_trainer-upload.jks`): the locked box holding the key. It lives *outside* the project, in `C:\Users\alllo\keys\`, so it can never end up on GitHub.
- **Alias** (`upload`): the key's name inside the box (a box can hold several).
- **Password:** opens the box. Today's keystore format uses one password for both the box and the key.
- **`android/key.properties`:** a private settings file telling the build where the box is and its password. Git ignores it.
- **`build.gradle.kts`:** reads `key.properties` and signs release builds with the key. Without the file, a release build stops with a clear message rather than signing with the wrong key.

**Development builds** (F5 / `flutter run`) are signed with this laptop's automatic debug key instead. Android sees them as a different seal, so they're also given a different app ID (`com.will.vocab_trainer.debug`) and name, **"Vocab Trainer (dev)"**. They install *next to* the real app instead of clashing with it, and never touch its data.

**If you ever put it on the Play Store,** this key becomes the *upload key*. Google keeps the real app-signing key, and can replace a lost upload key. Until then, for APKs you hand out yourself, this key is the only one, so back it up.

### Making the key (once)

1. **Create the key.** In a terminal, run:

   ```
   & "C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe" -genkeypair -v -keystore "C:\Users\alllo\keys\vocab_trainer-upload.jks" -storetype PKCS12 -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```

   - **Password:** choose a strong one and type it twice. Nothing appears on screen as you type; that's normal.
   - **The questions** ("first and last name", "organisational unit", ...) go into the key's certificate, which anyone can read from the APK. Your name is enough; press Enter to skip the rest, then type `yes`.
   - `-validity 10000` means it lasts about 27 years.
2. **Fill in the passwords.** Open `vocab_trainer/android/key.properties` and replace both `CHANGE-ME` with that password.
3. **Back up two things, separately:**
   - **The `.jks` file:** copy it somewhere safe off the laptop, e.g. a USB stick, or cloud storage you trust.
   - **The password:** keep it in a password manager.

   Neither is any use without the other, so a thief needs both. Never commit or email them together.
4. **Build:** `flutter build apk --release`. The APK is now signed with your key.

**One-off:** the copy on your phone was signed with the debug key, so the first release-key APK won't install over it ("App not installed"). Uninstall it once; after that, updates install normally.

**Before giving it to other people**, check the two debug values are off (see `CLAUDE.md`): the 10 s / 30 s learning steps and the workload threshold of 5. Tests fail if either is left on.

### Developer mode on someone else's phone

You don't need it to install the app; the APK route above is enough. It's only needed to run the app from the laptop (F5 / `flutter run`) or to read its logs. If you do use it:

- **Turning on Developer options** (tapping Build number 7 times) changes nothing by itself. It only unlocks a hidden settings menu.
- **Only touch USB debugging / Wireless debugging** in that menu. The other settings there (animation speeds, background limits, and so on) really can change how the phone behaves, so leave them alone.
- **While USB debugging is on,** a computer the owner has approved (the "Allow USB debugging?" prompt) can install apps and read logs. Only approve your own laptop.
- **Some banking and payment apps** refuse to open while developer options or USB debugging is on.
- **Afterwards,** switch Developer options off with the switch at the top of that menu. That turns everything in it off again.

**Wireless debugging** switches itself off whenever the phone leaves Wi-Fi or restarts. If `flutter devices` doesn't list the phone, turn it back on in Developer options → Wireless debugging. The laptop is already paired, so it reconnects on its own.

## Step 1: the controls probe

### Why it exists

The app is controlled with headphone buttons, often with the screen locked. Whether a given press reaches the app at all depends on the phone, the headphones and the screen state, and there's no way to know in advance. The probe finds out by listening everywhere at once and logging what arrives. The setup wizard (step 6) will later use the same listening code.

### The four channels

A "channel" is a route by which a button press can reach the app.

1. **Media button:** Android passes play/pause (and next/previous) to whichever app holds the active media session. It works with the screen locked. Holding the session requires the app to be playing audio, which is why the probe loops a quiet tick.
2. **Remote volume:** the app tells Android "I control my own volume", like a Chromecast app does. The volume keys then go to the app as up/down presses instead of changing the loudness. This is the best hope for catching volume presses with the screen locked. Side effect: while it's on, the keys don't change the loudness.
3. **System volume change:** the keys change the volume as normal, and the app notices the level moved and in which direction. This catches headphones that change the volume themselves and only tell the phone the new level.
4. **Key event:** Flutter's own keyboard events. These only arrive while the app is open on screen.

### Reading the log

Each line looks like `14:03:07.412  1 media btn  click media  +312 ms`: the time to the millisecond, the channel, what arrived, and the gap since the previous press on the same channel if it was under 2 seconds. Small gaps are how double and triple presses show up. Newest lines are at the top.

### The files

| File | What it does |
|---|---|
| `vocab_trainer/pubspec.yaml` | The project's package list and bundled files, like `requirements.txt` plus a list of data files. Now includes `audio_service`, `just_audio`, `volume_controller` and the tick sound. |
| `vocab_trainer/assets/probe_tone.wav` | A one-second clip: a soft 40 ms tick, then silence. It loops so the app counts as "playing". |
| `vocab_trainer/android/app/src/main/AndroidManifest.xml` | The app's declaration to Android: what it is and what it's allowed to do. Now declares the permissions for background playback, the audio service, and the receiver for headphone buttons. |
| `vocab_trainer/android/.../MainActivity.kt` | The Android entry point. Changed from `FlutterActivity` to `AudioServiceActivity` so the screen and the background audio service share one running copy of the Dart code. |
| `vocab_trainer/lib/main.dart` | Starts the audio service, then shows the probe screen. |
| `vocab_trainer/lib/probe/probe_log.dart` | The log: the list of entries, the channel names and the line formatting. Plain Dart, so it can be tested on the laptop. |
| `vocab_trainer/lib/probe/probe_audio_handler.dart` | The media session. Plays the tick and logs channels 1 and 2. Unlike a music app, it never acts on a press, so the tick keeps going whatever you press. |
| `vocab_trainer/lib/probe/probe_screen.dart` | The screen: Start/Stop, the "Capture volume keys" switch, Copy and Clear buttons, and the log. Also listens on channels 3 and 4. |
| `vocab_trainer/test/probe_log_test.dart` | Tests for the log's formatting and double-press timing. Replaces the counter app's test. |

### What the probe found (Jelly Star, 30 Sep – 1 Oct 2026)

Results were identical with the screen on and locked.

| Input | What reaches the app |
|---|---|
| Phone volume keys, tap | Channel 2: `volume UP` / `volume DOWN`, then `volume same` a few ms later. |
| Phone volume keys, hold | Channel 2: one `volume UP`, then after ~250 ms a repeat every ~50 ms, then `volume same` on release. So `same` means "key released". |
| Wired Apple headphones, middle button | Channel 1: `click media`. A double-press arrives as two clicks about 160 ms apart, so the app can detect double presses from timing. |
| Wired Apple headphones, volume buttons | Nothing. Apple's remote buttons use a scheme Android doesn't understand, and they don't change the loudness either. |
| Bluetooth headphones, double-press right | Channel 1: `click media`. |
| Bluetooth headphones, double-press left | Channel 1: `click next`. |
| Bluetooth headphones, single, triple, hold | Nothing. The headphones handle these themselves and never tell the phone. |

### Dart and Flutter ideas used in step 1

- **Widgets** are the building blocks of the screen. A `StatelessWidget` just draws its inputs. A `StatefulWidget` also has memory (a `State` object) that survives redraws, and calling `setState()` tells Flutter to redraw it.
- **`initState()` / `dispose()`** are a stateful widget's setup and teardown, like `__enter__` and `__exit__` in a Python context manager. The probe starts and stops its listeners there.
- **`ChangeNotifier`** is Flutter's simple observer pattern: an object keeps a list of callbacks and calls them on every change. `ListenableBuilder` redraws part of the screen whenever it's notified.
- **`async` / `await`** work like Python's `asyncio`. A `Future` is Dart's equivalent of an awaitable.
- **Enums with data:** `ProbeChannel` carries a short label for each value, like a Python `Enum` whose values are tuples.
- **Overriding:** `ProbeAudioHandler` extends audio_service's `BaseAudioHandler` and replaces methods such as `click()` and `play()`, just like subclassing in Python.

## Step 2: data layer and import

### What it does

The app now opens on a **Decks** screen; the probe is in its ⋮ menu. **Import** lets you pick a folder on the phone that holds audio files plus one `.csv` manifest:

```
prompt_file,answer_file,prompt_text,answer_text
hello.mp3,bonjour.mp3,hello,bonjour
how.mp3,how_fr.mp3,"how are you?","comment ça va ?"
```

- **Columns:** `prompt_file` and `answer_file` are required; the text columns can be blank or left out. Text containing commas goes in double quotes.
- **Bad rows:** a row with a missing audio file or a blank file name is skipped and listed after the import. The other rows still import.
- **Several CSVs:** if the folder holds more than one, name the right one `manifest.csv`.
- **Excel:** save as "CSV UTF-8" so accents survive.

The audio is **copied** into the app's private storage, so you can delete the original folder afterwards. Tapping a deck lists its cards with ▶ buttons to play each side, and a bin icon deletes the deck.

### Where things are stored

- **Database:** one SQLite file with three tables. `decks` holds the name and language. `cards` holds the audio paths, the text, the language and where the card came from. `reviews` holds one row per graded attempt and stays empty until step 4. Deleting a deck deletes its cards and their reviews automatically (`ON DELETE CASCADE`).
- **Audio:** in `decks/<deck id>/` inside the app's documents folder. The database stores paths *relative* to that folder (`decks/3/bonjour.mp3`), because Android can move the folder, for example after restoring a backup.

### Why the folder picker works the way it does

Since Android 11, apps can't read other apps' folders by path. Instead you choose a folder in Android's own picker, which gives this app access to that one folder. This is the Storage Access Framework (SAF). Files are then addressed by `content://` links rather than paths, which is why the import uses `saf_util` (list the folder) and `saf_stream` (copy files) instead of ordinary file reading.

### The files

| File | What it does |
|---|---|
| `lib/data/database.dart` | Opens the database and creates the tables. `schemaVersion` and `_upgrade` are where future table changes (migrations) go. |
| `lib/data/models.dart` | `Deck` and `VocabCard`: plain data classes built from database rows. (`VocabCard`, not `Card`, because Flutter already has a `Card` widget.) |
| `lib/data/card_store.dart` | Every SQL query for decks and cards, so the rest of the app never writes SQL. |
| `lib/data/deck_library.dart` | Import and delete, keeping the database and the audio files in step. Undoes a half-finished import if something goes wrong. |
| `lib/import/card_source.dart` | The `CardSource` interface from `CLAUDE.md`: anything that produces cards. Recording and AI lists will be other sources later. |
| `lib/import/manifest.dart` | Reads the CSV manifest and reports bad rows. |
| `lib/import/folder_card_source.dart` | The first `CardSource`: matches the manifest's rows to the files in a folder. |
| `lib/import/saf_folder.dart` | A folder on the phone, reached through Android's picker. |
| `lib/import/local_folder.dart` | An ordinary folder on disk, so the tests can run the import on the laptop. |
| `lib/ui/decks_screen.dart` | The home screen: deck list, Import button, probe menu. |
| `lib/ui/import_screen.dart` | Choose folder, name the deck, set the language, then a summary of what was imported and skipped. |
| `lib/ui/deck_screen.dart` | One deck's cards with play buttons, and deleting the deck. |
| `test/import/manifest_test.dart` | CSV parsing: quotes, commas, blank cells, column order, Excel's hidden byte-order mark, bad headers. |
| `test/data/deck_library_test.dart` | The whole import against a real SQLite database and real files in a temporary folder. |

### Dart and Flutter ideas used in step 2

- **`abstract class`** is like a Python ABC: `CardSource` and `FolderAccess` say what every implementation must provide. That's why the same import code runs on the phone (`SafFolder`) and in tests (`LocalFolder`).
- **`Future` and `FutureBuilder`:** loading decks takes time, so `store.decks()` returns a `Future` (a value that arrives later). `FutureBuilder` shows a spinner until it does.
- **Navigation:** `Navigator.push` opens a screen on top of the current one, and `pop` goes back, like a stack of pages. `await`ing the push lets the decks screen refresh when you come back.
- **Transactions:** all of a deck's cards are saved inside one transaction, so either every card is saved or none is, as with `with conn:` in Python's sqlite3.
- **Nullable types:** `String?` means "a string or null", like `Optional[str]` in Python, but Dart checks it at compile time. That's how `promptText` can be blank without risking a crash.
- **Gotcha: `=>` returns its expression.** `setState(() => _decks = loadDecks())` *returns* the Future it assigns, and `setState` refuses callbacks that return a Future, so the screen didn't redraw after an import. That was the step 2 bug. Use braces when the assignment is a Future: `setState(() { _decks = loadDecks(); });`. `test/ui/decks_screen_test.dart` guards against it coming back.

## Step 3: the session player

### What it does

**Start session** on a deck plays its cards like a tape player: prompt, a 4-second "your turn" countdown, then the answer. It keeps going with the screen locked, and the lock screen shows "Card 3 of 12".

Play/pause (on screen or on the headphones) does what the table in `CLAUDE.md` says:

| When | Play/pause |
|---|---|
| Prompt playing | Pause, press again to resume |
| Your turn (countdown) | Play the answer now |
| Answer playing | Pause, press again to resume |
| Answer has played | Replay the answer |

- **Replay card** starts the card again from its prompt.
- **Next** moves to the next card. Next is temporary: in step 4, grading (volume up/down) moves you on instead. The headphone "next" signal (your Bluetooth left double-press) also means Next for now.
- **Temporary settings:** cards play in import order, and the countdown is fixed at 4 seconds with auto-play on. Step 5 replaces these with the FSRS daily queue and settings.

### How the pieces fit together

```
on-screen buttons ──► ScreenCommandSource ───────┐
                                                 ├─ merged ─► SessionController.handle(command)
headphones ─► AppAudioHandler.inputs             │                │
              ─► MediaButtonCommandSource ───────┘                ▼
                                                  SessionAudio (plays through AppAudioHandler)
```

- **Command sources** only translate signals into commands (`PlayPause`, `Replay`, `Next`). They know nothing about the session.
- **`SessionController`** is the only thing that knows the session state. Every command from every source goes through its `handle`, which decides what the command means right now.
- **`AppAudioHandler`** is the app's single media session (`audio_service` allows only one). It plays audio and reports raw button signals, and both the probe and the session listen to it. It reports "playing" for the whole session, even during the silent countdown or a pause. If it reported "paused", Android could stop the background service and the session could die with the screen locked.

### The files

| File | What it does |
|---|---|
| `lib/audio/app_audio_handler.dart` | The shared media session: plays files, loops the probe's tick, reports raw inputs (`MediaInput`, `RemoteVolumeAdjust`, ...). Replaces the probe-only handler. |
| `lib/session/commands.dart` | The `Command` types and the `CommandSource` interface. |
| `lib/session/command_sources.dart` | On-screen buttons and headphone buttons as command sources. The headphone mapping is fixed until step 6's "Customise buttons". |
| `lib/session/session_audio.dart` | The small audio interface the controller uses, and its real implementation. |
| `lib/session/session_controller.dart` | The state machine. Pure Dart, so it is tested on the laptop. |
| `lib/ui/session_screen.dart` | The session screen. It wires sources, controller and audio together and shows the state. |
| `test/session/session_controller_test.dart` | Every row of the state table, with a fake player and a countdown the test ticks by hand. |
| `test/session/command_sources_test.dart` | Signals and presses become the right commands. |

### Dart and Flutter ideas used in step 3

- **Sealed classes and exhaustive `switch`:** `Command` is `sealed`, so the compiler knows every kind of command and refuses to build if `handle` misses one. When `Grade` is added in step 4, the compiler will point at every place that needs updating. Python's `match` has no such check.
- **Pattern matching:** `MediaInput(signal: MediaSignal.play || MediaSignal.pause) => const PlayPause()` matches the *shape* of a value, like a `case` in Python's `match`.
- **Streams:** a `Stream` is a sequence of events over time, like an async generator in Python. `StreamGroup.merge` combines several into one, which is how all command sources reach the single handler.
- **Dependency injection for tests:** the controller takes its audio and its timer as constructor arguments. The app passes real ones; tests pass fakes, so a 4-second countdown is tested instantly. In Python you'd do the same, or reach for `unittest.mock`.
- **Private named parameters:** `required this._audio` fills a private field, while callers still write `audio:`.

## Step 4: grading and the review log

### What it does

Once a card's answer has played, you grade it, and the session moves to the next card:

| Input | Grade |
|---|---|
| Volume up (phone or headphones) | Correct (FSRS `Rating.good`) |
| Volume down | Wrong (`Rating.again`) |
| Bluetooth headphones' "next" (left double-press) | Correct. Temporary, until "Customise buttons" in step 6 |
| On-screen ✓ Correct / ✗ Wrong | As labelled |

- **When grades count:** only after the answer has played to the end at least once, so stray presses do nothing. A grade still counts while you replay the answer.
- **Holding a volume key** counts as one press, not twenty. The probe showed a hold repeats every ~50 ms; repeats are ignored until the key is released ("volume same").
- **Loudness:** volume keys are captured during a session, so they don't change the loudness. Use the session screen's slider instead.
- **Reviews:** every grade is saved as a row in `reviews` (card, rating, time, input method).
- **Results:** the end screen shows "N correct, M wrong", and the deck list shows each card's last result (✓/✗).
- **Not yet:** cards still play in deck order, and wrong cards don't come back in the same session. Both arrive with FSRS scheduling in step 5.

### The files

| File | What changed |
|---|---|
| `lib/session/commands.dart` | Adds `Grade(rating, via)` and `InputMethod`; removes the temporary `Next`. |
| `lib/session/command_sources.dart` | Volume up/down become grades, one per press; headphone "next" means correct. |
| `lib/session/review_recorder.dart` | New. The interface the controller logs reviews through, and the real database version. |
| `lib/session/session_controller.dart` | Handles `Grade`: checks the answer has been heard, logs the review, moves on, keeps the tally. |
| `lib/data/card_store.dart` | `insertReview`, and `lastRatings` for the ✓/✗ in the deck list. |
| `lib/ui/session_screen.dart` | ✓/✗ buttons, volume slider, tally at the end; captures volume keys. |
| `lib/ui/deck_screen.dart` | Shows each card's last result; reloads after a session. |

### Dart ideas used in step 4

- **`show`:** `import 'package:fsrs/fsrs.dart' show Rating;` imports one name only, like `from fsrs import Rating`. Needed because fsrs also defines `State` and `Card`, which clash with Flutter's.
- **Records:** `(cards, lastRatings)` groups two values like a Python tuple, and `final (cards, lastRatings) = data;` unpacks it.
- **Destructuring in patterns:** `RemoteVolumeAdjust(:final direction) => ...` matches the input *and* pulls out its `direction` in one go.
- **The compiler as a checklist:** adding `Grade` to the sealed `Command` class made the controller's `switch` fail to compile until grading was handled. Removing `Next` did the same for every place that used it.

## Step 5: FSRS scheduling, the daily queue, and settings

### What it does

- **Today's queue.** A review plays today's queue instead of the whole deck: due cards first (oldest due first), then up to *N* new cards per deck per day (a setting, default 10). The home screen and each deck show "Due 3 · New 10".
- **Review all decks** plays due cards from every deck in the order they fell due, then each deck's new cards.
- **Cards come back in the same session:**
  - A card graded **wrong** comes back after its learning step.
  - A **new** card graded correct also comes back once (its second learning step) before it "graduates" to being due days later.
  - If nothing else is left, returning cards play early instead of leaving you in silence. Anything due more than 20 minutes ahead waits for a later session.
- **Debug spacings.** For testing, `debugShortSteps` in `lib/scheduling/card_scheduler.dart` shrinks the learning steps to **10 s and 30 s** so you don't wait minutes. It's off now (the real 1 min and 10 min), and a test fails if it's ever left on.
- **Due labels.** Each card in a deck shows when it's next due: "new", "due now", "in 30 s", "in 3 days".
- **Settings** (⋮ menu): auto-play the answer, countdown length, new cards per day.

### How FSRS fits in

FSRS (Free Spaced Repetition Scheduler) keeps two numbers per card:

- **Stability:** roughly how many days until you'd have a 90 % chance of remembering it.
- **Difficulty:** how hard the card is for you.

Each grade updates both, and the next due date is set so that you'll review the card when your chance of remembering it has dropped to the target (0.9, "desired retention"). Cards you know well get longer and longer gaps, and cards you get wrong come back soon.

### The first database upgrade (migration)

Your phone's database was created by step 2's code (version 1). Step 5 needs new columns, so the database now has a version number and upgrade steps:

- **Old database (version 1):** when the app opens it, `onUpgrade` runs "upgrade to version 2". That step adds the `fsrs_*` columns to `cards`, creates a `settings` table, and **replays every review you've logged** through FSRS to rebuild each card's schedule. The replay is why `CLAUDE.md` insisted on logging every review from day one.
- **Brand-new database:** it's built as version 1, then upgraded the same way, so both paths always end up identical.
- **Safety:** sqflite runs the upgrade inside a transaction, so a failed upgrade leaves the old database untouched. `test/data/migration_test.dart` builds an old database and checks the upgrade.

### The files

| File | What it does |
|---|---|
| `lib/scheduling/card_scheduler.dart` | Wraps the fsrs package: schedule + rating → next schedule. The debug-steps switch lives here. |
| `lib/scheduling/daily_queue.dart` | Builds today's queue (per deck or all decks) and the "Due · New" counts. |
| `lib/session/session_queue.dart` | Picks the next card during a session and brings graded cards back when they're due soon. |
| `lib/session/review_recorder.dart` | `ReviewService`: works out the new schedule and saves it together with the review, in one transaction. |
| `lib/data/database.dart` | Now version 2, with the upgrade step and the review replay. |
| `lib/data/models.dart` | `CardSchedule` (a card's FSRS state); `VocabCard.schedule` is null for new cards. `toDbTime` stores times so they sort correctly as text. |
| `lib/data/card_store.dart` | Queries for due cards, new cards, new cards started today; saving a review with its schedule; settings. |
| `lib/data/settings.dart` | The settings, loaded once at startup and saved on every change. |
| `lib/ui/settings_screen.dart`, `due_label.dart` | The settings screen, and the "in 3 days" labels. |
| `lib/ui/decks_screen.dart`, `deck_screen.dart` | "Review all decks", today's counts, due labels. |
| `test/scheduling/`, `test/session/session_queue_test.dart`, `test/data/migration_test.dart`, `test/ui/due_label_test.dart` | The scheduler, the daily queue, the in-session queue, the upgrade and the labels. |

### Dart ideas used in step 5

- **Import prefixes:** `import 'package:fsrs/fsrs.dart' as fsrs;` puts everything behind `fsrs.`, like `import fsrs` in Python versus `from fsrs import *`. That avoids the clash between fsrs's `Card`/`State` and Flutter's.
- **Null-aware list elements:** `[toDbTime(now), ?deckId]` adds `deckId` only if it isn't null.
- **Destructuring loops:** `for (final MapEntry(key: cardId, value: schedule) in schedules.entries)` unpacks each entry, like `for card_id, schedule in schedules.items()`.
- **A test bug worth remembering:** a helper reused a card object loaded *before* an earlier grade, so its schedule was stale. Data read from a database is a snapshot; read it again after changing it.

## Step 5b: Learn vs Review, sessions of 10, the workload warning

### What changed from step 5

- **Learn and Review are separate.**
  - **Review** plays cards you've already seen that are due, most overdue first. On the home screen it covers all decks; on a deck's screen, just that deck.
  - **Learn** plays never-seen cards from one deck, in import order. Each deck has a "Learn · N" button on the home screen and on its own screen.
- **Sessions take up to 10 cards** ("Cards per session" in Settings). Cards you get wrong, plus the learning steps, still come back within the session. At the end, "Learn/Review N more" carries on.
- **No daily cap on learning.** "New cards per day" is gone. Instead, the **workload warning** looks at how many reviews are due by the end of today (including overdue), tomorrow, and the two days after, across all decks. If any day reaches the threshold (at or above it), it shows your message when you tap Learn and at the end of a Learn session, with three choices:
  - **Yes, I'm fine with that:** carry on. After a session, "Learn more" won't ask again.
  - **On second thought, I'll learn some more later:** cancel, or go back to the deck.
  - **Please don't show me this again:** switch the warning off. Settings can turn it back on.
- **Debug threshold.** For testing, `debugLowWarningThreshold` in `lib/data/settings.dart` drops the default threshold to **5**. It's off now (the real default is 50), and a test fails if it's ever left on.

### The files

| File | What it does |
|---|---|
| `lib/scheduling/study_queues.dart` | `SessionPlan` (Learn or Review, which deck) and `StudyQueues`, which fetches the next batch and the counts. Replaces `daily_queue.dart`. |
| `lib/scheduling/workload.dart` | `WorkloadForecast`: buckets due times into days and words the warning. Pure Dart; the later bar chart will reuse it. |
| `lib/ui/workload_warning.dart` | `WorkloadGuard`: checks the forecast and shows the three-option message. |
| `lib/ui/start_session.dart` | Starting a session from any screen: warning (Learn only), fetch batch, open. |
| `lib/ui/session_screen.dart` | End screen with "N more"; the warning after a Learn session. |
| `lib/data/settings.dart`, `lib/ui/settings_screen.dart` | Cards per session, warning on/off, threshold; "new cards per day" removed. |

### Grade at any time (added after 5b)

- **The setting:** "Grade at any time" (off by default) lets Correct/Wrong count at any point in a card, from the screen *and* the headphones or volume keys. With it off, grades only count once the answer has played.
- **The pop-up:** tapping the greyed-out ✓/✗ buttons offers to turn it on, and if you say yes, tells you it can be turned off again in Settings. A disabled Flutter button ignores taps, so they "fall through" to a `GestureDetector` wrapped around the buttons, which catches them.
- **The safeguard:** with early grading on, a fast double press could grade one card and then instantly grade the next. While one grade is being saved, any second grade is ignored (`_grading` in the controller); a `finally` block makes sure that guard always switches back off.

### A subtle bug avoided

"Learn 10 more" replaces the finished session screen with a fresh one. Flutter tidies up the old screen a moment *after* the new one has started, and the old screen's clean-up stops the shared audio player. Done in that order, it would have silenced the new session's first prompt. So the old screen hands back the player and media session *before* the new one opens, and its later clean-up does nothing (`_shutDownSession` only acts once).

## Step 6: Customise buttons

### What it does

**Settings → Customise buttons** lists the four things a button can do, with the button currently assigned to each:

| Action | Default |
|---|---|
| Play/pause | Play/pause button |
| Correct | Volume up |
| Wrong | Volume down |
| Replay card | None (on-screen only) |

- **Change:** tap **Change** next to an action and press the button you want. The app shows what it heard ("play/pause button, double-press"), and you choose **Use this** or **Try again**.
- **Map commands:** walks through all four in turn.
  - Each core action has **Keep current**.
  - Replay card has **I don't need this**, which keeps it on screen only.
  - A press is refused only if a command *already set in this walk* uses it. So with the defaults you can give volume down to Correct; when Wrong's turn comes, you pick something new.
  - Nothing is saved until the walk ends, so backing out halfway changes nothing.
- **Change** next to one command refuses any press another command uses.
- **Reset to defaults** restores the table above.
- **On-screen buttons only** (off by default): headphone and phone buttons do nothing in sessions, and the volume keys just change the loudness.

**What counts as a button:** a physical button (play/pause, next, previous, volume up, volume down) plus a **single, double or triple press**. A one-button headset can therefore cover everything, e.g. single = play/pause, double = correct, triple = wrong.

**Rules:**
- **Nothing arrives:** if no press arrives within 10 seconds, the app says so and suggests another button.
- **Duplicates:** a press that's already used by another action is refused.
- **Volume keys** are only taken over during a session if your mapping uses them. Taking them over means they stop changing the loudness, so if they aren't needed as buttons, the app leaves them working as normal volume keys.
- **The 🔊 button:** while the volume keys are taken over, a small 🔊 button sits at the left of the session screen.
  - **Tapping it** gives the keys back as normal volume keys for the rest of that session, so they change the loudness and no longer grade. Tap again to undo.
  - **A bubble** (a Flutter `Tooltip` shown on demand) says which mode is on, and the button is filled while the keys are normal volume keys.
  - **The next session** starts with your mapping as usual.
- **Waiting for a double-press:** a button with a double- or triple-press mapped waits about 0.4 s after each press, to see whether another follows. Buttons without one react instantly.
- **Intro message:** before your first and second sessions, a message explains the default buttons and points to Customise buttons. It stops once you've opened that screen.

### The "Map commands" volume-key bug, and leases

At first, "Set up all" (now "Map commands") didn't hear the volume keys, though changing one command at a time did. Each step is its own screen. When you finished a step, the next screen claimed the media session and switched volume-key capture on. Then Flutter tidied up the *previous* screen, whose clean-up released the session and switched capture off again. It's the same race as the "Learn 10 more" bug in step 5b.

The fix: `AppAudioHandler.activate` now hands each screen a **lease** (a number), and `deactivate(lease)` only works for the latest lease. An old screen's late clean-up can no longer undo a newer screen's claim. That fixes this whole class of bug for every screen, not just one.

### How it works

```
media session ─► AppAudioHandler.inputs ─► PressDetector ─► ButtonPress ─► ButtonMapping ─► Command
 (raw signals)                              (volume repeats,  ("volume up,    (your choices)  (Grade, ...)
                                             multi-presses)    double")
```

- **`PressDetector`** turns raw signals into presses. It ignores volume-key repeats while a key is held, and counts presses of the same button that come within 0.4 s of each other. The probe findings in this file are what made both rules possible.
- **`ButtonMapping`** is plain data: action → press. It's saved in the settings table as text like `correct=volumeUp:1;wrong=volumeDown:1`.
- **`MediaButtonCommandSource`** now just runs presses through the detector and looks them up in your mapping. It replaces the fixed list from step 3, including the temporary "Bluetooth next = correct".
- **The capture screen** uses the same detector, set to wait for up to three presses on every button. Like the probe, it plays the quiet tick so Android sends the buttons to the app.

### The files

| File | What it does |
|---|---|
| `lib/controls/button_mapping.dart` | `PhysicalButton`, `ButtonPress`, `ControlAction`, `ButtonMapping` (defaults, lookups, saving). |
| `lib/controls/press_detector.dart` | Raw signals → presses (volume repeats, single/double/triple). |
| `lib/session/command_sources.dart` | The headphone source now uses your mapping. |
| `lib/ui/buttons_screen.dart` | The Customise buttons screen and the "press the button you want" screen. |
| `lib/data/settings.dart` | Saves the mapping, the launch count and whether the intro is done. |
| `lib/ui/decks_screen.dart` | Shows the intro message on the first two launches. |
| `test/controls/`, `test/session/command_sources_test.dart` | The mapping, the detector (with timers the test fires by hand) and the commands. |

### Dart ideas used in step 6

- **Custom equality:** `ButtonPress` overrides `==` and `hashCode`, so two presses with the same button and count are equal. That's like `@dataclass(frozen=True)` in Python, which gives you `__eq__` and `__hash__`.
- **`enum.values.byName('volumeUp')`** turns saved text back into an enum value, like `PhysicalButton['volumeUp']` in Python.
- **Async streams in tests:** a normal `StreamController` delivers events on the next turn of the event loop, so a test has to let that turn happen (`await Future.delayed(Duration.zero)`) before checking. Three tests failed until they did.

## Extra: checking audio at import

### What it does

**Which formats play.** The app doesn't restrict file types; whatever the manifest names gets imported. Android's built-in player handles MP3, M4A/AAC, OGG, Opus, FLAC and WAV.

**The check.** An import now happens in two stages:

1. **Prepare:** copy the audio into a staging folder (`importing/` in the app's storage) and try loading every file into a player. This catches unsupported formats and damaged files alike, which looking at the file name couldn't. Nothing is a deck yet.
2. **Commit or discard:** if every file plays, the deck is saved straight away. If some don't, a pop-up lists them:
   - **Tell the developer:** opens the email app with a message ready to send (file *types* only, phone model, Android version and app version; never file names or audio). The playable cards are then imported, and the skipped ones are listed on the summary screen.
   - **No, I made a mistake:** throws the staged files away. Nothing is imported.

**Fail-safes:**
- If the app is closed between the two stages, the leftover staging folder is cleared at the next import.
- If a card's audio still fails to play during a session (for example, a file damaged later), the session shows "Skipped a card: its audio couldn't be played" and moves on instead of waiting forever. The skipped card isn't graded, so it stays due. The end screen counts skips.

**The email address** is a placeholder, `developer@example.com`, in `lib/support/developer_report.dart`. Swap it before sharing the app; a test reminds you while it's still the placeholder. Later, the message will be sent automatically through a server.

### The files

| File | What it does |
|---|---|
| `lib/import/audio_check.dart` | `AudioChecker`: which files can be played (the real one loads each into a just_audio player). |
| `lib/data/deck_library.dart` | `prepareImport` → `PreparedImport` with `unplayableFiles`, `commit()` and `discard()`. |
| `lib/support/developer_report.dart` | Writes the email and opens it (`url_launcher`, `device_info_plus`, `package_info_plus`). |
| `lib/ui/import_screen.dart` | The pop-up and the two-stage import. |
| `lib/session/session_controller.dart` | `_playOrSkip`: a clip that won't play skips its card. |

### Dart ideas used here

- **Two-stage operations:** `prepareImport` returns an object holding everything needed to finish (`commit`) or undo (`discard`) later, after the user decides. It's the same idea as a database transaction, applied to files.
- **Directory rename as a "move":** committing renames the staging folder into `decks/<id>/`. On the same storage that's instant, however many files there are.
- **Records as return values:** `unsupportedAudioMessage` returns `({String subject, String body})`, a record with named fields. It's like returning a small `NamedTuple` in Python.

## Extras: languages, Review options, Week ahead, history

### What they do

| Feature | Where | How it works |
|---|---|---|
| **One language at a time** | Home screen title ("French ▾") | Lists the languages you have decks for, grouped by base language (`fr`, `fr-FR`, `fr-CA` are all French). The home screen and its Review show only that language. Your choice is remembered. |
| **Language picker** | Import screen | A box with a filtered list of about 45 common languages ("French (fr-FR)"). You can also type any code. Choosing a folder fills in a guess from its name: "French basics" → French, "Vocabulario español" → Spanish, "日本語" → Japanese. |
| **Custom…** | Bottom of the language list | Always shown, even while filtering. It asks for a name and, optionally, a code. The language is remembered (setting `custom_languages`), so it's listed next time, named on the home screen, and guessed from deck names. With no code it gets a made-up one: qaa, qab… (the qaa–qtz range is reserved for private use, so it never clashes with a real language; it isn't shown). A name or code already in the list (e.g. "German") picks the listed language instead of making a second one. |
| **Include in Review** | Deck screen switch | Off: the deck is left out of the home screen's Review and of the workload warning, but you can still review it from its own screen. |
| **Review order** | Settings | Most overdue first (default), shuffled, or hardest first (FSRS's difficulty number). |
| **Continuous review** | Settings, or the offer | Review plays everything due in one go. A pop-up offers it on your 3rd home-screen Review in a row. |
| **Workload warning** | Before learning | Now counts only that deck's language, and not decks left out of Review. |
| **Week ahead** | ⋮ menu | A bar per day for the next 7 days: reviews due in the home screen's language, red at or over your warning threshold. Drawn with plain widgets, no chart package. |
| **History strip** | Deck screen | Each card shows its last 12 results as thin marks, oldest first: green correct, red wrong. |
| **Session summary** | End of a session | New words learned, words reviewed, and answers correct/wrong. A new word counts once, even if it came back. |

**Database version 3** adds one column, `decks.in_review_all`. It upgrades on first launch, and existing decks start included.

### The files

| File | What it does |
|---|---|
| `lib/data/languages.dart` | The language list, display names (`languageName`), base language (`baseLanguage`), the guess (`suggestLanguage`), and what Custom… turns into (`customLanguage`). |
| `lib/data/card_store.dart` | Due-card queries by deck or by language (only included decks), in the chosen order; review history; the Include in Review switch. |
| `lib/data/settings.dart` | Review order, continuous review, the home-screen language, and the in-memory "Reviews in a row" counter. |
| `lib/scheduling/study_queues.dart` | `SessionPlan` now carries a language; continuous mode takes everything due. |
| `lib/ui/forecast_screen.dart` | Week ahead. |
| `lib/ui/decks_screen.dart`, `deck_screen.dart`, `import_screen.dart`, `settings_screen.dart`, `session_screen.dart`, `start_session.dart` | The screens above, plus the continuous-mode offer. |

### Dart and SQL ideas used here

- **`JOIN`:** due cards are now read with `cards c JOIN decks d ON d.id = c.deck_id`, because the language and the Include in Review flag live on the deck. In Python with sqlite3 it's the same SQL.
- **`ORDER BY RANDOM()`:** SQLite shuffles for us, for "Shuffled" order.
- **Unicode-aware regular expressions:** `RegExp(r'[^\p{L}]+', unicode: true)` splits text on anything that isn't a letter in *any* alphabet, so "español" stays one word. In Python you'd use the `regex` module for `\p{L}`.
- **`if (x case final y?)`:** pattern matching inside an `if`. It means "if x isn't null, call it y". It's used to show "Week ahead" in the menu only when there's a language to chart.
- **Animation hooks:** each chart bar and history strip is its own small widget, so they can later become animated widgets without changing anything around them.
- **A stand-in value (Custom…):** the language list holds `LanguageOption`s, so "Custom…" is one too, a fake one. `identical(option, _custom)` asks "is this that exact object?" (Python's `is`), so picking it opens the Custom box instead of choosing a language.
- **`late final`:** the Custom box's name field is created the first time it's used, when `widget` (and so the typed text) is available. Like `functools.cached_property` in Python.
- **Settings as JSON:** custom languages are saved as one setting, `{"qaa": "Klingon"}`, with `jsonEncode`/`jsonDecode` (Python's `json.dumps`/`json.loads`). If it's ever unreadable, the app ignores it rather than refusing to open.

## AI features: two apps from one codebase

(Since "Courses in both apps" below, the line moved: **only what uses Claude** is AI-only now. Making audio, pronunciation grading, courses and notifications are in both apps, and both have the same Android permissions.)

### The two apps

| | Plain app | AI app |
|---|---|---|
| For | Someone who doesn't want AI | You and your testers |
| Starts from | `lib/main.dart` | `lib/main_ai.dart` |
| Android flavor | `plain` (the default) | `ai` |
| App ID | `com.will.vocab_trainer.plain` | `com.will.vocab_trainer` (your original install, so your decks carried over) |
| Name | Vocab Trainer | Vocab Trainer AI |
| Claude (Create with AI, Course planner) | No | Yes |
| Azure (audio, grading), internet, microphone | Yes (since the courses rework) | Yes |

Dev builds add `.debug` to the ID and " (dev)" to the name, as before. Both can be installed side by side.

- **How the AI is kept out of the plain app.** All AI code is in `lib/ai/`. Nothing outside it refers to it except `main_ai.dart`, and `test/architecture_test.dart` fails if anything ever does. Dart's compiler only includes code that's reachable from the starting file, so none of it ends up in the plain app.
- **The plug-in point** is an `AddOn` (`lib/add_ons/add_on.dart`). The core app asks each add-on for home-screen buttons, extra button commands, a Settings section, and whether it wants to join a session. The plain app has no add-ons; the AI app has one, `AiAddOn`. Python comparison: pytest plugins.
- **Flavors** are Android's built-in way of making variants of one app. Each flavor can add files in `android/app/src/<flavor>/`, which are merged with `src/main/`. That's how only the AI app gets the internet and microphone permissions, and the microphone service.
- **What's shared:** the packages only the AI uses (`http`, `record`) are listed in the one `pubspec.yaml`, because Dart has no optional packages. Their code is left out of the plain app's Dart, and without the permissions they can't do anything.

### Running each one

- **VS Code:** Run and Debug panel, then pick **Vocab Trainer AI (dev)** or **Vocab Trainer (dev)** in the dropdown, then F5. (`.vscode/launch.json`.)
- **Terminal**, from `vocab_trainer/`:
  - AI: `flutter run --flavor ai -t lib/main_ai.dart --dart-define-from-file=ai_keys.json`
  - Plain: `flutter run` (or `--flavor plain`)
- If the flavor and the starting file don't match, the app stops at once with a message saying which file to use.

### AI: accounts and keys

You need two accounts, and to put their keys in `vocab_trainer/ai_keys.json`. That file is git-ignored; `ai_keys.example.json` shows the layout.

1. **Anthropic (Claude), for writing word lists.** Sign up at console.anthropic.com. It's separate from a Claude subscription, though you can use the same email.
   - Buy a few pounds of credit and leave **auto-reload off**, so the most you can spend is what's there.
   - Create an API key and paste it as `ANTHROPIC_API_KEY`.
2. **Azure AI Speech, for audio and pronunciation.** Sign up at portal.azure.com (it asks for a card to check who you are).
   - Create a **Speech** resource on the **Free (F0)** tier, in a region near you (e.g. UK South).
   - From its "Keys and Endpoint" page, paste **Key 1** as `AZURE_SPEECH_KEY` and the **region** as `AZURE_SPEECH_REGION`, written as in the portal's endpoint, e.g. `uksouth`.
   - The free tier gives about 500,000 characters of text-to-speech and 5 hours of speech recognition a month. It stops, rather than charging, when that runs out.
3. **Restart the AI app** after editing the file: the keys are built in when the app starts from scratch, so hot reload won't pick them up. Settings shows "Key added" for each (Claude under AI features, Azure under Audio). The plain app needs the Azure key too: build it with the same file.

Prices and allowances change; check them when you sign up. The keys end up inside every copy of the AI app you give out, so someone determined could dig them out. The limits above cap what that could cost. Before any public release, the keys move to a small server.

### Create with AI

1. **Ask:** the language (the same picker as Import, Custom… included) and what you'd like, e.g. "20 kitchen words for a beginner".
2. **Claude writes it.** The app sends Claude the request with a JSON schema (the API calls this "structured outputs"), which guarantees the reply is a clean list of prompt/answer pairs plus a deck name. (The first version forced Claude to fill in a "tool" instead; current models refuse that, with a 400 error.) Prompts are in **Your language** (Settings → Audio, English (UK) by default).
3. **Check it:** ✕ drops a pair. **Regenerate** asks again and shows Claude the old list so it writes a different one. **Change prompt** goes back with your request still there. **Import** carries on.
4. **Audio:** Azure reads every prompt and answer aloud with a natural voice for each language. The free tier makes about 20 clips a minute, so a 20-word list (40 clips) takes about 2 minutes. When Azure says "too many requests", the app waits and carries on.
5. **Saved** exactly like an import (same audio check, same folders), with the text kept and the cards marked `ai`.

### Pronunciation grading

Turn on **Grade my pronunciation** in Settings → Pronunciation grading (both apps). The first time, a pop-up explains how it works (listening, knowing you've finished, Azure's 0–100 score, the pass mark, your buttons winning) with **Turn it on** or **Not now**; then it asks for the microphone. The ⓘ beside the setting shows the same explanation any time. In a session:

| Moment | What happens |
|---|---|
| Your turn starts | The app listens (phone mic only, so Bluetooth headphones stay in music mode). "Listening…" |
| You start speaking | Wait-for-silence mode: the countdown stops, so it now waits for you to finish. (The countdown is how long you have to *start*.) |
| You stop for the "Silence before grading" time | The answer plays. In Press-a-button mode, a pause does nothing: press **Done speaking** (on screen, or the button you give it in Customise buttons). |
| Meanwhile | Your recording goes to Azure with the card's answer text; it scores 0–100. "Pronunciation 82 · counts as correct" (at or above the pass mark, 60 by default). |
| The answer has played | After about 1.5 s, the AI's grade counts. Press your own grade before then and yours counts instead (the AI's score is still saved beside it, to compare later). |

- **15 seconds** is the most it ever listens.
- **When it can't grade**, it says why and leaves grading to you: the card has no answer text (imported decks without the text column), the language has no real code, the microphone isn't allowed, or there's no internet.
- **With the screen locked**, Android only lets an app record while it shows a "microphone" notification. The AI app starts one (`MicService.kt`) for sessions with grading on, and stops it after.
- **How it hears you** (`speech_detector.dart`): the sound is cut into 20 ms slices, and a slice counts as speech when it's well above the room's background noise. Three slices in a row (60 ms) start "speaking", so a click doesn't count.

### The files

| File | What it does |
|---|---|
| `lib/app.dart` | Starts the app (both versions); was `main.dart`. |
| `lib/main.dart`, `lib/main_ai.dart` | The two starting files. |
| `lib/add_ons/add_on.dart` | The plug-in point. |
| `lib/ui/language_picker.dart` | The language box with Custom…, now shared by Import and Create with AI. |
| `lib/ai/ai_add_on.dart` | Plugs the AI features in. |
| `lib/ai/ai_keys.dart`, `ai_settings.dart`, `ai_settings_section.dart` | Keys, settings, and their Settings section. |
| `lib/ai/claude_client.dart` | Asks Claude for a list. |
| `lib/ai/azure_speech.dart` | Voices, text-to-speech, pronunciation scores. |
| `lib/ai/create_screen.dart`, `ai_card_source.dart` | Create with AI, and saving its cards. |
| `lib/ai/microphone.dart`, `speech_detector.dart`, `wav.dart` | Listening, finding speech, packaging it for Azure. |
| `lib/ai/pronunciation_grader.dart` | The grader's part in a session. |
| `android/app/src/ai/`, `src/plain/` | Each app's extra Android bits (permissions; the AI app's microphone service). |

### Dart ideas used here

- **Two `main`s:** a Dart app starts from whichever file you name with `-t`, like running `python app_ai.py` versus `python app.py`, where both import the same modules.
- **`String.fromEnvironment`:** a value fixed when the app is built (from `--dart-define-from-file`), a bit like reading an environment variable, except it's baked into the app rather than read when it runs.
- **Fake web servers in tests:** `MockClient` from package:http answers requests with whatever the test says, like `responses` or `unittest.mock` in Python, so the tests never go online or need keys.
- **Commands, not calls:** the grader never tells the session what to do directly; it sends `HoldTurn`, `EndTurn`, `AttemptScore` and `Grade` like any button would. So the session's rules stay in one place, and the grader can be tested with the real session controller.

## Course planner, stage 1: the chat and the overview

The full design is in `COURSE_PLANNER.md`. Stage 1 is the planning chat, Create overview, and the overview with its estimate and Accept. Nothing is generated yet.

### What it does

- A **Course planner** tab in a new navigation bar at the bottom (AI app only; the plain app has no bar).
- A chat with Claude about your goal, timeframe, pace and experience. The empty screen suggests what to say; Claude asks for whatever's missing, for as long as you like.
- **Create overview** (appears once Claude has replied; only you can press it): the course's title, description, pace, and decks (each with a projected word count, its mix of words and phrases, and instructions), plus **cost and time**.
- The chat then folds into a bar at the bottom ("Chat with Claude", with a chevron) that opens and closes.
- **Keep chatting** opens it; **Regenerate** asks for an updated overview if you've chatted since, or a different version if not; **Accept** settles the plan and lists its decks (writing their words is stage 2).
- **Effort** (the speed icon at the top): Quick, Balanced (default) or Thorough, per course. **⋮ → Start a new course** starts again; the old one is kept.

### Which file does what

| File | Job |
|---|---|
| `lib/ai/planner/planner_screen.dart` | Everything on screen, and what each button does |
| `lib/ai/planner/planner_store.dart` | Saves courses, chats and planned decks (its own three tables) |
| `lib/ai/planner/planner_client.dart` | Builds the two requests (chat turn, overview) and holds Claude's instructions |
| `lib/ai/planner/course_overview.dart` | The overview as data, and the schema Claude's reply must match |
| `lib/ai/planner/effort.dart` | Which model and effort each level uses |
| `lib/ai/planner/estimates.dart` | The cost and time estimates |
| `lib/ai/claude_api.dart` | New: the one place that sends anything to Claude (Create with AI uses it too), reads the reply, and works out what it cost |
| `lib/ui/home_tabs.dart`, `lib/add_ons/add_on.dart` | Core: the navigation bar, and the `tabs` an add-on can bring |

### How one chat turn flows

1. **Screen:** you press Send. Your text is saved to the course's chat, and shown.
2. **Client:** builds the request: the course's **system prompt** (Claude's instructions, written once when the course started and never changed), **every turn so far** (Claude's replies exactly as they arrived, including hidden "thinking" with its signature), the **model and effort** for the course's level, plus three switches: cache this conversation, fall back to another model if wrongly declined, and quietly leave out any old thinking that can't be used.
3. **API layer:** sends it to Anthropic, turns any failure into a plain message, and reads the reply: its content blocks, why it stopped, which model answered, and the tokens used (printed in VS Code's Debug Console with the cost).
4. **Store:** saves Claude's reply exactly as received, with the tokens used.
5. **Screen:** shows the reply's text.

If Claude can't answer, your message is taken back off the end of the chat and put back in the box, so the chat never has two of your turns in a row.

### Why "exactly as received", and never edited

Claude remembers nothing between requests, so every request carries the whole conversation. Current models also check that the earlier part of a conversation hasn't been changed: each piece of Claude's hidden thinking is signed, and the signature covers everything before it. Edit, reorder or delete an earlier turn (or change the system prompt) and the API rejects the request. So the planner only ever **adds to the end**, and stores Claude's replies byte for byte. The same habit keeps the **cache** working: the cache matches the conversation from the start, so an unchanged conversation is read back at about a tenth of the price, and only the new turn costs full price.

### Create overview and Accept

- **Create overview** adds your request ("write the course overview now", with the rules for it) as one more turn, and sends the conversation with a **schema**: the reply is guaranteed to be the overview as data. It's saved as a turn (so a later chat or Regenerate builds on it) and with the course.
- **Accept** marks the course accepted and copies its decks into their own table, ready for stage 2.

### The estimates

- **Planning so far:** the real cost, added up from the tokens each reply used.
- **Writing every deck's words:** for each deck, roughly how many tokens the request and reply will take (the rules, the course description, the words you already have in that language, ~25–40 tokens per card, and the thinking for the effort level), times the model's prices. A low end (the shared part cached, light thinking) and a high end (nothing cached, heavy thinking).
- **Audio:** two clips per card at about 20 a minute on Azure's free tier, and its share of the 500,000-character monthly allowance.
- Once real courses have been made, these guesses can be checked against what was actually used.

### The saved data

Three tables, created by the AI add-on (the plain app's database never has them):

- `ai_courses`: status (planning or accepted), effort level, the frozen system prompt, the latest overview.
- `ai_course_messages`: the chat, append-only, each turn's content as sent or received, and the tokens it used.
- `ai_course_decks`: after Accept, each planned deck: position, title, topic, target words, mix, instructions, status.

## Course planner, stage 2: writing the decks' words

### What it does

- **Accept** now starts Claude writing every deck's words, **one deck at a time, first to last**, in the background. The screen shows the course: its description in a bubble (tap to expand), progress ("3 of 8 decks done"), what writing has cost so far, and the decks with their status: *Waiting*, *Writing…*, *38 words*, or *Couldn't write it* with **Retry**.
- If the app is closed part-way, it carries on with the remaining decks the next time the planner opens.
- **Tap a deck** to see its words (answer large, prompt small), **✕** to drop one, how many duplicates were left out, and what it cost. **Edit deck** changes its word count or instructions (**Save**, or **Save and rewrite**); **Rewrite this deck** writes it again.
- Words are **text only** for now; audio is stage 3.

### Which file does what

| File | Job |
|---|---|
| `lib/ai/planner/course_writer.dart` | Writes a course's decks in order, applies the duplicate check, saves the words; carries on after a restart; Retry and Rewrite |
| `lib/ai/planner/deck_writer.dart` | The request that writes one deck, and the rules Claude follows |
| `lib/ai/planner/duplicates.dart` | The duplicate check (plain code, no AI) |
| `lib/ai/planner/course_deck_screen.dart` | One deck's words, Edit deck, Rewrite |
| `lib/ai/planner/planner_store.dart` | Now also saves each deck's words and what writing it cost |
| `lib/ai/planner/planner_screen.dart` | After Accept: the course view |

### How one deck gets written

1. **Course writer:** marks the deck *Writing…*, then gathers two lists: the answers on **every card you already have in the course's language** (from your decks), and the answers **already written for the course's other decks**.
2. **Deck writer:** builds one request (a single question, not a conversation), in this order:
   - **system:** the deck-writing rules (the same for every deck);
   - **① the course description and your existing words**: identical for every deck of the course, so it's marked for caching, and from the second deck on it's read back at about a tenth of the price;
   - **② the other decks' words** (changes every time, so it comes after the cached part);
   - **③ this deck:** title, topic, about how many words, the mix, its instructions;
   - **a schema:** the reply must be a list of words, each with `prompt`, `answer`, `kind` (word or phrase) and `guess` (new, rusty or known: Claude's guess at whether you know it, kept for stage 4's buttons).
   - The model and effort come from the course's level (Balanced: Sonnet, medium).
3. **Duplicate check:** each new answer is compared with both lists. Capitals, punctuation and the language's own leading article are ignored, so "La cuenta." matches "cuenta"; accents still count ("sí" isn't "si"). Articles are per language, because one language's article is another's word: Dutch "de" is "the", but Spanish "de nada" isn't "nada". Duplicates are **left out**; because decks are written first to last, it's always the later deck that loses the repeat.
4. **Store:** replaces the deck's words in one go (never half old, half new), marks it written, and records the tokens used and how many duplicates were left out.
5. If Claude can't write it, the deck is marked *Couldn't write it* with the reason, and the writer **carries on with the next deck**.

### The saved data

- New table `ai_course_words`: each word's deck, position, prompt, answer, kind and guess.
- `ai_course_decks` gains: the error (if writing failed), the model and tokens used, and how many duplicates were left out.
- The planner's tables upgrade themselves (version 1 → 2) the first time the new version opens.

## Course planner, stage 3: audio, and courses on Home

(Reworked in the next section: courses, audio-making and the course screen moved into the core app, and "deck groups" were replaced by real courses.)

### What it does

- **Generate** on a deck (in the course, or on the deck's screen) makes its audio. **Generate all** first asks "Make the audio for every deck?" with the number of decks and cards, the time (about 20 clips a minute on Azure's free tier) and the share of the monthly allowance; then it makes them one by one. While it runs, the button is **Stop generating**.
- Each deck shows where it's got to: *waiting for audio*, *making audio: 12 of 76*, *ready* (✓), or *audio failed* with **Retry**.
- It carries on **with the screen off**: a "Making your course's audio" notification shows which deck it's on. If the app is closed completely, it carries on the next time it's opened.
- **Stop generating** lets the current clip finish, throws that deck's half-made audio away (nothing half-made is ever saved), and empties the queue.
- Once a deck has audio it's a real deck, and its words are locked in the planner (the text would no longer match the sound). Change it from its screen on Home, like any deck.
- **Add to Home screen** puts the course on Home as one tile ("Barcelona in 3 weeks · 4 of 8 decks ready"). Tapping it opens the course: its description (tap to expand), then its decks with **Learn**, as on Home. Decks appear there as their audio is made; Home refreshes by itself.
- Until it's added, a course's decks stay off Home.

### Which file does what

| File | Job |
|---|---|
| `lib/ai/planner/course_audio.dart` | The audio queue: one deck at a time, Stop, carrying on after a restart; tells Home when a deck is ready |
| `lib/ai/audio_maker.dart` | Makes one deck's audio with Azure and saves it as a deck (shared with Create with AI) |
| `lib/ai/background_work.dart`, `android/.../WorkService.kt` | Keeps the app working with the screen off (a notification, and a partial wake lock: the screen sleeps, the processor doesn't) |
| `lib/add_ons/add_on.dart` | Core: a **deck group** (a titled set of decks, which can be hidden), and a way for add-ons to tell Home to reload |
| `lib/ui/decks_screen.dart` | Core: Home shows groups as one tile each, and opens a group's own screen |
| `lib/data/deck_library.dart` | Core: each import now has its own temporary folder, so two at once can't clear each other's files |

### How one deck's audio gets made

1. **Queue:** Generate marks the deck *waiting for audio* in the database (so the queue survives a restart). The audio queue takes the next waiting deck: courses in order, then first to learn.
2. **Notification:** the first time, it starts the Android service, which shows the notification and keeps the processor awake; each deck updates its text.
3. **Audio maker:** asks Azure for its list of voices once, picks one for your language (the prompts) and one for the deck's language (the answers), then reads every card aloud, one clip at a time, checking for Stop between clips.
4. **Saving:** the clips go through the normal import (the same check that every file plays), and become a deck.
5. **Linking:** the course's deck row now points at the real deck and is *ready*; Home is told, and reloads.
6. A failure (e.g. Azure says no) marks just that deck *audio failed* with the reason, and the queue carries on with the next.

### How the course gets onto Home (and the plain app knows nothing about it)

- The core app has a general idea, a **deck group**: a title, a line under it, a language, a list of deck ids, a description, and whether it's visible.
- The AI add-on turns each accepted course into a group: the decks that are *ready*, visible once "Add to Home screen" has been pressed.
- Home lists each visible group as one tile, doesn't list grouped decks on their own, and doesn't show hidden groups' decks at all. The plain app has no groups, so nothing changes there.

### The saved data

- `ai_courses` gains `on_home` (whether Add to Home screen has been pressed); the planner's tables upgrade to version 3.
- `ai_course_decks` uses its `deck_id` (the real deck, once made) and four more statuses: waiting for audio, making audio, ready, audio failed. If you delete the real deck from Home, the course deck goes back to needing audio.

## Courses in both apps, marks, progress and Edit course (stages 3b–5)

The biggest change so far. The line between the two apps moved: **the AI app is the plain app plus everything that uses Claude**, and nothing else. So courses, making audio with Azure, pronunciation grading and notifications are now in the core, in both apps.

### What it does

- **Home:** one **Add** button (Import a deck, Import a course, Make a course, and in the AI app Create with AI). Courses are one tile each, with a coloured border and dot: purple finished, blue more than 10 words ahead, green on today's goal (or up to 10 ahead), amber below today's goal, red more than 3 days' worth behind. A course's decks aren't listed on their own.
- **A course's screen:** a progress card (tap for the graph), About this course (ⓘ), **Learn** (the next words in course order, across decks) and **Review** (the course's due cards), **Generate all** / **Stop generating** while any deck needs audio, and the decks (each with its counts, or its audio state, or Generate). **⋮:** Edit title, Edit description, Pace and decks, Progress, Delete course, and in the AI app Edit course and Claude's brief.
- **Off track:** opening a course that's red, after its first week, shows "You've fallen behind", with Edit course (AI app), Change the pace or end date, or Not now (asks again in 3 days).
- **Make a course:** title, language, description, daily goal, end date, and decks from the ones you have in that language (reorder with ↑↓, or import one straight in). **Pace and decks** is the same form for an existing course; changing the pace starts the progress afresh from that day, so the colour reflects the new plan.
- **Import a course:** a folder with a folder per deck, numbered for the order ("01 Greetings"), and optionally `about.txt` for the description. A deck folder is like Import a deck, except a CSV with **only** `prompt_text,answer_text` works too: its cards are text only, and Generate makes their audio.
- **Cards can wait for their audio:** text-only cards can't be learned until Generate reads them aloud; the deck screen says how many are waiting. Each card is saved as soon as its audio is made, so **Stop keeps what's done**.
- **Keep the next deck ready** (Settings → Audio, on): opening a course, learning from it, or adding it to Home quietly makes the audio for the deck you're on and the next one.
- **Notifications:** asked for the first time audio is made; Settings → Notifications shows whether they're on and turns them on (or opens Android's page if it won't ask again).
- **Marks** (each card's ⋮ on a deck screen): I know this (greyed out, never drilled, counts as learned), To practise, To learn, Delete card. Claude's guesses come pre-ticked. (Reworked: see the next section.)
- **Planner:** the title is a list of its courses; Edit title in ⋮; the overview has **About this course** (for you) and **Claude's brief** (for Claude) with ⓘ and ✎; after Accept, the course shows as on Home, with **Add to Home screen**, which moves it out of the planner.
- **Edit course** (AI app): back to the planner with your progress report in the chat, Update overview, the revised plan (kept / rewritten / new / dropped), Accept changes.
- **Create with AI** now saves the list straight away as a text-only deck and makes its audio in the background (no waiting on that screen).

### Which file does what

| File | Job |
|---|---|
| `lib/data/course_store.dart` | Core: courses' SQL: their decks and order, pace, progress counts, when each word was learned |
| `lib/courses/course_progress.dart` | Core: the colour rules and the arithmetic behind them (pure Dart) |
| `lib/ui/core_screens.dart` | Core: builds the screens and hands them what they need; add-ons see it as `CoreUi` |
| `lib/ui/decks_screen.dart`, `course_screen.dart`, `progress_screen.dart` | Home, a course (`CourseView` is reused by the planner), the graph |
| `lib/ui/course_form_screen.dart`, `course_import_screen.dart`, `lib/import/course_folder.dart` | Make a course / Pace and decks; Import a course |
| `lib/ui/deck_screen.dart` | A deck: marks, greyed known cards, Generate, an add-on's header |
| `lib/speech/azure_speech.dart`, `deck_audio.dart`, `audio_queue.dart` | Azure (moved from the AI folder); one deck's missing audio; the queue, Stop, keep the next deck ready |
| `lib/scheduling/card_marks.dart` | I know this / Practise this / Don't know |
| `lib/support/notifications.dart`, `MainActivity.kt` | The notifications permission (asked through Android code) |
| `lib/grading/` | Pronunciation grading (moved from the AI folder), as a built-in add-on |
| `lib/ai/planner/plan_actions.dart` | Accept, Add to Home, Edit course, Accept changes, Delete |
| `lib/ai/planner/progress_report.dart` | The progress report Claude gets |
| `lib/ai/planner/deck_header.dart` | The planner's part of a deck's screen: instructions, Edit deck, Rewrite |
| `lib/ai/ai_add_on.dart` | Plugs the planner into the core's courses (notes, ⋮ items, deck header) |

### Why courses moved, and how the AI part plugs in

Once the plain app needed courses, keeping them in the AI folder would have meant two copies. So the core owns courses, and the AI add-on **decorates** them through a few hooks: a note under a deck while Claude is writing it (with Retry if it failed), items for a course's ⋮ menu (Edit course, Claude's brief), and a header on a deck's screen (its instructions, Edit deck, Rewrite). The planner shows a course it's still working on with the very same `CourseView` as Home, with its own header on top. In Python terms, it's a plugin adding entries to menus the framework already has, rather than the framework knowing about the plugin.

### How a course's Learn session picks its words

`newCardsInCourse` takes cards from the course's decks in order (`course_position`), each deck's cards in order, skipping cards with no audio and cards marked known, up to "cards per session". Before the session starts, "keep the next deck ready" makes sure the deck you're on and the next have their audio.

### How Edit course talks to Claude

1. **Edit course** writes the progress report (from the real data: reviews, marks, dates) and adds it to the chat as your turn, marked "progress report". The course's status becomes *replanning*.
2. **Your next message** goes with it: the Messages API wants your turns and Claude's to alternate, so two of yours in a row are joined into one turn (each as its own block of text). A turn on its own is sent exactly as saved, so older chats are untouched.
3. **The cache:** the whole chat is saved on the phone, so nothing is lost when you come back days later. Anthropic's cache lasts minutes, so that first request pays full price for the chat once; later ones are cached again.
4. **Update overview** asks for a revised plan with a schema in which each deck names the existing deck it is (or 0 for new) and whether to rewrite it. It's saved as a **draft**, so the plan in use (and its brief) stays until you accept.
5. **Accept changes** applies it. A rewrite deletes the deck's cards you haven't learned and has Claude write that many fewer words, listing the kept ones so they aren't repeated.

### The saved data

- Core database version 4: `courses`; decks gain `course_id`, `course_position`, `audio_queued`, `audio_error`; cards gain `mark` and `marked_at`. A text-only card has empty audio paths.
- Planner version 4: `ai_courses` gains `course_id`, `title` and `draft_json`; its deck statuses are only about writing now. Your accepted courses were moved into the core when this version first opened (decks in order; words not voiced yet became text-only cards, with Claude's guesses as marks), and the planner's own word table was dropped.

### Dart and Flutter ideas used here

- **CustomPainter** (the graph): you get a canvas and draw lines and text yourself, like matplotlib's lower-level drawing calls, instead of using a charting package.
- **A pop-up owns its text controller:** a `StatefulWidget` dialog creates its controller and disposes it when the dialog is gone. Disposing it as soon as the answer comes back breaks the closing animation (a test caught this).
- **Popup menu values can't be null:** a menu item whose value is null counts as "nothing chosen", so the planner's list uses course ids, with -1 for New course.
- **`typedef AiException = ServiceException`:** a second name for the same class, so the AI code kept its old name while the core uses the new one.
- **`ValueNotifier` as a doorbell:** the AI add-on rings one when a deck is written; Home and course screens listen and reload.

## "To practise" reworked, trials, and the planner's chat (2026-10-07)

### What changed

- **To practise** words now come up when you learn the deck they're in, like any other word. Get one right the first time and it's learned there and then: no repeats in 1 and 10 minutes, its first review a few days later, and it counts towards your goal. Get it wrong and it's learned like a new word. A session shows "To practise: get it right and it's learned" above such a card; a deck screen labels it "to practise"; a course's deck shows how many are left.
- **Claude only ever marks words "to practise"**, never "I know this" (that's yours to decide). If you aren't a beginner, Claude explains how this works in the chat, and the course description says some words are marked to practise, and why.
- **The card menu** reads I know this / To practise / To learn / Delete card.
- **No deadline:** Claude suggests a 2-week trial course instead of pushing for one, then you edit the course and tell it what worked.
- **Claude asks about dialect** when what you learned differs from where you're going.
- **Keep chatting after an overview:** Claude talks rather than pasting the overview back. (On "Agro Business", "scale it down to 2 weeks" got the whole overview back as raw data: Claude copying its previous turn. If it ever happens again, the app treats such a reply as the new overview.)
- **The planner's ⋮** has Edit description, and Edit course for an accepted course not on Home yet.
- **More or fewer to practise:** ask Claude through Edit course; on Accept changes it re-chooses which words not learned yet are to practise (the words stay).
- **Home's language list** counts courses (and decks outside one).
- **Silence before grading:** 3 s by default, up to 10 s; the listening limit stretches to match.

### Why the old way went wrong

A "Practise this" card used to get a Hard answer recorded the moment its audio was made. So whole decks you hadn't started became due for review together; they counted as learned straight away; and the progress goal line started from Claude's guesses and climbed from there, so the course looked like finishing early. Claude also marked some words "I know this", which quietly took them out of the course.

### How it works now

- **Two schedulers** (`lib/session/review_recorder.dart`): FSRS with the usual learning steps, and one with none. A "to practise" card answered right for the first time goes through the second, which sends it straight to review. Like having two config dicts in Python and picking one per call.
- **Database version 5** (`lib/data/database.dart`) repaired what was already on your phone: the recorded Hard answers were deleted (those cards are new again, waiting for their deck); Claude's "known" guesses became "to practise" (told apart from yours because a guess was saved at the same moment as its card); and every course's progress is counted afresh from today.
- **Claude's instructions** (`planner_client.dart`) changed: the trial, dialect, explaining "to practise", and talking (not pasting) after an overview. A course's instructions are frozen when it starts, so these apply to **courses started from now on**. For older courses, the "talk, don't paste" part also rides along as a short note from the app on each chat message after an overview, so it works there too.
- **Re-choosing words to practise** (`course_writer.dart`, `deck_writer.dart`): a revised plan can mark a deck `remark`. On Accept changes the deck waits ("remark"), and the writer sends Claude the brief and the deck's words not yet learned or known; Claude returns the ones to mark; the rest become "to learn". If it fails, it tries again the next time the planner opens the course.

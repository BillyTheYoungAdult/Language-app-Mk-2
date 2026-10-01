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

### Dart and Flutter ideas used here

- **Widgets** are the building blocks of the screen. A `StatelessWidget` just draws its inputs. A `StatefulWidget` also has memory (a `State` object) that survives redraws, and calling `setState()` tells Flutter to redraw it.
- **`initState()` / `dispose()`** are a stateful widget's setup and teardown, like `__enter__` and `__exit__` in a Python context manager. The probe starts and stops its listeners there.
- **`ChangeNotifier`** is Flutter's simple observer pattern: an object keeps a list of callbacks and calls them on every change. `ListenableBuilder` redraws part of the screen whenever it's notified.
- **`async` / `await`** work like Python's `asyncio`. A `Future` is Dart's equivalent of an awaitable.
- **Enums with data:** `ProbeChannel` carries a short label for each value, like a Python `Enum` whose values are tuples.
- **Overriding:** `ProbeAudioHandler` extends audio_service's `BaseAudioHandler` and replaces methods such as `click()` and `play()`, just like subclassing in Python.

# CLAUDE.md

Project memory for Claude Code. The design below was agreed in a claude.ai chat before any code existed. If something here needs to change, talk it through with me first, then update this file.

**Status:** steps 0–5 and 5b done (probe in `lib/probe/`; data and import in `lib/data/`, `lib/import/`; session player and grading in `lib/session/` + `lib/audio/`; FSRS, queues and workload in `lib/scheduling/`; screens in `lib/ui/`). Roadmap steps 0–6 done (button mapping in `lib/controls/`). Debug values are off. AI steps AI-0 to AI-3 built (see "Two apps" and "AI features"); Create with AI works with real keys, grading not yet tried. Course planner (design in `COURSE_PLANNER.md`): stages 1–5 work on the phone (the plain app not tried yet); the "to practise" rework, 2-week trials and re-choosing words to practise are built, not yet tried. Untested: the lock-screen "Card N of M" display (the Jelly Star hides lock-screen notifications).

## What we're building

A hands-free vocabulary trainer for Android that works like a tape player. It plays a prompt, I answer out loud, it plays the answer, and I grade myself with my headphone buttons. FSRS spaced repetition decides when each card comes back.

- The MVP runs on audio files that I record or find online (a separate "admin"/content-creator role may come later).
- Single local user: no accounts, no backend. Sessions work fully offline.
- Android only. iOS is out of scope for now.
- **Two apps from one codebase:** the plain app (no Claude: a base for someone who doesn't want LLMs) and the AI app (plain + everything that uses Claude, for me and testers). See "Two apps".

## Working with me

- I'm new to Dart and Flutter but know Python. Explain new Dart/Flutter concepts briefly, with a Python analogy where one fits, and explain the why behind design choices.
- Work in small steps that each run on my phone, and tell me exactly how to test each one on the device.
- Propose a plan before multi-file changes. Ask before adding a package.
- No emulator (my laptop can't run one). I test on a physical Android phone (Unihertz Jelly Star) over wireless debugging.
- I usually run the app myself (F5 or `flutter run`) for hot reload. Check your own work with `flutter analyze` and `flutter test`.

## Commands

Run these from `vocab_trainer/` (the Flutter project sits one level below the repo root).

- `flutter devices`: check the phone is connected
- `flutter run --flavor ai -t lib/main_ai.dart --dart-define-from-file=ai_keys.json`: the AI app. `flutter run --dart-define-from-file=ai_keys.json` is the plain app (`--flavor plain`, the default; it reads only the Azure key). In VS Code, F5's dropdown has both.
- `flutter analyze`: static checks, keep clean
- `flutter test`: unit tests, run on the laptop
- `flutter pub add <package>`: add a dependency (check pub.dev for the current version)
- `flutter build apk --release --flavor plain` (or the AI app's flavor, `-t` and keys file as above): an installable APK, signed with the upload key via `android/key.properties` (git-ignored; see NOTES.md, "Signing"). App IDs: AI `com.will.vocab_trainer` (my original install), plain `com.will.vocab_trainer.plain`; debug builds add `.debug` and " (dev)" to the name.

## Terminology

- **Card**: one prompt/answer pair of audio files (a word or a phrase). Always say "card".
- **Session**: one listening run through the day's queue.
- **Command**: an abstract input to the player (`PlayPause`, `Replay`, `Grade`).
- **Command source**: anything that produces commands (buttons, voice, later an AI grader).
- **Review**: one graded attempt at a card, stored as a row in `reviews`.

## Session player (state machine)

| State | Play/pause | Volume up | Volume down |
|---|---|---|---|
| Prompt playing | Pause/resume | Ignored | Ignored |
| Your turn to answer | Play the answer | Ignored | Ignored |
| Answer has played | Replay the answer | Correct, next card | Wrong, next card |

- While the answer audio is playing, play/pause pauses/resumes it.
- A double-press of play/pause replays the whole card.
- Grades only count once the answer has played, so stray presses do nothing. Exception: the "Grade at any time" setting (off by default) lets grades from any input count at any point in a card. Tapping the greyed-out grade buttons offers to turn it on (and says it can be turned off in Settings).
- Auto-play (ON by default): "your turn" is a countdown (default 4 s, adjustable), then the answer plays. Pressing play skips the wait.
- Android sends headset buttons to the active media session, so a session must hold an `audio_service` media session (playing or paused) to receive them.

## Architecture

Three roles, kept strictly separate:

```dart
sealed class Command {}
class PlayPause extends Command {}
class Replay extends Command {}
class Grade extends Command {
  final Rating rating;    // from package:fsrs
  final InputMethod via;  // which input produced the grade
  Grade(this.rating, this.via);
}
enum InputMethod { button, voice, ai }

abstract class CommandSource {
  Stream<Command> get commands;
}
```

1. **Command sources** turn raw signals into commands. They never change the session directly (the AI grader also *reads* the session, to know when it's your turn).
2. **Commands** are plain data. They don't do anything. For automatic graders there are also `HoldTurn` (stop the countdown: still answering), `EndTurn` (play the answer now; also the "Done speaking" button), `AttemptScore(cardId, score)` (saved as the review's `ai_score`, whoever grades) and `Grade(..., forCard:)`.
3. **One handler**: `SessionController.handle(Command)` owns all session state and uses an exhaustive `switch`. All active sources are merged into one stream (`StreamGroup.merge` from package:async).

- Cards arrive through a `CardSource` abstraction (folder import; in-app recording later), or as text-only cards made in the app (`DeckLibrary.createTextDeck`: Create with AI, the course planner) whose audio Generate makes.
- Keep `SessionController` and scheduling in pure Dart, with audio playback behind a small interface, so they can be unit-tested with fake sources and a fake player.
- The microphone layer was built for the pronunciation grader (`lib/grading/microphone.dart`, both apps); voice commands should reuse it.

## Two apps

- Android flavors `plain` and `ai` (`android/app/build.gradle.kts`), with starting files `lib/main.dart` and `lib/main_ai.dart`; both call `runVocabApp` in `lib/app.dart`.
- **Everything that uses Claude lives in `lib/ai/`.** Nothing else refers to it except `main_ai.dart`; `test/architecture_test.dart` enforces this. Everything else is in both apps: courses, making audio (Azure TTS), pronunciation grading, notifications.
- The core offers a plug-in point, `AddOn` (`lib/add_ons/add_on.dart`): Add-menu items, tabs, extra button-mappable commands, a Settings section, joining sessions (`SessionAddOn`), and hooks into courses (deck notes, ⋮ items, a deck-screen header). Both apps run with `GradingAddOn` (`lib/grading/`); the AI app adds `AiAddOn`. Add-ons reach core screens through `CoreUi` (`lib/ui/core_screens.dart`).
- Both flavors have the same Android code and permissions (`src/main/`): internet, notifications, microphone; `WorkService` (audio-making with the screen off) and `MicService` (grading with the screen locked).
- Keys: `vocab_trainer/ai_keys.json` (git-ignored; layout in `ai_keys.example.json`), built in with `--dart-define-from-file`; only constants the code reads are compiled in (checked: the plain APK has no Claude key). Testers' copies contain them, so keep spending capped.

## Data model

- **decks**: id, name, language_code, in_review_all, course_id + course_position (nullable: a deck in a course), audio_queued (0 or when queued) + audio_error.
- **cards**: id, deck_id, prompt_audio_path, answer_audio_path ('' while text-only, waiting for Generate), prompt_text, answer_text (nullable), language_code (BCP-47, e.g. `fr-FR`), source (`import` | `recorded` | `ai`), FSRS state, mark (`known` | `practise` | null) + marked_at, created_at.
- **courses**: title, language_code, description, on_home, daily_goal, end_date, base_date + base_learned (progress counted from), snoozed_until.
- **reviews**: id, card_id, rating, reviewed_at, input_method, ai_score (nullable, future). One card has many reviews. Never store history as a list inside a card.
- Log every review from day one. It powers the per-card history strip, later FSRS parameter optimisation, and checking AI grades against mine.
- Keep the text fields even though imported cards leave them blank: AI TTS and pronunciation grading need them.
- Copy imported audio into the app's documents directory (`path_provider`) and store paths relative to it.

## Scheduling

- FSRS via the `fsrs` package: correct → `Rating.good`, wrong → `Rating.again`. The AI grader may later use all four ratings.
- Desired retention 0.9 and the default learning steps (1 min, 10 min), so failed cards come back within the same session.
- For testing, `debugShortSteps` in `lib/scheduling/card_scheduler.dart` shrinks the steps to 10 s / 30 s. It's off; a test checks it stays off.
- In a session, a card due again within 20 min (a wrong answer, or a new card's learning step) comes back; when nothing else is left it plays early rather than waiting.
- **Learn vs Review, sessions of N cards, a workload warning** (step 5b, replacing the old new-cards-per-day cap):
  - **Review** = cards already seen that are due, in the "Review order" setting (most overdue first by default; or shuffled; or hardest first by FSRS difficulty). **Learn** = never-seen cards of one deck, in import order, or of a course, in course order. Cards without audio, or marked known, are never played.
  - **One language at a time:** the home screen shows the language picked from its title dropdown (which counts each language's courses, and decks outside one; grouped by base language: `fr`, `fr-FR`, `fr-CA` are all French; the choice is remembered). Home: "Review · N due" for that language's decks, "Learn · N" on each deck. Deck screen: both, for that deck.
  - **"Include in Review"** switch per deck (DB column `decks.in_review_all`, version 3): excluded decks are left out of the home screen's Review and of the workload count, but can still be reviewed from their own screen.
  - Each session takes up to N cards (setting "cards per session", default 10); cards coming back within the session don't count towards N. The end screen offers "Review/Learn N more" and shows new words learned, words reviewed, and answers correct/wrong.
  - **Continuous review** (setting, off by default): Review takes everything due instead of N. On the 3rd home-screen Review in a row, a pop-up offers to turn it on; "No thanks" stops the offer until the app is reopened.
  - **Workload check** (Learn only): reviews due by the end of today (incl. overdue), tomorrow, +2 and +3 days, **in that deck's language only, not counting decks left out of Review**. If any reaches the threshold (setting, default 50; "at or above"), warn when tapping Learn and at the end of a Learn session. **⋮ → Week ahead** charts the same count over 7 days for the home screen's language.
  - The message: "Just to let you know before you start learning even MORE words, you're already set to review X by the end of the day / tomorrow / ...". Options: "Yes, I'm fine with that" (closes it; if it appeared on tapping Learn, the session starts; after a session, "Learn more" then won't ask again), "On second thought, I'll learn some more later" (cancel), "Please don't show me this again" (turns the warning off; re-enable in Settings).
  - Settings: warning on/off, warning threshold, cards per session.
  - For testing, `debugLowWarningThreshold` in `lib/data/settings.dart` drops the default threshold to 5. It's off; a test checks it stays off.

## Courses (both apps; AI planning in `COURSE_PLANNER.md`)

- A course = decks in order + daily goal + optional end date; one Home tile, coloured by progress (`lib/courses/course_progress.dart`): purple finished, blue >10 ahead, green on today's goal (≤10 ahead), amber below today's goal, red >3 days' worth behind. Learned = answered once, or marked known. Pace changes rebase progress to today.
- Made by hand (Add → Make a course; ⋮ → Pace and decks) or imported (a folder of deck folders in name order, optional `about.txt`; a CSV with only the text columns makes text-only cards).
- Course screen: progress card → graph, About (ⓘ), Learn/Review, Generate all / Stop, decks; ⋮ Edit title/description, Pace and decks, Progress, Delete (+ add-ons' items). Off-track pop-up: red, after day 7, "Not now" snoozes 3 days.
- Audio (`lib/speech/`): a saved queue, one deck at a time, each card saved as made (Stop keeps them); a notification while working (permission asked the first time). "Keep the next deck ready" (on): makes the deck you're on and the next.
- Card ⋮: I know this (greyed, never drilled, counts as learned) / To practise (comes up in its deck like any word; right first time = learned, skipping the learning steps; `ReviewService`) / To learn / Delete. Once answered, only known ↔ drill again. Claude's guesses only ever mark "to practise".

## Controls: default mapping plus user remapping

A press can reach the app on four channels; the controls probe (`lib/probe/`) logs all of them:

1. Media button events via `audio_service` (play/pause, next, previous)
2. Remote-volume callbacks (`RemoteAndroidPlaybackInfo` + `androidAdjustRemoteVolume`)
3. System volume level changes (fallback: read the direction, then restore the level)
4. Key events while the app is in the foreground

- **Defaults:** volume up = correct, volume down = wrong, play/pause = pause/continue.
- **"Customise buttons"** (roadmap step 6): the app asks me to press the button I want for each command in turn and saves the result. No mapping is hard-coded beyond the defaults, which also settles the old double-press-vs-replay question: the user decides.
  - Mappable: Play/pause, Correct, Wrong, Replay card. Replay is on-screen only by default; the wizard offers it with an "I don't need this" button (explains it stays on screen).
  - A "button" is a physical button (play/pause, next, previous, volume up/down) plus a single, double or triple press.
  - Intro message before the 1st and 2nd sessions (in case it was skipped) explaining the defaults and pointing to Settings → Customise buttons; not shown again once that screen has been opened.
  - "Map commands" walks through all four; a press only clashes with commands already set in the walk (later ones get set anyway), and nothing is saved until the walk ends. "Change" on one command clashes with all others.
  - "On-screen buttons only" (off by default): headphone/phone buttons do nothing in sessions and volume keys aren't captured.
  - Screens claim the shared media session with a lease (`AppAudioHandler.activate` returns it); only the current lease can release it, because Flutter disposes a replaced screen *after* its replacement has started.
- The wizard must handle a button that never arrives (time out and suggest another), refuse duplicate assignments, and offer "reset to defaults". On-screen controls always work.
- A mapped double-press delays that button's single press (~400 ms) while waiting for a second press. Only wait when a double-press of that button is mapped.
- Merge near-simultaneous signals from different channels into one press (with the app on screen, a volume key arrives on channels 2 and 4).
- Volume keys while capturing (channel 2): a tap sends `raise`/`lower` then `same` a few ms later; a hold sends one, then repeats every ~50 ms after ~250 ms, then `same` on release. `same` = key released. Ignore repeats so a hold counts once.
- Remote volume side effect: the hardware volume keys stop changing loudness during a session, so loudness is set beforehand or in-app: a small 🔊 button on the session screen (shown only while the keys are captured) hands them back as normal volume keys for the rest of that session, tap again to undo, with a bubble saying which mode is on. Only capture them when they're mapped.
- Android can't tell which device sent a media button, so one mapping applies to whatever is connected.
- Probe findings per device are in `NOTES.md`.

## Phase 2: voice commands

- Vosk in grammar mode, listening only for the user's chosen command words. Several community Flutter forks exist; pick the best-maintained one at the time.
- Enrolment (in the setup wizard): say each word 3 times. Check each is recognised and no two are confused, calibrate strictness, and suggest another word if one fails.
- Command words must be real words in the recogniser's language and unlike anything in the target language.
- Mic: phone mic by default; the headset mic is opt-in (on Bluetooth it switches to call mode: mono, call-quality playback; wired is fine). Reuse grading's microphone layer and `MicService` (screen-locked listening, green mic indicator).
- A later experiment, not first: voice templates (query-by-example keyword spotting).

## Speech: Azure (both apps)

- Making audio: Azure neural TTS reads each prompt (in "Your language", Settings → Audio, default en-GB) and answer. The free tier makes ~20 clips a minute; 429s are waited out. Sessions stay offline.
- **Pronunciation grading** (Settings → Pronunciation grading, off by default; the first time it's turned on, "How pronunciation grading works" pops up with "Turn it on" / "Not now", then it asks for the mic; an ⓘ on the setting shows the same explanation any time): during "your turn" it records with the phone mic (16 kHz PCM; Bluetooth stays out of call mode), a loudness-based detector finds speech, Azure pronunciation assessment scores it 0–100 against `answer_text`, at or above the pass mark (default 60) = correct.
  - "When you've finished answering": **Wait for silence** (default; "Silence before grading" 0.5–10 s, default 3 s; the countdown is the time to *start* speaking, held once you do) or **Press a button** ("Done speaking", on screen or mapped in Customise buttons; held from the start). 15 s maximum either way (silence + 10 s if that's longer).
  - The AI grade is applied ~1.5 s after the answer has played; a button grade before then wins (the AI score is saved with it). No answer text, no real language code, no mic or no network: it says so and grades nothing.
## AI features (the AI app only, `lib/ai/`)

- **Create with AI** (Add menu): language + request → Claude (`claude-sonnet-5-5`, Messages API with structured outputs `output_config.format`, effort `low`, `fallbacks: "default"`; this model rejects forced `tool_choice`) writes pairs → check screen: ✕, **Import**, **Regenerate** (tells Claude not to repeat the list), **Change prompt** → saved as a text-only deck (`source: ai`), its audio made in the background.
- Move the keys behind a small server proxy before any public release.
- **Course planner** (goal chat → plan → decks): its own design file, `COURSE_PLANNER.md`.
- Multi-turn requests must be append-only: replay each assistant turn's content exactly as received (thinking blocks included) and keep the system prompt frozen per conversation, or current models reject the history.

## Roadmap

- [x] 0. Project runs on the phone (Flutter's default counter app, via wireless debugging)
- [x] 1. Controls probe: debug screen logging every button channel, screen on and locked
- [x] 2. Data layer + import: folder of audio files + CSV manifest (prompt_file, answer_file, prompt_text, answer_text)
- [x] 3. Session player: state machine with play/pause only; background playback via `audio_service` + `just_audio`
- [x] 4. Grading via the mapped buttons + review logging
- [x] 5. FSRS scheduling, daily queue, settings (auto-play, countdown, new cards per day)
- [x] 6. "Customise buttons" wizard (default mapping + press-to-assign, built on the probe's listeners)
- Done since the roadmap (see NOTES.md): audio format check at import with "Tell the developer" (email for now; automatic once there's a server; the address in `lib/support/developer_report.dart` is a placeholder); languages on the home screen and in import (common list + a guess from the deck name + "Custom…": a name and optional code, remembered in the `custom_languages` setting; with no code it gets a private-use code qaa–qtz); Include in Review; review order; continuous review; Week ahead chart; per-card history strip; session summary; courses in both apps (made, imported or planned), progress colours and graph, marks, keep the next deck ready, notifications.
- Later: **animations** (a short animation and sound when a card is graded correct, and elsewhere). Hooks left for it: the controller's `correctCount`/`wrongCount` change on every grade (the session screen can react); the chart's `_Bar` and the deck screen's `_HistoryStrip` are small separate widgets that can become animated ones.
- Later: iOS, before the native-plugin features (recording, voice, mic). Needs a Mac (Xcode) or a cloud build service; the borrowed Mac (Intel, Sonoma) is capped at Xcode 16.2. Sharing with friends needs a paid Apple Developer account (TestFlight); without it, only 7-day test installs (Xcode, or AltServer from Windows). Start with the controls probe on a real iPhone: iOS likely can't capture the volume keys, and turns headphone double/triple presses into next/previous itself. Folder import needs an iOS replacement for saf_util/saf_stream.
- AI steps: [x] AI-0 two apps; [x] AI-1 Claude writes a list; [x] AI-2 audio + save; [x] AI-3 pronunciation grading. Built in one go; next is troubleshooting on the phone with real keys.
- Later: voice commands + mic choice; in-app recording; headphones as the controller while sound plays from the speaker or a car (its steering-wheel buttons send the same media commands); review-reminder notifications.

## Planned packages

In use: `audio_service`, `just_audio`, `volume_controller` (probe channel 3), `sqflite` (chosen over drift: plain SQL, no code generation; tests use `sqflite_common_ffi`), `path_provider`, `path`, `csv`, `saf_util` + `saf_stream` (folder import via Android's Storage Access Framework, chosen over `file_picker`, which can't read a picked folder on Android 11+), `fsrs`, `async`, `url_launcher`, `device_info_plus`, `package_info_plus`, `http` (Azure; Claude in the AI app), `record` (microphone). Later: a Vosk plugin.

## Audio sources

Lingua Libre (openly licensed word recordings) and Tatoeba (sentence audio). Check licences before sharing the app.

## Maintaining this file

Tick off roadmap steps as they're done. Keep this file under 200 lines; once a section is obvious from the code, trim it. If any of these instructions seem constricting, ask whether you may change them. If any of these instructions become restrictive, please ask for permission to change them. 

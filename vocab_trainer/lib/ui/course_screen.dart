// A course: how it's going (in its progress colour), what it's about, Learn
// (the next words, in course order) and Review, Generate all while any deck
// still needs audio, and its decks. The ⋮ menu edits its title, description,
// pace and decks, shows the progress graph, and deletes it; add-ons add
// their own items (the AI app's "Edit course").
//
// CourseView is the part below the title bar, so the AI app's planner can
// show a course it's still working on in the same way. Opening a course on
// Home also checks whether it has fallen behind, and if so offers to change
// it.

import 'dart:async';

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';
import '../courses/course_progress.dart';
import '../data/course_store.dart';
import '../data/languages.dart';
import '../data/models.dart';
import '../scheduling/study_queues.dart';
import '../speech/audio_estimate.dart';
import 'core_screens.dart';
import 'course_form_screen.dart';
import 'course_look.dart';
import 'progress_screen.dart';
import 'text_dialog.dart';

class CourseScreen extends StatefulWidget {
  const CourseScreen({super.key, required this.screens, required this.courseId});

  final CoreScreens screens;
  final int courseId;

  @override
  State<CourseScreen> createState() => _CourseScreenState();
}

class _CourseScreenState extends State<CourseScreen> {
  CoreScreens get _screens => widget.screens;
  Course? _course;
  List<MenuAction> _actions = [];

  /// Bumped to make the view below reload after a change made here.
  int _version = 0;

  @override
  void initState() {
    super.initState();
    _load(firstTime: true);
  }

  Future<void> _load({bool firstTime = false}) async {
    final course = await _screens.courses.course(widget.courseId);
    final actions = course == null
        ? <MenuAction>[]
        : [
            for (final addOn in _screens.addOns)
              ...await addOn.courseActions(course),
          ];
    if (!mounted) return;
    setState(() {
      _course = course;
      _actions = actions;
      _version++;
    });
    if (firstTime && course != null && course.onHome) {
      // Quietly get the deck you're on, and the next, ready to play.
      if (_screens.settings.keepNextDeckReady) {
        unawaited(_screens.audio.keepAhead(course.id));
      }
      await _warnIfBehind(course);
    }
  }

  /// The off-track message: behind by more than 3 days' worth, after the
  /// first week, and not put off with "Not now" lately.
  Future<void> _warnIfBehind(Course course) async {
    final summary = await summarise(_screens, course);
    final p = summary.progress;
    if (!p.shouldWarn(DateTime.now()) || !mounted) return;
    final needed = p.neededPerDay;
    final goal = p.dailyGoal!;
    final behindActions = [
      for (final action in _actions)
        if (action.offerWhenBehind) action,
    ];
    final choice = await showDialog<Object>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('You\'ve fallen behind'),
        content: Text(
          'You\'re about ${p.behindBy} words behind your goal of '
          '${formatGoal(goal)} new words a day.'
          '${needed != null && course.endDate != null ? ' To finish by ${shortDate(course.endDate!)}, you\'d need about ${needed.ceil()} a day from now.' : ''}'
          '\n\nWould you like to change the course so it fits?',
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          for (final action in behindActions)
            TextButton(
              onPressed: () => Navigator.of(context).pop(action),
              child: Text(action.label),
            ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('pace'),
            child: const Text('Change the pace or end date'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('later'),
            child: const Text('Not now'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case MenuAction action:
        await action.run(context);
        await _load();
      case 'pace':
        await _editCourse(course);
      default:
        // "Not now", or dismissed: not again for 3 days.
        await _screens.courses.snooze(
          course.id,
          DateTime.now().add(const Duration(days: 3)),
        );
    }
  }

  Future<void> _editTitle(Course course) async {
    final title = await editText(
      context,
      title: 'Course title',
      initial: course.title,
    );
    if (title == null) return;
    await _screens.courses.setTitle(course.id, title);
    await _load();
  }

  Future<void> _editDescription(Course course) async {
    final text = await editText(
      context,
      title: 'About this course',
      initial: course.description,
      multiline: true,
      allowEmpty: true,
    );
    if (text == null) return;
    await _screens.courses.setDescription(course.id, text);
    await _load();
  }

  Future<void> _editCourse(Course course) async {
    await _screens.open(
      context,
      (_) => CourseFormScreen(screens: _screens, course: course),
    );
    await _load();
  }

  Future<void> _delete(Course course) async {
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${course.title}"?'),
        content: const Text(
          'Its decks can go with it (their cards, history and audio too), or '
          'stay as decks of their own on Home.',
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop('all'),
            child: const Text('Delete the course and its decks'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('keep'),
            child: const Text('Delete the course, keep its decks'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (choice == null) return;
    if (choice == 'all') {
      for (final deck in await _screens.courses.decks(course.id)) {
        await _screens.library.deleteDeck(deck.id);
      }
    }
    await _screens.courses.delete(course.id);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final course = _course;
    return Scaffold(
      appBar: AppBar(
        title: Text(course?.title ?? ''),
        actions: [
          if (course != null)
            PopupMenuButton<void>(
              itemBuilder: (_) => [
                PopupMenuItem(
                  onTap: () => _editTitle(course),
                  child: const Text('Edit title'),
                ),
                PopupMenuItem(
                  onTap: () => _editDescription(course),
                  child: const Text('Edit description'),
                ),
                for (final action in _actions)
                  PopupMenuItem(
                    onTap: () async {
                      await action.run(context);
                      await _load();
                    },
                    child: Text(action.label),
                  ),
                PopupMenuItem(
                  onTap: () => _editCourse(course),
                  child: const Text('Pace and decks'),
                ),
                PopupMenuItem(
                  onTap: () => _screens.open(
                    context,
                    (_) => ProgressScreen(screens: _screens, course: course),
                  ),
                  child: const Text('Progress'),
                ),
                PopupMenuItem(
                  onTap: () => _delete(course),
                  child: const Text('Delete course'),
                ),
              ],
            ),
        ],
      ),
      body: course == null
          ? const Center(child: CircularProgressIndicator())
          : CourseView(
              screens: _screens,
              courseId: course.id,
              version: _version,
            ),
    );
  }
}

/// Everything a course view shows.
class _CourseData {
  const _CourseData({
    required this.summary,
    required this.decks,
    required this.progress,
    required this.notes,
  });

  final CourseSummary summary;
  final List<Deck> decks;
  final Map<int, DeckProgress> progress;

  /// Add-ons' notes on decks (e.g. "Claude is writing it…").
  final Map<int, DeckNote> notes;
}

class CourseView extends StatefulWidget {
  const CourseView({
    super.key,
    required this.screens,
    required this.courseId,
    this.header,
    this.version = 0,
  });

  final CoreScreens screens;
  final int courseId;

  /// Shown at the top (e.g. the planner's "Add to Home screen").
  final Widget? header;

  /// Changing it makes the view reload.
  final int version;

  @override
  State<CourseView> createState() => _CourseViewState();
}

class _CourseViewState extends State<CourseView> {
  CoreScreens get _screens => widget.screens;
  _CourseData? _data;
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _screens.changes.addListener(_load);
    // Redraw (not reload) on each clip, for the progress line.
    _screens.audio.addListener(_redraw);
    _load();
  }

  @override
  void didUpdateWidget(CourseView old) {
    super.didUpdateWidget(old);
    if (old.version != widget.version || old.courseId != widget.courseId) {
      _load();
    }
  }

  @override
  void dispose() {
    _screens.changes.removeListener(_load);
    _screens.audio.removeListener(_redraw);
    super.dispose();
  }

  void _redraw() {
    if (mounted) setState(() {});
  }

  Future<void> _load() async {
    final course = await _screens.courses.course(widget.courseId);
    if (course == null) {
      if (mounted) setState(() => _gone = true);
      return;
    }
    final summary = await summarise(_screens, course);
    final decks = await _screens.courses.decks(course.id);
    final progress = await _screens.courses.deckProgress(
      course.id,
      DateTime.now(),
    );
    final notes = <int, DeckNote>{
      for (final addOn in _screens.addOns)
        ...await addOn.deckNotes(course.id),
    };
    if (!mounted) return;
    setState(() {
      _data = _CourseData(
        summary: summary,
        decks: decks,
        progress: progress,
        notes: notes,
      );
    });
  }

  Future<void> _start(SessionPlan plan) async {
    await _screens.startSession(context, plan);
    await _load();
  }

  Future<void> _openDeck(Deck deck) async {
    await _screens.openDeck(context, deck.id);
    await _load();
  }

  /// "Generate all": asks first, with what it'll take.
  Future<void> _generateAll(List<Deck> decks) async {
    final cards = decks.fold<int>(0, (sum, d) => sum + d.withoutAudio);
    final (:minutes, :share) = audioEstimate(cards);
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Make the audio for every deck?'),
        content: Text(
          '${decks.length} deck${decks.length == 1 ? '' : 's'}, $cards '
          'cards: about $minutes minute${minutes == 1 ? '' : 's'} on '
          'Azure\'s free tier. Free (about ${(share * 100).ceil()}% of its '
          'monthly allowance).\n\n'
          'It carries on with the screen off (a notification shows while it '
          'works), and you can learn each deck as soon as it\'s done. You '
          'can stop at any time; what\'s made is kept.',
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Not now'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Make the audio'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _screens.generate(context, decks);
  }

  @override
  Widget build(BuildContext context) {
    if (_gone) return const Center(child: Text('This course was deleted.'));
    final data = _data;
    if (data == null) return const Center(child: CircularProgressIndicator());
    final theme = Theme.of(context);
    final summary = data.summary;
    final course = summary.course;
    final audio = _screens.audio;
    final language = baseLanguage(course.languageCode);

    final needing = [
      for (final d in data.decks)
        if (d.needsAudio && !d.audioQueued) d,
    ];
    final making = data.decks.any(
      (d) => d.audioQueued || d.id == audio.currentDeckId,
    );
    final waitingForAudio =
        summary.toLearn == 0 && data.decks.any((d) => d.needsAudio);

    return ListView(
      // Its own key, so it starts at the top rather than where another list
      // (e.g. the planner's overview) was scrolled to.
      key: ValueKey('course ${course.id}'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        ?widget.header,
        if (course.onHome) ...[
          _ProgressCard(
            summary: summary,
            onTap: () => _screens.open(
              context,
              (_) => ProgressScreen(screens: _screens, course: course),
            ),
          ),
          const SizedBox(height: 8),
        ],
        if (course.description.isNotEmpty)
          Card(
            child: ExpansionTile(
              title: const Row(
                children: [
                  Flexible(child: Text('About this course')),
                  InfoButton(
                    title: 'About this course',
                    text:
                        'A summary of the course, for you. It stays on your '
                        'phone: nothing sends it anywhere. Change it with ⋮ → '
                        'Edit description.',
                  ),
                ],
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              expandedCrossAxisAlignment: CrossAxisAlignment.start,
              children: [Text(course.description)],
            ),
          ),
        if (course.onHome) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton(
                  onPressed: summary.toLearn == 0
                      ? null
                      : () => _start(
                          SessionPlan.learn(
                            courseId: course.id,
                            language: language,
                            title: course.title,
                          ),
                        ),
                  child: Text('Learn · ${summary.toLearn}'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.tonal(
                  onPressed: summary.due == 0
                      ? null
                      : () => _start(
                          SessionPlan.review(
                            courseId: course.id,
                            language: language,
                            title: course.title,
                          ),
                        ),
                  child: Text('Review · ${summary.due}'),
                ),
              ),
            ],
          ),
          if (waitingForAudio)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'The next words are waiting for their audio.',
                style: theme.textTheme.bodySmall,
              ),
            ),
        ],
        const SizedBox(height: 8),
        if (making)
          FilledButton.tonalIcon(
            icon: const Icon(Icons.stop),
            label: const Text('Stop generating'),
            onPressed: audio.stop,
          )
        else if (needing.isNotEmpty)
          OutlinedButton.icon(
            icon: const Icon(Icons.graphic_eq),
            label: Text(
              needing.length == 1
                  ? 'Generate the audio'
                  : 'Generate all (${needing.length} decks)',
            ),
            onPressed: audio.canMakeAudio
                ? () => _generateAll(needing)
                : null,
          ),
        if (!audio.canMakeAudio && data.decks.any((d) => d.needsAudio))
          Text(
            'Add your Azure key to ai_keys.json to make the audio.',
            style: TextStyle(color: theme.colorScheme.error),
          ),
        const SizedBox(height: 8),
        Text('Decks', style: theme.textTheme.titleMedium),
        if (data.decks.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('No decks in this course yet.'),
          ),
        for (final (i, deck) in data.decks.indexed)
          _CourseDeckTile(
            number: i + 1,
            deck: deck,
            progress: data.progress[deck.id],
            note: data.notes[deck.id],
            screens: _screens,
            onOpen: () => _openDeck(deck),
          ),
      ],
    );
  }
}

/// How the course is going, in its colour.
class _ProgressCard extends StatelessWidget {
  const _ProgressCard({required this.summary, required this.onTap});

  final CourseSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = summary.progress;
    final color = trackColor(p.track);
    final total = p.total;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: color, width: 2),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.circle, color: color, size: 14),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      p.track == Track.untracked
                          ? 'No daily goal'
                          : p.track.label,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: color,
                      ),
                    ),
                  ),
                  const Icon(Icons.show_chart),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: total == 0 ? 0 : p.learned / total,
                color: color,
              ),
              const SizedBox(height: 6),
              Text(
                '${p.learned} of $total word${total == 1 ? '' : 's'} learned'
                '${p.goalSoFar != null && p.track != Track.finished ? ' · goal so far ${p.goalSoFar}' : ''}',
              ),
              for (final line in paceLines(p))
                Text(line, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

/// One of a course's decks: its number and name, how far it's got (or an
/// add-on's note), and a button to make its audio when it needs it.
class _CourseDeckTile extends StatelessWidget {
  const _CourseDeckTile({
    required this.number,
    required this.deck,
    required this.progress,
    required this.note,
    required this.screens,
    required this.onOpen,
  });

  final int number;
  final Deck deck;
  final DeckProgress? progress;
  final DeckNote? note;
  final CoreScreens screens;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final audio = screens.audio;
    final p = progress;
    final making = audio.currentDeckId == deck.id;
    final failed = deck.audioError != null && deck.needsAudio;
    final note = this.note;

    final String status;
    var isError = false;
    if (note != null) {
      status = note.text;
      isError = note.isError;
    } else if (deck.cardCount == 0) {
      status = 'No words yet';
    } else {
      final cards = deck.cardCount;
      status = [
        '$cards word${cards == 1 ? '' : 's'}',
        if (p != null && p.learned > 0) '${p.learned} learned',
        if (p != null && p.known > 0) '${p.known} known',
        if (p != null && p.toPractise > 0) '${p.toPractise} to practise',
        if (p != null && p.due > 0) '${p.due} due',
        if (making)
          'making audio: ${audio.clipsMade} of ${audio.clipsTotal}'
        else if (deck.audioQueued)
          'waiting for audio'
        else if (failed)
          'audio failed: ${deck.audioError}'
        else if (deck.needsAudio)
          '${deck.withoutAudio} need audio',
      ].join(' · ');
      isError = failed && !making && !deck.audioQueued;
    }

    final Widget trailing;
    if (note != null && note.busy || making) {
      trailing = const SizedBox.square(
        dimension: 20,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else if (note?.action case final action?) {
      trailing = TextButton(
        onPressed: () => action.run(context),
        child: Text(action.label),
      );
    } else if (deck.audioQueued) {
      trailing = const Icon(Icons.hourglass_empty);
    } else if (deck.needsAudio) {
      trailing = TextButton(
        onPressed: audio.canMakeAudio
            ? () => screens.generate(context, [deck])
            : null,
        child: Text(failed ? 'Retry' : 'Generate'),
      );
    } else if (p != null && p.finished) {
      trailing = const Icon(Icons.check_circle, color: Colors.purple);
    } else {
      trailing = const Icon(Icons.chevron_right);
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        title: Text('$number. ${deck.name}'),
        subtitle: Text(
          status,
          style: isError ? TextStyle(color: theme.colorScheme.error) : null,
        ),
        trailing: trailing,
        onTap: onOpen,
      ),
    );
  }
}

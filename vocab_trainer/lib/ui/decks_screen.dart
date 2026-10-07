// The home screen, one language at a time: a language switcher as the title,
// "Review" (that language's decks) at the top, its courses as one tile each
// (coloured by how they're going), the decks that aren't in a course each
// with a "Learn" button, an Add button (import a deck or a course, make a
// course, and add-ons' extras), and a menu with Week ahead, Settings and the
// controls probe.

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';
import '../data/languages.dart';
import '../data/models.dart';
import '../scheduling/study_queues.dart';
import 'core_screens.dart';
import 'course_form_screen.dart';
import 'course_import_screen.dart';
import 'course_look.dart';
import 'forecast_screen.dart';
import 'import_screen.dart';

class DecksScreen extends StatefulWidget {
  const DecksScreen({super.key, required this.screens});

  final CoreScreens screens;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

/// Everything the screen shows.
class _HomeData {
  _HomeData({
    required this.languages,
    required this.names,
    required this.language,
    required this.decks,
    required this.perDeck,
    required this.dueAll,
    required this.courses,
  });

  /// Base languages you have courses or decks for, with how many courses
  /// each, and how many decks outside a course ({`fr`: (2, 1)}).
  final Map<String, (int courses, int decks)> languages;

  /// Each of those languages' display name ({`fr`: French}), custom ones
  /// included.
  final Map<String, String> names;

  /// The language being shown (null when there are no decks).
  final String? language;

  /// That language's decks that aren't in a course.
  final List<Deck> decks;

  /// That language's courses (shown before the decks).
  final List<CourseSummary> courses;

  /// Each deck's counts: {deck id: (due, to learn)}.
  final Map<int, (int due, int toLearn)> perDeck;

  /// Due across that language's decks that are included in Review.
  final int dueAll;
}

class _DecksScreenState extends State<DecksScreen> {
  CoreScreens get _screens => widget.screens;

  /// The data, loading in the background. A Future is a value that arrives
  /// later, like an asyncio Task; FutureBuilder below draws a spinner until
  /// it's ready.
  late Future<_HomeData> _data = _load();

  @override
  void initState() {
    super.initState();
    _screens.changes.addListener(_reload);
    // Carry on making any audio left waiting when the app was closed.
    _screens.audio.resume();
  }

  @override
  void dispose() {
    _screens.changes.removeListener(_reload);
    super.dispose();
  }

  Future<_HomeData> _load() async {
    final queues = _screens.queues;
    final settings = _screens.settings;
    final courses = await _screens.courses.courses(onHome: true);
    final allDecks = await _screens.library.store.decks();

    // Group by base language: fr-FR and fr-CA are both "French". Count the
    // courses on Home, and the decks that aren't in a course (a course still
    // being planned hides its decks).
    final languages = <String, (int, int)>{};
    for (final deck in allDecks) {
      if (deck.courseId != null) continue;
      final base = baseLanguage(deck.languageCode);
      final (c, d) = languages[base] ?? (0, 0);
      languages[base] = (c, d + 1);
    }
    for (final course in courses) {
      final base = baseLanguage(course.languageCode);
      final (c, d) = languages[base] ?? (0, 0);
      languages[base] = (c + 1, d);
    }
    final names = {
      for (final base in languages.keys)
        base: languageName(base, settings.customLanguages),
    };
    // Show the language chosen last time, if it still has decks; otherwise
    // the first alphabetically.
    final sorted = languages.keys.toList()
      ..sort((a, b) => names[a]!.compareTo(names[b]!));
    var language = settings.homeLanguage;
    if (!languages.containsKey(language)) {
      language = sorted.firstOrNull;
      if (language != null) await settings.setHomeLanguage(language);
    }

    final decks = [
      for (final deck in allDecks)
        if (deck.courseId == null &&
            baseLanguage(deck.languageCode) == language)
          deck,
    ];
    return _HomeData(
      languages: {for (final l in sorted) l: languages[l]!},
      names: names,
      language: language,
      decks: decks,
      courses: [
        for (final course in courses)
          if (baseLanguage(course.languageCode) == language)
            await summarise(_screens, course),
      ],
      perDeck: {
        for (final deck in decks)
          deck.id: (
            await queues.dueCount(deckId: deck.id),
            await queues.newCount(deck.id),
          ),
      },
      dueAll: language == null ? 0 : await queues.dueCount(language: language),
    );
  }

  Future<void> _switchLanguage(String language) async {
    await _screens.settings.setHomeLanguage(language);
    if (mounted) _reload();
  }

  void _reload() {
    if (!mounted) return;
    // Braces, not `=>`: an arrow would return the new Future from the
    // callback, and setState refuses callbacks that return a Future.
    setState(() {
      _data = _load();
    });
  }

  /// Opens a screen, then reloads when you come back (counts may have
  /// changed, or a deck may have been imported or deleted).
  Future<void> _open(WidgetBuilder builder) async {
    await _screens.open(context, builder);
    _reload();
  }

  Future<void> _start(SessionPlan plan) async {
    await _screens.startSession(context, plan);
    _reload();
  }

  /// The Add button's menu.
  Future<void> _showAddMenu() async {
    final choice = await showModalBottomSheet<WidgetBuilder>(
      context: context,
      showDragHandle: true,
      // As tall as its items need (the default stops at about half the
      // screen, which hides some on a small phone with large text).
      isScrollControlled: true,
      builder: (context) {
        Widget item(
          IconData icon,
          String label,
          String description,
          WidgetBuilder builder,
        ) => ListTile(
          leading: Icon(icon),
          title: Text(label),
          subtitle: Text(description),
          onTap: () => Navigator.of(context).pop(builder),
        );
        return SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                item(
                  Icons.folder_open,
                  'Import a deck',
                  'A folder with a .csv list (and audio, if you have it).',
                  (_) => ImportScreen(
                    library: _screens.library,
                    settings: _screens.settings,
                  ),
                ),
                item(
                  Icons.drive_folder_upload,
                  'Import a course',
                  'A folder with a folder for each deck.',
                  (_) => CourseImportScreen(screens: _screens),
                ),
                item(
                  Icons.playlist_add,
                  'Make a course',
                  'From decks you already have, with a daily goal.',
                  (_) => CourseFormScreen(screens: _screens),
                ),
                for (final HomeAction action in [
                  for (final addOn in _screens.addOns) ...addOn.homeActions,
                ])
                  item(
                    action.icon,
                    action.label,
                    action.description ?? '',
                    action.buildScreen,
                  ),
              ],
            ),
          ),
        );
      },
    );
    if (choice != null && mounted) await _open(choice);
  }

  @override
  Widget build(BuildContext context) {
    // FutureBuilder sits around the whole Scaffold, because the title (the
    // language switcher) needs the loaded data too.
    return FutureBuilder<_HomeData>(
      future: _data,
      builder: (context, snapshot) => Scaffold(
        appBar: AppBar(
          title: snapshot.data?.language == null
              ? const Text('Decks')
              : _LanguageSwitcher(
                  languages: snapshot.data!.languages,
                  names: snapshot.data!.names,
                  current: snapshot.data!.language!,
                  onSelected: _switchLanguage,
                ),
          actions: [
            PopupMenuButton<void>(
              itemBuilder: (_) => [
                // Only once there's a language to chart.
                if (snapshot.data?.language case final language?)
                  PopupMenuItem(
                    child: const Text('Week ahead'),
                    onTap: () => _open(
                      (_) => ForecastScreen(
                        guard: _screens.guard,
                        language: language,
                        name: snapshot.data!.names[language]!,
                      ),
                    ),
                  ),
                PopupMenuItem(
                  child: const Text('Settings'),
                  onTap: () => _open(_screens.buildSettings),
                ),
                PopupMenuItem(
                  child: const Text('Controls probe'),
                  onTap: () => _open(_screens.buildProbe),
                ),
              ],
            ),
          ],
        ),
        body: _buildBody(snapshot),
        floatingActionButton: FloatingActionButton.extended(
          heroTag: 'Add',
          onPressed: _showAddMenu,
          icon: const Icon(Icons.add),
          label: const Text('Add'),
        ),
      ),
    );
  }

  Widget _buildBody(AsyncSnapshot<_HomeData> snapshot) {
    if (snapshot.hasError) {
      return Center(child: Text('Couldn\'t load decks: ${snapshot.error}'));
    }
    final data = snapshot.data;
    if (data == null) {
      return const Center(child: CircularProgressIndicator());
    }
    final language = data.language;
    if (language == null) {
      return const Center(child: Text('No decks yet. Tap Add.'));
    }
    final dueAll = data.dueAll;
    return ListView(
      // Room at the bottom, so the Add button doesn't cover the last deck.
      padding: const EdgeInsets.only(bottom: 96),
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            icon: const Icon(Icons.replay_circle_filled_outlined),
            label: Text(
              dueAll == 0
                  ? 'Nothing to review right now'
                  : 'Review · $dueAll due',
            ),
            onPressed: dueAll == 0
                ? null
                : () => _start(
                    SessionPlan.review(
                      language: language,
                      title: data.names[language]!,
                    ),
                  ),
          ),
        ),
        for (final summary in data.courses)
          _CourseTile(
            summary: summary,
            onOpen: () async {
              await _screens.openCourse(context, summary.course.id);
              _reload();
            },
          ),
        for (final deck in data.decks)
          _DeckTile(
            deck: deck,
            counts: data.perDeck[deck.id]!,
            onOpen: () => _openDeck(deck),
            onLearn: () => _start(
              SessionPlan.learn(
                deckId: deck.id,
                language: baseLanguage(deck.languageCode),
                title: deck.name,
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _openDeck(Deck deck) async {
    await _screens.openDeck(context, deck.id);
    _reload();
  }
}

/// A course on Home: its title, how far you've got, and a dot in its
/// progress colour.
class _CourseTile extends StatelessWidget {
  const _CourseTile({required this.summary, required this.onOpen});

  final CourseSummary summary;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final color = trackColor(summary.progress.track);
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: color, width: 2),
      ),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color,
          foregroundColor: Colors.white,
          child: const Icon(Icons.auto_stories),
        ),
        title: Text(summary.course.title),
        subtitle: Text(
          '${summary.line}\n'
          '${summary.deckCount} deck${summary.deckCount == 1 ? '' : 's'}'
          '${summary.due > 0 ? ' · ${summary.due} due' : ''}',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: onOpen,
      ),
    );
  }
}

/// The title: the language being shown, e.g. "French ▾". Tapping it lists
/// every language you have decks for.
class _LanguageSwitcher extends StatelessWidget {
  const _LanguageSwitcher({
    required this.languages,
    required this.names,
    required this.current,
    required this.onSelected,
  });

  /// {base language: (courses, decks outside a course)}.
  final Map<String, (int courses, int decks)> languages;

  /// {base language: display name}.
  final Map<String, String> names;
  final String current;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Choose language',
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (final MapEntry(key: language, value: (courses, decks))
            in languages.entries)
          PopupMenuItem(
            value: language,
            // e.g. "French · 2 courses", "Spanish · 1 course · 3 decks".
            child: Text(
              [
                names[language],
                if (courses > 0) '$courses course${courses == 1 ? '' : 's'}',
                if (decks > 0) '$decks deck${decks == 1 ? '' : 's'}',
              ].join(' · '),
            ),
          ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [Text(names[current]!), const Icon(Icons.arrow_drop_down)],
      ),
    );
  }
}

/// One deck: name, language, counts, and its Learn button.
class _DeckTile extends StatelessWidget {
  const _DeckTile({
    required this.deck,
    required this.counts,
    required this.onOpen,
    required this.onLearn,
  });

  final Deck deck;
  final (int due, int toLearn) counts;
  final VoidCallback onOpen;
  final VoidCallback onLearn;

  @override
  Widget build(BuildContext context) {
    final (due, toLearn) = counts;
    final cards = '${deck.cardCount} card${deck.cardCount == 1 ? '' : 's'}';
    // The code shows the region (fr-CA); a made-up one (qaa) means nothing.
    final code = isMadeUpCode(deck.languageCode)
        ? ''
        : '${deck.languageCode} · ';
    return ListTile(
      title: Text(deck.name),
      subtitle: Text(
        '$code$cards · $due due'
        '${deck.needsAudio ? ' · ${deck.withoutAudio} need audio' : ''}'
        '${deck.inReviewAll ? '' : ' · not in Review'}',
      ),
      onTap: onOpen,
      trailing: FilledButton.tonal(
        onPressed: toLearn == 0 ? null : onLearn,
        child: Text('Learn · $toLearn'),
      ),
    );
  }
}

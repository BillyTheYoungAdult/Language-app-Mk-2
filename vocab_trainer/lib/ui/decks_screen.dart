// The home screen, one language at a time: a language switcher as the title,
// "Review" (that language's decks) at the top, any deck groups (the AI app's
// courses) as one tile each, the other decks each with a "Learn" button, an
// Import button, and a menu with Week ahead, Settings and the controls probe.

import 'package:flutter/material.dart';

import '../add_ons/add_on.dart';
import '../data/deck_library.dart';
import '../data/languages.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../scheduling/study_queues.dart';
import 'deck_screen.dart';
import 'forecast_screen.dart';
import 'import_screen.dart';
import 'start_session.dart';
import 'workload_warning.dart';

class DecksScreen extends StatefulWidget {
  const DecksScreen({
    super.key,
    required this.library,
    required this.queues,
    required this.guard,
    required this.settings,
    this.homeActions = const [],
    this.deckGroups,
    this.changes,
    required this.buildProbe,
    required this.buildSettings,
    required this.buildButtons,
    required this.buildSession,
  });

  final DeckLibrary library;
  final StudyQueues queues;
  final WorkloadGuard guard;
  final Settings settings;

  /// Add-ons' buttons, shown above Import (e.g. "Create with AI").
  final List<HomeAction> homeActions;

  /// Add-ons' groups of decks (see [DeckGroup]), or null for none.
  final Future<List<DeckGroup>> Function()? deckGroups;

  /// Notifies when add-ons have changed something shown here, to reload.
  final Listenable? changes;

  /// Build the other screens. Passed in from main.dart, so these screens
  /// don't need to know about the audio handler.
  final WidgetBuilder buildProbe;
  final WidgetBuilder buildSettings;
  final WidgetBuilder buildButtons;
  final SessionBuilder buildSession;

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
    required this.groups,
  });

  /// Base languages you have decks for, with how many decks each
  /// ({`fr`: 2, `es`: 1}).
  final Map<String, int> languages;

  /// Each of those languages' display name ({`fr`: French}), custom ones
  /// included.
  final Map<String, String> names;

  /// The language being shown (null when there are no decks).
  final String? language;

  /// That language's decks that aren't in a group.
  final List<Deck> decks;

  /// That language's groups (shown before the decks).
  final List<DeckGroup> groups;

  /// Each deck's counts: {deck id: (due, to learn)}.
  final Map<int, (int due, int toLearn)> perDeck;

  /// Due across that language's decks that are included in Review.
  final int dueAll;
}

class _DecksScreenState extends State<DecksScreen> {
  /// The data, loading in the background. A Future is a value that arrives
  /// later, like an asyncio Task; FutureBuilder below draws a spinner until
  /// it's ready.
  late Future<_HomeData> _data = _load();

  @override
  void initState() {
    super.initState();
    widget.changes?.addListener(_reload);
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_reload);
    super.dispose();
  }

  Future<_HomeData> _load() async {
    final queues = widget.queues;
    final settings = widget.settings;
    final groups = await widget.deckGroups?.call() ?? const <DeckGroup>[];
    // A grouped deck is shown inside its group, not on its own; a hidden
    // group's decks aren't shown at all.
    final grouped = {for (final g in groups) ...g.deckIds};
    final visibleGroups = [
      for (final g in groups)
        if (g.visible) g,
    ];
    final allDecks = [
      for (final deck in await widget.library.store.decks())
        if (!grouped.contains(deck.id)) deck,
    ];

    // Group decks by base language: fr-FR and fr-CA are both "French".
    final languages = <String, int>{};
    for (final deck in allDecks) {
      final base = baseLanguage(deck.languageCode);
      languages[base] = (languages[base] ?? 0) + 1;
    }
    for (final group in visibleGroups) {
      final base = baseLanguage(group.languageCode);
      languages[base] = (languages[base] ?? 0) + group.deckIds.length;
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
        if (baseLanguage(deck.languageCode) == language) deck,
    ];
    return _HomeData(
      languages: {for (final l in sorted) l: languages[l]!},
      names: names,
      language: language,
      decks: decks,
      groups: [
        for (final g in visibleGroups)
          if (baseLanguage(g.languageCode) == language) g,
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
    await widget.settings.setHomeLanguage(language);
    if (mounted) _reload();
  }

  void _reload() {
    // Braces, not `=>`: an arrow would return the new Future from the
    // callback, and setState refuses callbacks that return a Future.
    setState(() {
      _data = _load();
    });
  }

  /// Opens a screen, then reloads when you come back (counts may have
  /// changed, or a deck may have been imported or deleted).
  Future<void> _open(WidgetBuilder builder) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: builder));
    if (mounted) _reload();
  }

  Future<void> _start(SessionPlan plan) async {
    await startSession(
      context,
      plan: plan,
      queues: widget.queues,
      guard: widget.guard,
      settings: widget.settings,
      buildButtons: widget.buildButtons,
      buildSession: widget.buildSession,
    );
    if (mounted) _reload();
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
                        guard: widget.guard,
                        language: language,
                        name: snapshot.data!.names[language]!,
                      ),
                    ),
                  ),
                PopupMenuItem(
                  child: const Text('Settings'),
                  onTap: () => _open(widget.buildSettings),
                ),
                PopupMenuItem(
                  child: const Text('Controls probe'),
                  onTap: () => _open(widget.buildProbe),
                ),
              ],
            ),
          ],
        ),
        body: _buildBody(snapshot),
        floatingActionButton: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final action in widget.homeActions) ...[
              FloatingActionButton.extended(
                // Each floating button on a screen needs its own tag (it's
                // used for animating between screens).
                heroTag: action.label,
                onPressed: () => _open(action.buildScreen),
                icon: Icon(action.icon),
                label: Text(action.label),
              ),
              const SizedBox(height: 12),
            ],
            FloatingActionButton.extended(
              heroTag: 'Import',
              onPressed: () => _open(
                (_) => ImportScreen(
                  library: widget.library,
                  settings: widget.settings,
                ),
              ),
              icon: const Icon(Icons.folder_open),
              label: const Text('Import'),
            ),
          ],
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
      return const Center(child: Text('No decks yet. Tap Import.'));
    }
    final dueAll = data.dueAll;
    return ListView(
      // Room at the bottom, so the floating buttons don't cover the last
      // deck.
      padding: const EdgeInsets.only(bottom: 160),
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
        for (final group in data.groups)
          Card(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: ListTile(
              leading: const Icon(Icons.auto_stories),
              title: Text(group.title),
              subtitle: Text(group.subtitle),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(
                (_) => _DeckGroupScreen(
                  title: group.title,
                  description: group.description,
                  load: () => _groupDecks(group),
                  changes: widget.changes,
                  openDeck: _openDeck,
                  learn: _learn,
                ),
              ),
            ),
          ),
        for (final deck in data.decks)
          _DeckTile(
            deck: deck,
            counts: data.perDeck[deck.id]!,
            onOpen: () => _openDeck(deck),
            onLearn: () => _learn(deck),
          ),
      ],
    );
  }

  Future<void> _openDeck(Deck deck) => _open(
    (_) => DeckScreen(
      library: widget.library,
      queues: widget.queues,
      guard: widget.guard,
      settings: widget.settings,
      deck: deck,
      buildButtons: widget.buildButtons,
      buildSession: widget.buildSession,
    ),
  );

  Future<void> _learn(Deck deck) => _start(
    SessionPlan.learn(
      deckId: deck.id,
      language: baseLanguage(deck.languageCode),
      title: deck.name,
    ),
  );

  /// A group's decks as they are now (more may be ready since it was
  /// opened), with their counts.
  Future<List<(Deck, (int, int))>> _groupDecks(DeckGroup opened) async {
    final groups = await widget.deckGroups?.call() ?? const <DeckGroup>[];
    final group =
        groups
            .where(
              (g) =>
                  g.title == opened.title &&
                  g.languageCode == opened.languageCode,
            )
            .firstOrNull ??
        opened;
    final decks = {for (final d in await widget.library.store.decks()) d.id: d};
    return [
      for (final id in group.deckIds)
        if (decks[id] case final deck?)
          (
            deck,
            (
              await widget.queues.dueCount(deckId: id),
              await widget.queues.newCount(id),
            ),
          ),
    ];
  }
}

/// An opened group (a course): its description (tap to expand), then its
/// decks in learning order, each like on Home.
class _DeckGroupScreen extends StatefulWidget {
  const _DeckGroupScreen({
    required this.title,
    required this.description,
    required this.load,
    required this.changes,
    required this.openDeck,
    required this.learn,
  });

  final String title;
  final String? description;
  final Future<List<(Deck, (int, int))>> Function() load;
  final Listenable? changes;
  final Future<void> Function(Deck) openDeck;
  final Future<void> Function(Deck) learn;

  @override
  State<_DeckGroupScreen> createState() => _DeckGroupScreenState();
}

class _DeckGroupScreenState extends State<_DeckGroupScreen> {
  List<(Deck, (int, int))>? _decks;

  @override
  void initState() {
    super.initState();
    widget.changes?.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    final decks = await widget.load();
    if (mounted) setState(() => _decks = decks);
  }

  @override
  Widget build(BuildContext context) {
    final decks = _decks;
    final description = widget.description;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: decks == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              children: [
                if (description != null && description.isNotEmpty)
                  Card(
                    margin: const EdgeInsets.all(12),
                    child: ExpansionTile(
                      title: const Text('About this course'),
                      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      children: [Text(description)],
                    ),
                  ),
                if (decks.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text(
                      'No decks ready yet. They appear here as their audio '
                      'is made.',
                    ),
                  ),
                for (final (deck, counts) in decks)
                  _DeckTile(
                    deck: deck,
                    counts: counts,
                    onOpen: () async {
                      await widget.openDeck(deck);
                      await _reload();
                    },
                    onLearn: () async {
                      await widget.learn(deck);
                      await _reload();
                    },
                  ),
              ],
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

  /// {base language: number of decks}.
  final Map<String, int> languages;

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
        for (final MapEntry(key: language, value: decks) in languages.entries)
          PopupMenuItem(
            value: language,
            child: Text(
              '${names[language]} · '
              '$decks deck${decks == 1 ? '' : 's'}',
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

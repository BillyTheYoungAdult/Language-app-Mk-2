// The home screen: "Review" (all decks) at the top, the list of decks each
// with a "Learn" button, an Import button, and a menu with Settings and the
// controls probe.

import 'package:flutter/material.dart';

import '../data/deck_library.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../scheduling/study_queues.dart';
import 'deck_screen.dart';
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
    required this.buildProbe,
    required this.buildSettings,
    required this.buildButtons,
    required this.buildSession,
  });

  final DeckLibrary library;
  final StudyQueues queues;
  final WorkloadGuard guard;
  final Settings settings;

  /// Build the other screens. Passed in from main.dart, so these screens
  /// don't need to know about the audio handler.
  final WidgetBuilder buildProbe;
  final WidgetBuilder buildSettings;
  final WidgetBuilder buildButtons;
  final SessionBuilder buildSession;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

/// Everything the screen shows: the decks, each deck's counts
/// ({deck id: (due, to learn)}), and the number due across all decks.
typedef _HomeData = (
  List<Deck> decks,
  Map<int, (int due, int toLearn)> perDeck,
  int dueAll,
);

class _DecksScreenState extends State<DecksScreen> {
  /// The data, loading in the background. A Future is a value that arrives
  /// later, like an asyncio Task; FutureBuilder below draws a spinner until
  /// it's ready.
  late Future<_HomeData> _data = _load();

  Future<_HomeData> _load() async {
    final queues = widget.queues;
    final decks = await widget.library.store.decks();
    return (
      decks,
      {
        for (final deck in decks)
          deck.id: (
            await queues.dueCount(deckId: deck.id),
            await queues.newCount(deck.id),
          ),
      },
      await queues.dueCount(),
    );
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Decks'),
        actions: [
          PopupMenuButton<void>(
            itemBuilder: (_) => [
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
      body: FutureBuilder<_HomeData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(child: Text('Couldn\'t load decks: ${snapshot.error}'));
          }
          final data = snapshot.data;
          if (data == null) {
            return const Center(child: CircularProgressIndicator());
          }
          final (decks, perDeck, dueAll) = data;
          if (decks.isEmpty) {
            return const Center(child: Text('No decks yet. Tap Import.'));
          }
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  icon: const Icon(Icons.replay_circle_filled_outlined),
                  label: Text(dueAll == 0
                      ? 'Nothing to review right now'
                      : 'Review · $dueAll due'),
                  onPressed: dueAll == 0
                      ? null
                      : () => _start(
                          const SessionPlan.review(title: 'All decks')),
                ),
              ),
              for (final deck in decks)
                _DeckTile(
                  deck: deck,
                  counts: perDeck[deck.id]!,
                  onOpen: () => _open((_) => DeckScreen(
                        library: widget.library,
                        queues: widget.queues,
                        guard: widget.guard,
                        settings: widget.settings,
                        deck: deck,
                        buildButtons: widget.buildButtons,
                        buildSession: widget.buildSession,
                      )),
                  onLearn: () => _start(
                      SessionPlan.learn(deckId: deck.id, title: deck.name)),
                ),
            ],
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _open((_) => ImportScreen(library: widget.library)),
        icon: const Icon(Icons.folder_open),
        label: const Text('Import'),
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
    return ListTile(
      title: Text(deck.name),
      subtitle: Text('${deck.languageCode} · $cards · $due due'),
      onTap: onOpen,
      trailing: FilledButton.tonal(
        onPressed: toLearn == 0 ? null : onLearn,
        child: Text('Learn · $toLearn'),
      ),
    );
  }
}

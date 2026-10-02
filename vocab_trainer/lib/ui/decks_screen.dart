// The home screen: "Review all decks", the list of decks with today's
// counts, an Import button, and a menu with Settings and the controls probe.

import 'package:flutter/material.dart';

import '../data/deck_library.dart';
import '../data/models.dart';
import '../scheduling/daily_queue.dart';
import 'deck_screen.dart';
import 'import_screen.dart';

class DecksScreen extends StatefulWidget {
  const DecksScreen({
    super.key,
    required this.library,
    required this.queues,
    required this.buildProbe,
    required this.buildSettings,
    required this.buildSession,
  });

  final DeckLibrary library;
  final DailyQueueBuilder queues;

  /// Build the other screens. Passed in from main.dart, so these screens
  /// don't need to know about the audio handler or the settings object.
  final WidgetBuilder buildProbe;
  final WidgetBuilder buildSettings;
  final SessionBuilder buildSession;

  @override
  State<DecksScreen> createState() => _DecksScreenState();
}

/// Everything the screen shows: the decks, today's counts for each deck
/// ({deck id: counts}), and the counts across all decks.
typedef _HomeData = (
  List<Deck> decks,
  Map<int, QueueSummary> perDeck,
  QueueSummary allDecks,
);

class _DecksScreenState extends State<DecksScreen> {
  /// The data, loading in the background. A Future is a value that arrives
  /// later, like an asyncio Task; FutureBuilder below draws a spinner until
  /// it's ready.
  late Future<_HomeData> _data = _load();

  Future<_HomeData> _load() async {
    final decks = await widget.library.store.decks();
    return (
      decks,
      {
        for (final deck in decks)
          deck.id: await widget.queues.summary(deckId: deck.id),
      },
      await widget.queues.summary(),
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

  Future<void> _reviewAll() async {
    final queue = await widget.queues.build();
    if (!mounted || queue.isEmpty) return;
    await _open((_) => widget.buildSession('All decks', queue));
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
          final (decks, perDeck, allDecks) = data;
          if (decks.isEmpty) {
            return const Center(child: Text('No decks yet. Tap Import.'));
          }
          return ListView(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: FilledButton.icon(
                  icon: const Icon(Icons.play_circle_outline),
                  label: Text(allDecks.total == 0
                      ? 'Nothing to review right now'
                      : 'Review all decks · Due ${allDecks.due} · '
                          'New ${allDecks.newCards}'),
                  onPressed: allDecks.total == 0 ? null : _reviewAll,
                ),
              ),
              for (final deck in decks)
                ListTile(
                  title: Text(deck.name),
                  subtitle: Text(_deckSubtitle(deck, perDeck[deck.id]!)),
                  onTap: () => _open((_) => DeckScreen(
                        library: widget.library,
                        queues: widget.queues,
                        deck: deck,
                        buildSession: widget.buildSession,
                      )),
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

  static String _deckSubtitle(Deck deck, QueueSummary today) {
    final cards = '${deck.cardCount} card${deck.cardCount == 1 ? '' : 's'}';
    return '${deck.languageCode} · $cards · '
        'Due ${today.due} · New ${today.newCards}';
  }
}

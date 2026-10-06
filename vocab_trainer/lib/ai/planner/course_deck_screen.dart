// One deck of an accepted course: its words (answer large, prompt small,
// ✕ to drop one), Edit deck (word count and instructions), Rewrite this
// deck, and Generate audio. Once its audio is made (or being made), its
// words are locked here: change it from its screen on Home, like any deck.
// Redraws as the course writer and the audio maker work.

import 'package:flutter/material.dart';

import 'course_audio.dart';
import 'course_writer.dart';
import 'estimates.dart';
import 'planner_store.dart';

class CourseDeckScreen extends StatefulWidget {
  const CourseDeckScreen({
    super.key,
    required this.store,
    required this.writer,
    required this.audio,
    required this.course,
    required this.deckId,
  });

  final PlannerStore store;
  final CourseWriter writer;
  final CourseAudio audio;
  final Course course;
  final int deckId;

  @override
  State<CourseDeckScreen> createState() => _CourseDeckScreenState();
}

class _CourseDeckScreenState extends State<CourseDeckScreen> {
  CourseDeck? _deck;
  List<CourseWord> _words = [];

  @override
  void initState() {
    super.initState();
    widget.writer.addListener(_load);
    widget.audio.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    widget.writer.removeListener(_load);
    widget.audio.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final deck = await widget.store.courseDeck(widget.deckId);
    final words = await widget.store.words(widget.deckId);
    if (!mounted) return;
    setState(() {
      _deck = deck;
      _words = words;
    });
  }

  Future<void> _remove(CourseWord word) async {
    await widget.store.removeWord(word.id);
    await _load();
  }

  Future<void> _rewrite() => widget.writer.rewrite(widget.course, _deck!);

  Future<void> _edit() async {
    final deck = _deck!;
    final count = TextEditingController(text: '${deck.targetWords}');
    final instructions = TextEditingController(text: deck.instructions);
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Edit deck'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: count,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'About how many words',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: instructions,
                minLines: 3,
                maxLines: 8,
                decoration: const InputDecoration(
                  labelText: 'Instructions for Claude',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('save'),
            child: const Text('Save'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop('rewrite'),
            child: const Text('Save and rewrite'),
          ),
        ],
      ),
    );
    final words = int.tryParse(count.text.trim());
    final text = instructions.text.trim();
    count.dispose();
    instructions.dispose();
    if (choice == null || !mounted) return;
    await widget.store.updateDeck(
      deck.id,
      targetWords: (words ?? deck.targetWords).clamp(1, 500),
      instructions: text.isEmpty ? deck.instructions : text,
    );
    await _load();
    if (choice == 'rewrite') await _rewrite();
  }

  @override
  Widget build(BuildContext context) {
    final deck = _deck;
    return Scaffold(
      appBar: AppBar(title: Text(deck?.title ?? '')),
      body: deck == null
          ? const Center(child: CircularProgressIndicator())
          : _buildDeck(context, deck),
    );
  }

  Widget _buildDeck(BuildContext context, CourseDeck deck) {
    final theme = Theme.of(context);
    final audio = widget.audio;
    final status = deck.status;
    // Words can change only before any audio exists, and not while Claude
    // is busy writing.
    final editable = status.editable && !widget.writer.running;
    final making = deck.id == audio.currentDeckId;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(deck.topic, style: theme.textTheme.titleSmall),
        Text(
          [
            'About ${deck.targetWords} planned',
            if (status.hasWords) '${deck.wordCount} written',
            if (deck.duplicatesRemoved > 0)
              '${deck.duplicatesRemoved} already in your collection, left '
                  'out',
            if (deck.model != null) 'cost ${formatDollars(deck.cost)}',
          ].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Text(deck.instructions),
        const SizedBox(height: 12),
        if (status.editable)
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: editable ? _edit : null,
                  child: const Text('Edit deck'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: editable && widget.writer.canWrite
                      ? _rewrite
                      : null,
                  child: const Text('Rewrite this deck'),
                ),
              ),
            ],
          ),
        if (deck.canMakeAudio) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            icon: const Icon(Icons.graphic_eq),
            label: Text(
              status == DeckStatus.audioFailed
                  ? 'Try the audio again'
                  : 'Generate audio',
            ),
            onPressed: audio.canMakeAudio && !widget.writer.running
                ? () => audio.generate([deck])
                : null,
          ),
        ],
        const SizedBox(height: 12),
        ...switch (status) {
          DeckStatus.writing => [
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text('Claude is writing this deck…'),
          ],
          DeckStatus.failed => [
            Text(
              'Couldn\'t write this deck: ${deck.error ?? 'unknown error'}',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
          DeckStatus.planned => [
            const Text('Waiting for the decks before it to be written.'),
          ],
          DeckStatus.audioQueued => [
            const Text('Waiting for the decks before it to get their audio.'),
          ],
          DeckStatus.makingAudio => [
            LinearProgressIndicator(
              value: making && audio.clipsTotal > 0
                  ? audio.clipsMade / audio.clipsTotal
                  : null,
            ),
            const SizedBox(height: 8),
            Text(
              making
                  ? 'Making the audio: ${audio.clipsMade} of '
                        '${audio.clipsTotal} clips'
                  : 'Making the audio…',
            ),
          ],
          DeckStatus.ready => [
            Text(
              'Audio made: it\'s a deck of its own now, inside the course on '
              'Home once the course is added there. To change it, open it '
              'there.',
              style: theme.textTheme.bodySmall,
            ),
          ],
          DeckStatus.audioFailed => [
            Text(
              'Couldn\'t make the audio: ${deck.error ?? 'unknown error'}',
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ],
          DeckStatus.written => const <Widget>[],
        },
        for (final word in _words)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(word.answer),
            subtitle: Text(word.prompt),
            trailing: status.editable
                ? IconButton(
                    tooltip: 'Drop this one',
                    icon: const Icon(Icons.close),
                    onPressed: editable ? () => _remove(word) : null,
                  )
                : null,
          ),
      ],
    );
  }
}

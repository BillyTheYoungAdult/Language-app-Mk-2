// Make a course (from Home's Add button), or change one (a course's ⋮ →
// Pace and decks): its title, language, description, daily goal, end date,
// and its decks in order. Decks come from the ones you already have in that
// language (not in another course), or are imported straight into it.

import 'package:flutter/material.dart';

import '../data/languages.dart';
import '../data/models.dart';
import 'core_screens.dart';
import 'course_look.dart';
import 'import_screen.dart';
import 'language_picker.dart';
import 'pace_fields.dart';

class CourseFormScreen extends StatefulWidget {
  const CourseFormScreen({super.key, required this.screens, this.course});

  final CoreScreens screens;

  /// The course to change, or null to make a new one.
  final Course? course;

  @override
  State<CourseFormScreen> createState() => _CourseFormScreenState();
}

class _CourseFormScreenState extends State<CourseFormScreen> {
  CoreScreens get _screens => widget.screens;
  Course? get _course => widget.course;

  final _title = TextEditingController();
  final _language = TextEditingController();
  final _description = TextEditingController();
  final _goal = TextEditingController();
  DateTime? _endDate;

  /// The course's decks, in order.
  List<Deck> _decks = [];

  /// Every deck, for choosing more.
  List<Deck> _allDecks = [];
  bool _saving = false;

  String? get _languageCode => _course?.languageCode ??
      languageCodeFromText(_language.text, _screens.settings);

  @override
  void initState() {
    super.initState();
    final course = _course;
    if (course != null) {
      _title.text = course.title;
      _description.text = course.description;
      if (course.dailyGoal case final goal?) _goal.text = formatGoal(goal);
      _endDate = course.endDate;
    } else {
      // Start with the home screen's language, if there's one.
      final home = _screens.settings.homeLanguage;
      final option = languageOptions(_screens.settings)
          .where((o) => o.base == home)
          .firstOrNull;
      if (option != null) _language.text = option.label;
    }
    for (final c in [_title, _language, _goal]) {
      c.addListener(_redraw);
    }
    _loadDecks();
  }

  void _redraw() => setState(() {});

  @override
  void dispose() {
    for (final c in [_title, _language, _description, _goal]) {
      c
        ..removeListener(_redraw)
        ..dispose();
    }
    super.dispose();
  }

  Future<void> _loadDecks() async {
    final all = await _screens.library.store.decks();
    final course = _course;
    final mine = course == null
        ? <Deck>[]
        : await _screens.courses.decks(course.id);
    if (!mounted) return;
    setState(() {
      _allDecks = all;
      // Keep any changes made here so far; just refresh what's known.
      if (_decks.isEmpty) {
        _decks = mine;
      } else {
        final byId = {for (final d in all) d.id: d};
        _decks = [
          for (final d in _decks) ?byId[d.id],
        ];
      }
    });
  }

  /// Decks in the course's language that aren't in a course (or are in this
  /// one), and aren't chosen yet.
  List<Deck> get _available {
    final code = _languageCode;
    if (code == null) return const [];
    final base = baseLanguage(code);
    final chosen = {for (final d in _decks) d.id};
    return [
      for (final deck in _allDecks)
        if (baseLanguage(deck.languageCode) == base &&
            (deck.courseId == null || deck.courseId == _course?.id) &&
            !chosen.contains(deck.id))
          deck,
    ];
  }

  Future<void> _addDecks() async {
    final available = _available;
    final picked = <int>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Add decks'),
          content: SizedBox(
            width: double.maxFinite,
            child: available.isEmpty
                ? const Text(
                    'No other decks in this language. Import one with '
                    '"Import a deck into it".',
                  )
                : ListView(
                    shrinkWrap: true,
                    children: [
                      for (final deck in available)
                        CheckboxListTile(
                          value: picked.contains(deck.id),
                          title: Text(deck.name),
                          subtitle: Text('${deck.cardCount} cards'),
                          onChanged: (on) => setDialogState(() {
                            on == true
                                ? picked.add(deck.id)
                                : picked.remove(deck.id);
                          }),
                        ),
                    ],
                  ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Add'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() {
      _decks = [
        ..._decks,
        for (final deck in available)
          if (picked.contains(deck.id)) deck,
      ];
    });
  }

  Future<void> _importDeck() async {
    final deckId = await Navigator.of(context).push<int>(
      MaterialPageRoute(
        builder: (_) => ImportScreen(
          library: _screens.library,
          settings: _screens.settings,
          languageCode: _languageCode,
        ),
      ),
    );
    await _loadDecks();
    if (deckId == null || !mounted) return;
    final deck = _allDecks.where((d) => d.id == deckId).firstOrNull;
    if (deck != null) setState(() => _decks = [..._decks, deck]);
  }

  void _move(int index, int by) {
    final to = index + by;
    if (to < 0 || to >= _decks.length) return;
    setState(() {
      final list = [..._decks];
      final deck = list.removeAt(index);
      list.insert(to, deck);
      _decks = list;
    });
  }

  bool get _canSave =>
      !_saving && _title.text.trim().isNotEmpty && _languageCode != null;

  Future<void> _save() async {
    setState(() => _saving = true);
    final courses = _screens.courses;
    final goal = parseGoal(_goal.text);
    final deckIds = [for (final d in _decks) d.id];
    final now = DateTime.now();
    final course = _course;
    if (course == null) {
      await courses.create(
        title: _title.text.trim(),
        languageCode: _languageCode!,
        description: _description.text.trim(),
        dailyGoal: goal,
        endDate: _endDate,
        deckIds: deckIds,
        now: now,
      );
    } else {
      await courses.setTitle(course.id, _title.text.trim());
      await courses.setDescription(course.id, _description.text.trim());
      await courses.setDecks(course.id, deckIds);
      // Only a changed pace starts the progress afresh.
      if (goal != course.dailyGoal || _endDate != course.endDate) {
        await courses.setPace(
          course.id,
          dailyGoal: goal,
          endDate: _endDate,
          now: now,
        );
      }
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final editing = _course != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(editing ? 'Pace and decks' : 'Make a course'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(labelText: 'Title'),
          ),
          const SizedBox(height: 12),
          if (editing)
            Text(
              'Language: ${languageName(baseLanguage(_course!.languageCode), _screens.settings.customLanguages)}',
            )
          else
            LanguagePicker(
              controller: _language,
              settings: _screens.settings,
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _description,
            minLines: 2,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'About this course (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          PaceFields(
            goal: _goal,
            endDate: _endDate,
            onEndDate: (day) => setState(() => _endDate = day),
          ),
          const SizedBox(height: 16),
          Text('Decks, in the order to learn them',
              style: theme.textTheme.titleMedium),
          if (_decks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('None yet.'),
            ),
          for (final (i, deck) in _decks.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('${i + 1}. ${deck.name}'),
              subtitle: Text('${deck.cardCount} cards'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Earlier',
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: i == 0 ? null : () => _move(i, -1),
                  ),
                  IconButton(
                    tooltip: 'Later',
                    icon: const Icon(Icons.arrow_downward),
                    onPressed: i == _decks.length - 1
                        ? null
                        : () => _move(i, 1),
                  ),
                  IconButton(
                    tooltip: 'Take out of the course',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(
                      () => _decks = [..._decks]..removeAt(i),
                    ),
                  ),
                ],
              ),
            ),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                icon: const Icon(Icons.add),
                label: const Text('Add decks'),
                onPressed: _languageCode == null ? null : _addDecks,
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.folder_open),
                label: const Text('Import a deck into it'),
                onPressed: _languageCode == null ? null : _importDeck,
              ),
            ],
          ),
          if (editing)
            Text(
              'A deck taken out of the course stays as a deck of its own on '
              'Home.',
              style: theme.textTheme.bodySmall,
            ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _canSave ? _save : null,
            child: Text(editing ? 'Save' : 'Make the course'),
          ),
        ],
      ),
    );
  }
}

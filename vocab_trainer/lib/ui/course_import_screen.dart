// Import a course: choose a folder with a folder for each deck (see
// lib/import/course_folder.dart for the layout), check its title, language,
// daily goal and end date, import, then see what was imported and skipped.

import 'package:flutter/material.dart';

import '../data/languages.dart';
import '../import/course_folder.dart';
import '../import/folder_card_source.dart';
import '../import/saf_folder.dart';
import '../support/developer_report.dart';
import 'core_screens.dart';
import 'language_picker.dart';
import 'pace_fields.dart';

class CourseImportScreen extends StatefulWidget {
  const CourseImportScreen({
    super.key,
    required this.screens,
    this.pickFolder = SafFolder.pick,
  });

  final CoreScreens screens;

  /// Opens the folder picker (Android's in the app; a stand-in in tests).
  final Future<FolderAccess?> Function() pickFolder;

  @override
  State<CourseImportScreen> createState() => _CourseImportScreenState();
}

class _CourseImportScreenState extends State<CourseImportScreen> {
  CoreScreens get _screens => widget.screens;

  final _title = TextEditingController();
  final _language = TextEditingController();
  final _goal = TextEditingController();
  DateTime? _endDate;

  CourseFolder? _folder;
  bool _busy = false;
  String? _error;
  ({int? courseId, int cards, List<String> problems})? _result;

  String? get _languageCode =>
      languageCodeFromText(_language.text, _screens.settings);

  bool get _canImport =>
      !_busy &&
      _folder != null &&
      _folder!.decks.isNotEmpty &&
      _title.text.trim().isNotEmpty &&
      _languageCode != null;

  @override
  void initState() {
    super.initState();
    for (final c in [_title, _language]) {
      c.addListener(_redraw);
    }
  }

  void _redraw() => setState(() {});

  @override
  void dispose() {
    for (final c in [_title, _language]) {
      c
        ..removeListener(_redraw)
        ..dispose();
    }
    _goal.dispose();
    super.dispose();
  }

  Future<void> _chooseFolder() async {
    final picked = await widget.pickFolder();
    if (picked == null) return; // Backed out of the picker.
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final folder = await CourseFolder.read(picked);
      if (!mounted) return;
      setState(() {
        _folder = folder;
        if (_title.text.trim().isEmpty) _title.text = folder.name;
        if (_language.text.trim().isEmpty) {
          final guess = suggestLanguage(
            folder.name,
            customLanguageOptions(_screens.settings),
          );
          if (guess != null) _language.text = guess.label;
        }
        if (folder.decks.isEmpty) {
          _error = 'No deck folders found in "${folder.name}": each deck '
              'needs a folder of its own with a .csv list in it.';
        }
      });
    } on Exception catch (e) {
      setState(() => _error = 'Couldn\'t read the folder: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final folder = _folder!;
    final code = _languageCode!;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final prepared = await PreparedCourse.prepare(
        library: _screens.library,
        folder: folder,
        languageCode: code,
      );
      if (!mounted) return;
      final bad = prepared.unplayableFiles;
      if (bad.isNotEmpty && !await _askAboutUnplayable(bad)) {
        await prepared.discard();
        if (mounted) {
          setState(() => _error = 'Import cancelled. Nothing was imported.');
        }
        return;
      }
      final result = await prepared.commit(
        courses: _screens.courses,
        title: _title.text.trim(),
        languageCode: code,
        description: folder.description ?? '',
        dailyGoal: parseGoal(_goal.text),
        endDate: _endDate,
      );
      if (mounted) setState(() => _result = result);
    } catch (e) {
      if (mounted) setState(() => _error = 'Import failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Some audio can't be played: offer to tell the developer (then import
  /// the rest) or cancel. Returns true to go ahead.
  Future<bool> _askAboutUnplayable(List<String> files) async {
    const shown = 6;
    final list = [
      for (final f in files.take(shown)) '• $f',
      if (files.length > shown) '…and ${files.length - shown} more',
    ].join('\n');
    final tell = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('Some audio can\'t be played'),
        content: SingleChildScrollView(
          child: Text(
            'The app can\'t play ${files.length == 1 ? 'this file' : 'these files'}:'
            '\n\n$list\n\nWould you like to tell the developer, so the '
            'format can be added? Everything else will still be imported.',
          ),
        ),
        actionsOverflowDirection: VerticalDirection.down,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Tell the developer'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('No, I made a mistake'),
          ),
        ],
      ),
    );
    if (tell != true) return false;
    await emailUnsupportedAudioReport(files);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final result = _result;
    return Scaffold(
      appBar: AppBar(title: const Text('Import a course')),
      body: result == null ? _buildForm(context) : _buildSummary(result),
    );
  }

  Widget _buildForm(BuildContext context) {
    final theme = Theme.of(context);
    final folder = _folder;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        OutlinedButton.icon(
          onPressed: _busy ? null : _chooseFolder,
          icon: const Icon(Icons.folder_open),
          label: Text(folder == null ? 'Choose folder' : folder.name),
        ),
        if (folder == null) ...[
          const SizedBox(height: 8),
          Text(
            'A folder with a folder inside it for each deck, numbered in '
            'the order to learn them ("01 Greetings", "02 Food"). Each deck '
            'folder is like one for Import a deck: a .csv list, and its '
            'audio if you have it. An about.txt file in the course folder '
            'becomes the course\'s description.',
            style: theme.textTheme.bodySmall,
          ),
        ],
        if (folder != null && folder.decks.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            '${folder.decks.length} deck${folder.decks.length == 1 ? '' : 's'}: '
            '${[for (final d in folder.decks) deckNameFromFolder(d.name)].join(', ')}',
            style: theme.textTheme.bodySmall,
          ),
          for (final skip in folder.skipped)
            Text('Left out: $skip', style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Course title'),
        ),
        const SizedBox(height: 12),
        LanguagePicker(controller: _language, settings: _screens.settings),
        const SizedBox(height: 12),
        PaceFields(
          goal: _goal,
          endDate: _endDate,
          onEndDate: (day) => setState(() => _endDate = day),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: _canImport ? _import : null,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Import'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
        ],
      ],
    );
  }

  Widget _buildSummary(({int? courseId, int cards, List<String> problems}) r) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          r.courseId == null
              ? 'Nothing was imported.'
              : 'Imported "${_title.text.trim()}": ${r.cards} '
                    'card${r.cards == 1 ? '' : 's'}.',
          style: theme.textTheme.titleMedium,
        ),
        if (r.courseId != null)
          const Text(
            'It\'s on your Home screen. Any deck without audio gets it '
            'there (Generate).',
          ),
        if (r.problems.isNotEmpty) ...[
          const SizedBox(height: 12),
          Text('Skipped:', style: theme.textTheme.titleSmall),
          for (final problem in r.problems) Text('• $problem'),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

// The language box: a text box with a filtered list underneath (type "fre"
// and French appears), and "Custom…" at the bottom for anything not listed.
// Used when importing a deck and, in the AI app, when creating one.

import 'package:flutter/material.dart';

import '../data/languages.dart';
import '../data/settings.dart';

/// Languages added with "Custom…" before.
List<LanguageOption> customLanguageOptions(Settings settings) => [
  for (final MapEntry(key: code, value: name)
      in settings.customLanguages.entries)
    LanguageOption(code, name),
];

/// The list: the common languages and your custom ones, by name.
List<LanguageOption> languageOptions(Settings settings) =>
    [...commonLanguages, ...customLanguageOptions(settings)]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

/// The language code for the box's text: an entry from the list
/// ("French (fr-FR)" → fr-FR), or a code typed in by hand. Null if it's
/// neither.
String? languageCodeFromText(String text, Settings settings) {
  text = text.trim();
  for (final option in languageOptions(settings)) {
    if (option.label == text) return option.code;
  }
  return isLanguageCode(text) ? text : null;
}

class LanguagePicker extends StatefulWidget {
  const LanguagePicker({
    super.key,
    required this.controller,
    required this.settings,
  });

  /// Holds the box's text. Read it with [languageCodeFromText]; set it to an
  /// option's label to pick that language.
  final TextEditingController controller;

  /// Where languages added with "Custom…" are remembered.
  final Settings settings;

  @override
  State<LanguagePicker> createState() => _LanguagePickerState();
}

class _LanguagePickerState extends State<LanguagePicker> {
  /// The last thing typed into the box that isn't from the list ("Klingon"),
  /// to start the Custom box with.
  String _typed = '';

  /// The "Custom…" entry at the bottom of the list. Its value is a stand-in
  /// object; choosing it opens the Custom box instead of picking a language.
  static const _custom = LanguageOption('', 'Custom…');

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_textChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_textChanged);
    super.dispose();
  }

  void _textChanged() {
    final text = widget.controller.text.trim();
    if (text != _custom.name &&
        !languageOptions(widget.settings).any((o) => o.label == text)) {
      _typed = text;
    }
  }

  /// Something was picked from the list. Only "Custom…" needs anything
  /// doing: ask for the language, remember it, and fill it in.
  Future<void> _picked(LanguageOption? option) async {
    if (!identical(option, _custom)) return;
    final added = await showDialog<LanguageOption>(
      context: context,
      builder: (_) => _CustomLanguageDialog(
        initialName: _typed,
        custom: widget.settings.customLanguages,
      ),
    );
    if (!mounted) return;
    if (added == null) {
      widget.controller.clear(); // Cancelled: don't leave "Custom…" there.
      return;
    }
    // A name like "German" turns into the listed German, which needs no
    // remembering.
    if (!commonLanguages.contains(added)) {
      await widget.settings.addCustomLanguage(added.code, added.name);
    }
    if (!mounted) return;
    setState(() {}); // The list now includes it.
    widget.controller.text = added.label;
  }

  @override
  Widget build(BuildContext context) {
    return DropdownMenu<LanguageOption>(
      controller: widget.controller,
      label: const Text('Language'),
      helperText: 'Not listed? Choose Custom… at the bottom',
      expandedInsets: EdgeInsets.zero, // Full width.
      enableFilter: true,
      // Filter as usual, but always keep "Custom…": typing "Klingon" leaves
      // just that entry.
      filterCallback: (entries, filter) => [
        for (final entry in entries)
          if (identical(entry.value, _custom) ||
              entry.label.toLowerCase().contains(filter.toLowerCase()))
            entry,
      ],
      requestFocusOnTap: true,
      menuHeight: 300,
      onSelected: _picked,
      dropdownMenuEntries: [
        for (final option in languageOptions(widget.settings))
          DropdownMenuEntry(value: option, label: option.label),
        DropdownMenuEntry(value: _custom, label: _custom.name),
      ],
    );
  }
}

/// The box "Custom…" opens: the language's name, and its code if known.
/// Closes with the language (see `customLanguage` in languages.dart), or
/// with nothing if cancelled.
class _CustomLanguageDialog extends StatefulWidget {
  const _CustomLanguageDialog({
    required this.initialName,
    required this.custom,
  });

  /// What was typed in the language box, if anything.
  final String initialName;

  /// Custom languages added before, {code: name}.
  final Map<String, String> custom;

  @override
  State<_CustomLanguageDialog> createState() => _CustomLanguageDialogState();
}

class _CustomLanguageDialogState extends State<_CustomLanguageDialog> {
  // `late`: made the first time it's used (in build), by which point
  // `widget` is available. Like functools.cached_property in Python.
  late final _name = TextEditingController(text: widget.initialName);
  final _code = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    super.dispose();
  }

  bool get _codeOk =>
      _code.text.trim().isEmpty || isLanguageCode(_code.text.trim());

  bool get _canAdd => _name.text.trim().isNotEmpty && _codeOk;

  void _add() => Navigator.of(context).pop(
    customLanguage(name: _name.text, code: _code.text, custom: widget.custom),
  );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Custom language'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _name,
            autofocus: true,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'e.g. Scottish Gaelic',
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _code,
            decoration: InputDecoration(
              labelText: 'Code (optional)',
              hintText: 'e.g. gd',
              helperText:
                  'Leave blank if you\'re not sure. A code will '
                  'help future speech features.',
              helperMaxLines: 3,
              errorText: _codeOk ? null : 'Codes look like gd or gd-GB',
            ),
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) {
              if (_canAdd) _add();
            },
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _canAdd ? _add : null, child: const Text('Add')),
      ],
    );
  }
}

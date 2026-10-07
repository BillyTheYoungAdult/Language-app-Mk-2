// A small "edit this text" pop-up: a course's title or description, say. And
// an ⓘ button that explains something.

import 'package:flutter/material.dart';

/// Shows [title] with a text field holding [initial]; returns the new text
/// (trimmed), or null if cancelled. [multiline] gives a taller box.
Future<String?> editText(
  BuildContext context, {
  required String title,
  required String initial,
  String? label,
  bool multiline = false,
  bool allowEmpty = false,
}) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _TextDialog(
      title: title,
      initial: initial,
      label: label,
      multiline: multiline,
    ),
  );
  if (result == null || (!allowEmpty && result.isEmpty)) return null;
  return result;
}

/// The pop-up owns its text controller, so the controller lasts until the
/// pop-up has finished closing (throwing it away as soon as the answer is
/// back would break the closing animation).
class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.initial,
    required this.label,
    required this.multiline,
  });

  final String title;
  final String initial;
  final String? label;
  final bool multiline;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      minLines: widget.multiline ? 4 : 1,
      maxLines: widget.multiline ? 10 : 1,
      textCapitalization: TextCapitalization.sentences,
      decoration: InputDecoration(
        labelText: widget.label,
        border: widget.multiline ? const OutlineInputBorder() : null,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
        child: const Text('Save'),
      ),
    ],
  );
}

/// An ⓘ button that explains something in a pop-up.
class InfoButton extends StatelessWidget {
  const InfoButton({super.key, required this.title, required this.text});

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => IconButton(
    icon: const Icon(Icons.info_outline),
    tooltip: title,
    visualDensity: VisualDensity.compact,
    onPressed: () => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(text)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Got it'),
          ),
        ],
      ),
    ),
  );
}

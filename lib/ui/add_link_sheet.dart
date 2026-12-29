import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../core/l10n.dart';
import '../services/download_service.dart';

Future<void> showAddLinkSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 4,
        bottom: MediaQuery.of(sheetContext).viewInsets.bottom + 24,
      ),
      child: _AddLinkForm(parentContext: context),
    ),
  );
}

class _AddLinkForm extends StatefulWidget {
  const _AddLinkForm({required this.parentContext});
  final BuildContext parentContext;

  @override
  State<_AddLinkForm> createState() => _AddLinkFormState();
}

class _AddLinkFormState extends State<_AddLinkForm> {
  final _controller = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted || data?.text == null) return;
    setState(() => _controller.text = data!.text!.trim());
  }

  Future<void> _submit() async {
    final text = _controller.text.trim();
    final l = L10n.of(context);
    if (text.isEmpty) return;
    if (!RegExp(r'^\d{15,30}$').hasMatch(text) &&
        !text.startsWith('http') &&
        !text.contains('reddit.') &&
        !text.contains('redd.it') &&
        !text.contains('x.com') &&
        !text.contains('twitter.com') &&
        !text.contains('twimg.com') &&
        !text.contains('pinterest.') &&
        !text.contains('pin.it') &&
        !text.contains('pinimg.com')) {
      showSnack(widget.parentContext, l.t('not_a_link'));
      return;
    }
    setState(() => _busy = true);
    final count = await context.read<DownloadService>().enqueue(text);
    if (!mounted) return;
    setState(() => _busy = false);
    Navigator.of(context).pop();
    final message = count == 0
        ? l.t('already_saved')
        : count == 1
        ? l.t('download_started')
        : '$count links added to the queue';
    showSnack(widget.parentContext, message);
  }

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l.t('add_link_title'),
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          l.t('paste_link'),
          style: TextStyle(
            fontSize: 13,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
          ),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _controller,
          autofocus: true,
          minLines: 1,
          maxLines: 4,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            hintText: 'https://…',
            prefixIcon: const Icon(Icons.link_rounded),
            suffixIcon: IconButton(
              tooltip: 'Paste',
              onPressed: _paste,
              icon: const Icon(Icons.content_paste_rounded),
            ),
          ),
          onSubmitted: (_) => _busy ? null : _submit(),
        ),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _busy ? null : _submit,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.download_rounded),
            label: Text(_busy ? '…' : l.t('download')),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          l.t('sunset_body'),
          style: TextStyle(
            fontSize: 12,
            height: 1.4,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
          ),
        ),
      ],
    );
  }
}

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../app.dart';
import '../core/l10n.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../services/tools_service.dart';

class ToolsPage extends StatelessWidget {
  const ToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: Text(l.t('tools'))),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
        children: [
          Card(
            color: theme.colorScheme.primary,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  const Icon(
                    Icons.auto_fix_high_rounded,
                    color: Colors.white,
                    size: 30,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          l.t('tools_title'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          l.t('tools_sub'),
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          _ToolCard(
            icon: Icons.music_note_rounded,
            title: l.t('tool_mp3'),
            subtitle: l.t('tool_mp3_sub'),
            op: ToolOp.mp3,
          ),
          _ToolCard(
            icon: Icons.compress_rounded,
            title: l.t('tool_compress'),
            subtitle: l.t('tool_compress_sub'),
            op: ToolOp.compress,
          ),
          _ToolCard(
            icon: Icons.content_cut_rounded,
            title: l.t('tool_trim'),
            subtitle: l.t('tool_trim_sub'),
            op: ToolOp.trim,
          ),
          _ToolCard(
            icon: Icons.gif_box_outlined,
            title: l.t('tool_gif'),
            subtitle: l.t('tool_gif_sub'),
            op: ToolOp.gifToMp4,
          ),
          _ToolCard(
            icon: Icons.swap_horiz_rounded,
            title: l.t('tool_convert'),
            subtitle: l.t('tool_convert_sub'),
            op: ToolOp.convert,
          ),
        ],
      ),
    );
  }
}

class _ToolCard extends StatelessWidget {
  const _ToolCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.op,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final ToolOp op;

  Future<void> _start(BuildContext context) async {
    final picked = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        'mp4',
        'mov',
        'mkv',
        'webm',
        'gif',
        'mp3',
        'm4a',
        'aac',
        'wav',
        'jpg',
        'png',
      ],
    );
    final path = picked.isEmpty ? null : picked.first.path;
    if (path == null || !context.mounted) return;

    var start = 0;
    var end = 0;
    var crf = 27;

    if (op == ToolOp.trim) {
      final values = await _askTrim(context);
      if (values == null) return;
      start = values.$1;
      end = values.$2;
    }
    if (op == ToolOp.compress) {
      final value = await _askCrf(context);
      if (value == null) return;
      crf = value;
    }

    if (!context.mounted) return;
    final store = context.read<MediaStore>();
    final tools = context.read<ToolsService>();

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const PopScope(
        canPop: false,
        child: Center(
          child: Card(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 14),
                  Text('Working…'),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    final result = await tools.run(
      op,
      path,
      startMs: start,
      endMs: end,
      crf: crf,
    );
    if (!context.mounted) return;
    Navigator.of(context).pop();

    if (!result.ok) {
      showSnack(context, result.error ?? 'Conversion failed');
      return;
    }
    final file = File(result.path!);
    await store.add(
      MediaItem(
        path: file.path,
        title: '${title} · ${DateTime.now().millisecondsSinceEpoch % 100000}',
        kind: op == ToolOp.mp3 ? MediaKind.audio : MediaKind.video,
        sizeBytes: await file.length(),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (!context.mounted) return;
    showSnack(context, 'Saved to your library');
  }

  Future<(int, int)?> _askTrim(BuildContext context) async {
    final start = TextEditingController(text: '0');
    final end = TextEditingController(text: '15');
    final result = await showDialog<(int, int)>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Trim video'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: start,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Start (seconds)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: end,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'End (seconds)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final s = (double.tryParse(start.text) ?? 0) * 1000;
              final e = (double.tryParse(end.text) ?? 0) * 1000;
              Navigator.pop(context, (s.round(), e.round()));
            },
            child: const Text('Trim'),
          ),
        ],
      ),
    );
    return result;
  }

  Future<int?> _askCrf(BuildContext context) async {
    var crf = 27.0;
    return showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Compress'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('CRF ${crf.round()}'),
              Slider(
                value: crf,
                min: 20,
                max: 32,
                divisions: 12,
                onChanged: (value) => setState(() => crf = value),
              ),
              const Text(
                'Lower CRF keeps more detail.',
                style: TextStyle(fontSize: 11),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, crf.round()),
              child: const Text('Start'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: Theme.of(
              context,
            ).colorScheme.primary.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: Theme.of(context).colorScheme.primary),
        ),
        title: Text(
          title,
          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
        subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: () => _start(context),
      ),
    );
  }
}

// End of tools page.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../app.dart';
import '../core/l10n.dart';
import '../core/utils.dart';
import '../data/media_store.dart';
import '../data/models.dart';
import '../data/settings.dart';
import '../services/tools_service.dart';
import '../services/vault_service.dart';
import '../ui/common.dart';

class ItemDetailsPage extends StatefulWidget {
  const ItemDetailsPage({super.key, required this.item});
  final MediaItem item;

  @override
  State<ItemDetailsPage> createState() => _ItemDetailsPageState();
}

class _ItemDetailsPageState extends State<ItemDetailsPage> {
  late MediaItem _item;
  VideoPlayerController? _controller;
  String? _playPath;
  bool _ready = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _item = widget.item;
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      var path = _item.path;
      if (_item.vaulted) {
        final file = await context.read<VaultService>().openForPlayback(_item);
        path = file.path;
      }
      _playPath = path;
      // GIFs are animated images, not videos. Feeding them to the video player
      // is what produced the blank/green frame and stopped them animating.
      if (_item.kind == MediaKind.video) {
        final settings = context.read<Settings>();
        final controller = VideoPlayerController.file(
          File(path),
          videoPlayerOptions: VideoPlayerOptions(
            allowBackgroundPlayback: settings.backgroundAudio,
            mixWithOthers: settings.backgroundAudio,
          ),
          viewType: settings.useSurfaceView
              ? VideoViewType.platformView
              : VideoViewType.textureView,
        );
        await controller.initialize();
        await controller.setLooping(true);
        await controller.play();
        if (!mounted) {
          await controller.dispose();
          return;
        }
        _controller = controller;
      }
      if (mounted) setState(() => _ready = true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = 'Could not open this file.';
          _ready = true;
        });
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _share() async {
    final path = _playPath;
    if (path == null || !File(path).existsSync()) return;
    await SharePlus.instance.share(
      ShareParams(files: [XFile(path)], text: _item.title),
    );
  }

  Future<void> _openExternal() async {
    final path = _playPath;
    if (path == null) return;
    await OpenFilex.open(path);
  }

  Future<void> _toggleVault() async {
    final vault = context.read<VaultService>();
    final store = context.read<MediaStore>();
    final settings = context.read<Settings>();
    try {
      final MediaItem next;
      if (_item.vaulted) {
        next = await vault.decryptFromVault(_item, settings.downloadDir);
        await store.update(next);
      } else {
        if (!vault.hasPin) {
          showSnack(context, 'Set a Vault PIN first, in the Vault tab.');
          return;
        }
        next = await vault.encryptIntoVault(_item);
        await store.update(next);
      }
      if (!mounted) return;
      await _controller?.dispose();
      _controller = null;
      _playPath = null;
      setState(() {
        _item = next;
        _ready = false;
      });
      await _prepare();
      if (mounted) {
        showSnack(
          context,
          _item.vaulted ? 'Moved to Vault' : 'Removed from Vault',
        );
      }
    } catch (e) {
      showSnack(context, 'Could not change vault state');
    }
  }

  Future<void> _runTool(ToolOp op) async {
    final tools = context.read<ToolsService>();
    final store = context.read<MediaStore>();
    var start = 0;
    var end = 0;
    var crf = 27;

    if (op == ToolOp.trim) {
      final values = await _askTrim();
      if (values == null) return;
      start = values.$1;
      end = values.$2;
    }
    if (op == ToolOp.compress) {
      final value = await _askQuality();
      if (value == null) return;
      crf = value;
    }

    if (!mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(
        child: Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: CircularProgressIndicator(),
          ),
        ),
      ),
    );

    final result = await tools.run(
      op,
      _playPath ?? _item.path,
      startMs: start,
      endMs: end,
      crf: crf,
    );
    if (!mounted) return;
    Navigator.of(context).pop();

    if (!result.ok) {
      showSnack(context, result.error ?? 'Conversion failed');
      return;
    }
    final out = File(result.path!);
    final kind = op == ToolOp.mp3 ? MediaKind.audio : MediaKind.video;
    final created = await store.add(
      MediaItem(
        path: out.path,
        title: '${_item.title} · ${op.title}',
        sourceUrl: _item.sourceUrl,
        kind: kind,
        sizeBytes: await out.length(),
        createdAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    if (!mounted) return;
    showSnack(context, 'Saved to your library');
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => ItemDetailsPage(item: created)),
    );
  }

  Future<(int, int)?> _askTrim() async {
    final startController = TextEditingController(text: '0');
    final endController = TextEditingController(text: '15');
    final result = await showDialog<(int, int)>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Trim video'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: startController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Start (seconds)'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: endController,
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
              final start = (double.tryParse(startController.text) ?? 0) * 1000;
              final end = (double.tryParse(endController.text) ?? 0) * 1000;
              Navigator.pop(context, (start.round(), end.round()));
            },
            child: const Text('Trim'),
          ),
        ],
      ),
    );
    return result;
  }

  Future<int?> _askQuality() async {
    var crf = 27.0;
    final result = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('Compress'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Quality ${31 - crf.round()} · ${_crfLabel(crf)}'),
              Slider(
                value: crf,
                min: 20,
                max: 32,
                divisions: 12,
                onChanged: (value) => setState(() => crf = value),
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
              child: const Text('Compress'),
            ),
          ],
        ),
      ),
    );
    return result;
  }

  String _crfLabel(double crf) {
    if (crf <= 23) return 'high quality, larger file';
    if (crf <= 27) return 'balanced';
    return 'small file, softer detail';
  }

  Future<void> _rename() async {
    final name = await promptText(
      context,
      title: 'Rename',
      initial: _item.title,
    );
    if (name == null || name.isEmpty) return;
    final updated = _item.copyWith(title: name);
    await context.read<MediaStore>().update(updated);
    if (mounted) setState(() => _item = updated);
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this item?'),
        content: Text(
          _item.vaulted
              ? 'Vault files are deleted permanently.'
              : 'The file moves to Trash and can be restored later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final store = context.read<MediaStore>();
    if (_item.vaulted) {
      await store.deleteForever(_item);
    } else {
      await store.moveToTrash(_item);
    }
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<MediaStore>();
    final live = store.all.firstWhere(
      (e) => e.id == _item.id,
      orElse: () => _item,
    );
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(live.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: L10n.of(context).t('rename'),
            onPressed: _rename,
            icon: const Icon(Icons.drive_file_rename_outline_rounded),
          ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              switch (value) {
                case 'open':
                  await _openExternal();
                case 'share':
                  await _share();
                case 'delete':
                  await _delete();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(value: 'open', child: Text('Open with')),
              PopupMenuItem(value: 'share', child: Text('Share')),
              PopupMenuItem(value: 'delete', child: Text('Delete')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 40),
        children: [
          AspectRatio(
            aspectRatio: _controller != null && _controller!.value.isInitialized
                ? _controller!.value.aspectRatio
                : 16 / 9,
            child: Container(
              color: Colors.black,
              alignment: Alignment.center,
              child: !_ready
                  ? const CircularProgressIndicator()
                  : _error != null
                  ? Text(_error!, style: const TextStyle(color: Colors.white70))
                  : _controller != null
                  ? _VideoSurface(controller: _controller!)
                  : _playPath != null &&
                        (live.kind == MediaKind.image ||
                            live.kind == MediaKind.gif)
                  ? Image.file(
                      File(_playPath!),
                      fit: BoxFit.contain,
                      gaplessPlayback: true,
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white38,
                        size: 48,
                      ),
                    )
                  : Icon(
                      live.kind == MediaKind.audio
                          ? Icons.graphic_eq_rounded
                          : Icons.broken_image_outlined,
                      color: Colors.white38,
                      size: 48,
                    ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  live.title,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: const Icon(Icons.category_outlined, size: 15),
                      label: Text(live.kind.label),
                    ),
                    if (live.subreddit != null)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.tag_rounded, size: 15),
                        label: Text(
                          live.subreddit == 'X' ? 'X' : 'r/${live.subreddit}',
                        ),
                      ),
                    if (live.author != null)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(
                          Icons.person_outline_rounded,
                          size: 15,
                        ),
                        label: Text(
                          live.subreddit == 'X'
                              ? '@${live.author}'
                              : 'u/${live.author}',
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '${formatBytes(live.sizeBytes)}'
                  '${live.durationMs > 0 ? ' · ${formatDuration(live.durationMs)}' : ''}'
                  ' · ${formatDate(live.createdAt)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                  ),
                ),
                if (live.tagList.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    children: live.tagList
                        .map(
                          (tag) => Chip(
                            label: Text('#$tag'),
                            visualDensity: VisualDensity.compact,
                          ),
                        )
                        .toList(),
                  ),
                ],
                const SizedBox(height: 20),
                Text(
                  'Actions',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _action(Icons.ios_share_rounded, 'Share', _share),
                    _action(Icons.open_in_new_rounded, 'Open', _openExternal),
                    _action(
                      live.vaulted
                          ? Icons.lock_open_rounded
                          : Icons.lock_outline_rounded,
                      live.vaulted ? 'Unvault' : 'Vault',
                      _toggleVault,
                    ),
                    if (live.kind.isVideoLike) ...[
                      _action(
                        Icons.music_note_rounded,
                        'MP3',
                        () => _runTool(ToolOp.mp3),
                      ),
                      _action(
                        Icons.compress_rounded,
                        'Compress',
                        () => _runTool(ToolOp.compress),
                      ),
                      _action(
                        Icons.content_cut_rounded,
                        'Trim',
                        () => _runTool(ToolOp.trim),
                      ),
                    ],
                    if (live.kind == MediaKind.gif)
                      _action(
                        Icons.movie_outlined,
                        'To MP4',
                        () => _runTool(ToolOp.gifToMp4),
                      ),
                  ],
                ),
                const SizedBox(height: 24),
                _metaRow('File', _item.path),
                if (live.sourceUrl != null) _metaRow('Source', live.sourceUrl!),
                if (live.collectionId != null)
                  _metaRow(
                    'Collection',
                    store.collectionById(live.collectionId)?.name ?? '—',
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _action(IconData icon, String label, VoidCallback onTap) {
    return SizedBox(
      width: 88,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: Theme.of(
              context,
            ).colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            children: [
              Icon(icon, size: 22),
              const SizedBox(height: 6),
              Text(
                label,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metaRow(String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 74,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.45),
              ),
            ),
          ),
          Expanded(
            child: SelectableText(value, style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }
}

class _VideoSurface extends StatefulWidget {
  const _VideoSurface({required this.controller});
  final VideoPlayerController controller;

  @override
  State<_VideoSurface> createState() => _VideoSurfaceState();
}

class _VideoSurfaceState extends State<_VideoSurface> {
  @override
  Widget build(BuildContext context) {
    final value = widget.controller.value;
    return GestureDetector(
      onTap: () {
        if (value.isPlaying) {
          widget.controller.pause();
        } else {
          widget.controller.play();
        }
        setState(() {});
      },
      child: Stack(
        alignment: Alignment.center,
        children: [
          VideoPlayer(widget.controller),
          if (!value.isPlaying)
            const Icon(
              Icons.play_circle_fill_rounded,
              size: 64,
              color: Colors.white70,
            ),
          Positioned(
            left: 12,
            right: 12,
            bottom: 8,
            child: VideoProgressIndicator(
              widget.controller,
              allowScrubbing: true,
              colors: const VideoProgressColors(
                playedColor: Colors.white,
                bufferedColor: Colors.white30,
                backgroundColor: Colors.white12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

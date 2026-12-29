import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import '../app.dart';
import '../core/app_logger.dart';
import '../data/models.dart';
import '../data/playback_store.dart';
import '../data/settings.dart';
import '../services/vault_service.dart';
import 'item_details.dart';

/// A clean, full-screen viewer for the library grid.
///
/// Tapping an item opens it here with no title, chips or metadata. Swipe left
/// and right to move through the same filtered, sorted list the grid showed.
/// Tap once to reveal minimal controls; tap again to hide them.
class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.items,
    this.initialIndex = 0,
  });

  final List<MediaItem> items;
  final int initialIndex;

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<MediaViewerPage> {
  late final PageController _pageController;
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.items.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.items.length - 1).toInt();
    _pageController = PageController(initialPage: _index);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    _pageController.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: IconButton(
            color: Colors.white,
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: PageView.builder(
        controller: _pageController,
        itemCount: widget.items.length,
        onPageChanged: (value) => setState(() => _index = value),
        itemBuilder: (context, index) => MediaViewerTile(
          item: widget.items[index],
          active: index == _index,
          onRequestInfo: () =>
              pushPage(context, ItemDetailsPage(item: widget.items[index])),
        ),
      ),
    );
  }
}

/// One media item inside the viewer. Video tiles own their controller so it is
/// released when the viewer is closed.
class MediaViewerTile extends StatefulWidget {
  const MediaViewerTile({
    super.key,
    required this.item,
    required this.active,
    required this.onRequestInfo,
  });

  final MediaItem item;
  final bool active;
  final VoidCallback onRequestInfo;

  @override
  State<MediaViewerTile> createState() => _MediaViewerTileState();
}

class _MediaViewerTileState extends State<MediaViewerTile> {
  String? _path;
  VideoPlayerController? _video;
  PlaybackStore? _playback;
  DateTime _lastSavedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _resumed = false;
  bool _loading = true;
  String? _error;
  bool _controls = false;
  bool _muted = false;
  bool _looping = true;
  double _speed = 1;
  String? _feedback;
  Timer? _hideTimer;
  Timer? _feedbackTimer;
  double _doubleTapX = 0;

  @override
  void initState() {
    super.initState();
    _prepare();
  }

  @override
  void didUpdateWidget(covariant MediaViewerTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active) {
      _video?.play();
    } else {
      _video?.pause();
      _hideControls();
    }
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _feedbackTimer?.cancel();
    final controller = _video;
    final id = widget.item.id;
    if (controller != null && id != null && _playback != null) {
      unawaited(_playback!.save(id, controller.value.position.inMilliseconds));
    }
    controller?.removeListener(_onVideoTick);
    unawaited(controller?.dispose());
    super.dispose();
  }

  Future<void> _prepare() async {
    try {
      final playback = context.read<PlaybackStore>();
      _playback = playback;
      var path = widget.item.path;
      if (widget.item.vaulted) {
        final file = await context.read<VaultService>().openForPlayback(
          widget.item,
        );
        path = file.path;
      }
      if (widget.item.kind == MediaKind.video) {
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
        final id = widget.item.id;
        if (id != null) {
          final saved = await playback.position(id);
          if (saved != null &&
              saved > 5000 &&
              controller.value.duration >
                  Duration(milliseconds: saved + 5000)) {
            await controller.seekTo(Duration(milliseconds: saved));
            _resumed = true;
          }
        }
        await controller.play();
        if (!mounted) {
          await controller.dispose();
          return;
        }
        controller.addListener(_onVideoTick);
        _video = controller;
      }
      if (!mounted) return;
      setState(() {
        _path = path;
        _loading = false;
      });
      if (_resumed) _flashFeedback('Resumed playback');
    } catch (e) {
      AppLogger.log('viewer', '${widget.item.path}: $e');
      if (!mounted) return;
      setState(() {
        _error = 'This file could not be opened.';
        _loading = false;
      });
    }
  }

  void _onVideoTick() {
    final controller = _video;
    final id = widget.item.id;
    final playback = _playback;
    if (controller != null &&
        id != null &&
        playback != null &&
        controller.value.isInitialized) {
      final now = DateTime.now();
      if (now.difference(_lastSavedAt) >= const Duration(seconds: 5)) {
        _lastSavedAt = now;
        unawaited(playback.save(id, controller.value.position.inMilliseconds));
      }
    }
    if (mounted) setState(() {});
  }

  void _showControls({bool autoHide = true}) {
    if (!mounted) return;
    setState(() => _controls = true);
    _hideTimer?.cancel();
    if (autoHide) {
      _hideTimer = Timer(const Duration(seconds: 4), _hideControls);
    }
  }

  void _hideControls() {
    _hideTimer?.cancel();
    if (mounted && _controls) setState(() => _controls = false);
  }

  void _flashFeedback(String text) {
    if (!mounted) return;
    setState(() => _feedback = text);
    _feedbackTimer?.cancel();
    _feedbackTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _feedback = null);
    });
  }

  Future<void> _seek(Duration delta) async {
    final controller = _video;
    if (controller == null || !controller.value.isInitialized) return;
    var target = controller.value.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (target > controller.value.duration) target = controller.value.duration;
    await controller.seekTo(target);
    _flashFeedback(delta.inSeconds < 0 ? '« 10s' : '10s »');
    _showControls();
  }

  Future<void> _togglePlay() async {
    final controller = _video;
    if (controller == null || !controller.value.isInitialized) return;
    if (controller.value.isPlaying) {
      await controller.pause();
    } else {
      await controller.play();
    }
    _showControls();
  }

  Future<void> _toggleMute() async {
    final controller = _video;
    if (controller == null) return;
    _muted = !_muted;
    await controller.setVolume(_muted ? 0 : 1);
    _showControls(autoHide: false);
    setState(() {});
  }

  Future<void> _toggleLoop() async {
    final controller = _video;
    if (controller == null) return;
    _looping = !_looping;
    await controller.setLooping(_looping);
    _showControls(autoHide: false);
    setState(() {});
  }

  Future<void> _enterPip() async {
    try {
      await const MethodChannel('com.redv/pip').invokeMethod('enter');
    } catch (_) {
      // PiP is not available on this device/version.
    }
  }

  Future<void> _showPlayerSettings() async {
    final controller = _video;
    if (controller == null) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF121212),
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Player settings',
                  style: TextStyle(color: Colors.white),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.speed_rounded, color: Colors.white),
                title: const Text(
                  'Playback speed',
                  style: TextStyle(color: Colors.white),
                ),
                trailing: Text(
                  '${_speed}x',
                  style: const TextStyle(color: Colors.white70),
                ),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(_pickSpeed());
                },
              ),
              ListTile(
                leading: Icon(
                  _looping ? Icons.repeat_rounded : Icons.repeat_one_rounded,
                  color: Colors.white,
                ),
                title: Text(
                  _looping ? 'Loop: on' : 'Loop: off',
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () {
                  unawaited(_toggleLoop());
                  Navigator.pop(context);
                },
              ),
              ListTile(
                leading: Icon(
                  _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                  color: Colors.white,
                ),
                title: Text(
                  _muted ? 'Muted' : 'Sound on',
                  style: const TextStyle(color: Colors.white),
                ),
                onTap: () {
                  unawaited(_toggleMute());
                  Navigator.pop(context);
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.picture_in_picture_alt_rounded,
                  color: Colors.white,
                ),
                title: const Text(
                  'Picture in picture',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(_enterPip());
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.open_in_new_rounded,
                  color: Colors.white,
                ),
                title: const Text(
                  'Open with',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(OpenFilex.open(_path!));
                },
              ),
              ListTile(
                leading: const Icon(
                  Icons.info_outline_rounded,
                  color: Colors.white,
                ),
                title: const Text(
                  'Details',
                  style: TextStyle(color: Colors.white),
                ),
                onTap: () {
                  Navigator.pop(context);
                  widget.onRequestInfo();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _pickSpeed() async {
    final controller = _video;
    if (controller == null) return;
    final speed = await showModalBottomSheet<double>(
      context: context,
      backgroundColor: const Color(0xFF121212),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'Playback speed',
                style: TextStyle(color: Colors.white),
              ),
            ),
            for (final value in [0.5, 1.0, 1.25, 1.5, 2.0])
              ListTile(
                title: Text(
                  '${value}x',
                  style: const TextStyle(color: Colors.white),
                ),
                trailing: _speed == value
                    ? const Icon(Icons.check_rounded, color: Colors.white)
                    : null,
                onTap: () => Navigator.pop(context, value),
              ),
          ],
        ),
      ),
    );
    if (speed == null) return;
    await controller.setPlaybackSpeed(speed);
    if (!mounted) return;
    setState(() => _speed = speed);
    _showControls();
  }

  String _clock(Duration value) {
    final hours = value.inHours;
    final minutes = value.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = value.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Colors.white),
      );
    }
    if (_error != null || _path == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            _error ?? 'Missing file',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ),
      );
    }
    if (widget.item.kind == MediaKind.audio) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _controls ? _hideControls() : _showControls(),
        child: Stack(
          fit: StackFit.expand,
          children: [
            const Center(
              child: Icon(
                Icons.graphic_eq_rounded,
                color: Colors.white38,
                size: 72,
              ),
            ),
            if (_controls) _topControls(),
          ],
        ),
      );
    }
    if (widget.item.kind == MediaKind.video && _video != null) {
      if (_video!.value.hasError) return _fallbackView();
      return _videoView(_video!.value);
    }
    return _imageView();
  }

  Widget _fallbackView() {
    final thumb = widget.item.thumbPath;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _controls ? _hideControls() : _showControls(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (thumb != null && File(thumb).existsSync())
            Image.file(File(thumb), fit: BoxFit.contain)
          else
            const Center(
              child: Icon(
                Icons.play_circle_outline_rounded,
                color: Colors.white38,
                size: 64,
              ),
            ),
          if (_controls) _topControls(),
        ],
      ),
    );
  }

  Widget _imageView() {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _controls ? _hideControls() : _showControls(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            minScale: 1,
            maxScale: 5,
            child: Image.file(
              File(_path!),
              fit: BoxFit.contain,
              gaplessPlayback: true,
              filterQuality: FilterQuality.high,
              errorBuilder: (_, __, ___) => const Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white38,
                  size: 48,
                ),
              ),
            ),
          ),
          if (_controls) _topControls(),
        ],
      ),
    );
  }

  Widget _videoView(VideoPlayerValue value) {
    final ready = value.isInitialized && value.size.width > 0;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _controls ? _hideControls() : _showControls(),
      onDoubleTapDown: (details) => _doubleTapX = details.localPosition.dx,
      onDoubleTap: () {
        final width = MediaQuery.of(context).size.width;
        if (_doubleTapX < width / 3) {
          unawaited(_seek(const Duration(seconds: -10)));
        } else if (_doubleTapX > width * 2 / 3) {
          unawaited(_seek(const Duration(seconds: 10)));
        } else {
          unawaited(_togglePlay());
        }
      },
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: ready
                  ? AspectRatio(
                      aspectRatio: value.aspectRatio,
                      child: VideoPlayer(_video!),
                    )
                  : const CircularProgressIndicator(color: Colors.white),
            ),
            if (_feedback != null)
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.7),
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Text(
                    _feedback!,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
            if (_controls) _topControls(),
            if (_controls && ready) _videoControls(value),
          ],
        ),
      ),
    );
  }

  Widget _topControls() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xAA000000), Colors.transparent],
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            8,
            MediaQuery.of(context).padding.top + 4,
            8,
            18,
          ),
          child: Row(
            children: [
              IconButton(
                color: Colors.white,
                tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: () => Navigator.of(context).pop(),
              ),
              const Spacer(),
              IconButton(
                color: Colors.white,
                tooltip: 'Details',
                icon: const Icon(Icons.info_outline_rounded),
                onPressed: widget.onRequestInfo,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _videoControls(VideoPlayerValue value) {
    final controller = _video!;
    final duration = value.duration;
    final progress = duration.inMilliseconds > 0
        ? (value.position.inMilliseconds / duration.inMilliseconds)
              .clamp(0.0, 1.0)
              .toDouble()
        : 0.0;
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.bottomCenter,
            end: Alignment.topCenter,
            colors: [Color(0xCC000000), Colors.transparent],
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            20,
            12,
            MediaQuery.of(context).padding.bottom + 8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _controlButton(
                      Icons.replay_10_rounded,
                      'Back 10s',
                      () => unawaited(_seek(const Duration(seconds: -10))),
                    ),
                    _controlButton(
                      value.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      value.isPlaying ? 'Pause' : 'Play',
                      () => unawaited(_togglePlay()),
                    ),
                    _controlButton(
                      Icons.forward_10_rounded,
                      'Forward 10s',
                      () => unawaited(_seek(const Duration(seconds: 10))),
                    ),
                    _controlButton(
                      _muted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      _muted ? 'Unmute' : 'Mute',
                      _toggleMute,
                    ),
                    _controlButton(
                      _looping
                          ? Icons.repeat_rounded
                          : Icons.repeat_one_rounded,
                      'Loop',
                      _toggleLoop,
                    ),
                    TextButton(
                      onPressed: _pickSpeed,
                      child: Text(
                        '${_speed}x',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    _controlButton(
                      Icons.open_in_new_rounded,
                      'Open with',
                      () => unawaited(OpenFilex.open(_path!)),
                    ),
                    _controlButton(
                      Icons.picture_in_picture_alt_rounded,
                      'Picture in picture',
                      _enterPip,
                    ),
                    _controlButton(
                      Icons.more_vert_rounded,
                      'Player settings',
                      _showPlayerSettings,
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  Text(
                    _clock(value.position),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  Expanded(
                    child: Slider(
                      value: progress,
                      activeColor: Colors.white,
                      inactiveColor: Colors.white38,
                      onChanged: (v) {
                        unawaited(controller.seekTo(duration * v));
                        _showControls(autoHide: false);
                      },
                    ),
                  ),
                  Text(
                    _clock(duration),
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _controlButton(IconData icon, String tooltip, VoidCallback onPressed) {
    return IconButton(
      color: Colors.white,
      tooltip: tooltip,
      icon: Icon(icon),
      onPressed: onPressed,
    );
  }
}

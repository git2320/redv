import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';

import '../core/app_logger.dart';

/// One point-in-time reading of how much memory redv is using.
class MemorySnapshot {
  const MemorySnapshot({
    required this.at,
    required this.reason,
    required this.rss,
    required this.pss,
    required this.javaUsed,
    required this.javaMax,
    required this.nativePss,
    required this.imageCacheBytes,
    required this.systemAvailable,
    required this.systemTotal,
    required this.lowMemory,
    required this.openTabs,
    required this.activeDownloads,
    required this.libraryItems,
    required this.historyItems,
    required this.bookmarks,
  });

  final DateTime at;
  final String reason;

  /// Resident set size of the Dart process (`ProcessInfo.currentRss`).
  final int rss;

  /// Android proportional set size of the whole process, including WebView
  /// and native libraries.
  final int pss;
  final int javaUsed;
  final int javaMax;
  final int nativePss;
  final int imageCacheBytes;
  final int systemAvailable;
  final int systemTotal;
  final bool lowMemory;

  final int openTabs;
  final int activeDownloads;
  final int libraryItems;
  final int historyItems;
  final int bookmarks;

  Map<String, Object?> toJson() => {
        'at': at.toIso8601String(),
        'reason': reason,
        'rss': rss,
        'pss': pss,
        'javaUsed': javaUsed,
        'javaMax': javaMax,
        'nativePss': nativePss,
        'imageCache': imageCacheBytes,
        'systemAvailable': systemAvailable,
        'systemTotal': systemTotal,
        'lowMemory': lowMemory,
        'openTabs': openTabs,
        'activeDownloads': activeDownloads,
        'libraryItems': libraryItems,
        'historyItems': historyItems,
        'bookmarks': bookmarks,
      };
}

String _mb(int bytes) {
  if (bytes <= 0) return '0 MB';
  final value = bytes / (1024 * 1024);
  return value >= 100 ? '${value.round()} MB' : '${value.toStringAsFixed(1)} MB';
}

/// Periodically samples process memory and writes it to the debug log.
///
/// The log is meant for spotting leaks: each line has RSS, PSS, Java heap,
/// native heap and the counts that usually explain growth (open browser tabs,
/// active downloads, library size). When RSS climbs well above the baseline
/// for several samples in a row it writes a `possible leak` line.
class MemoryMonitor extends ChangeNotifier {
  MemoryMonitor._();

  static final MemoryMonitor instance = MemoryMonitor._();

  static const MethodChannel _channel = MethodChannel('com.redv/memory');
  static const int maxHistory = 120;
  static const int _leakThresholdBytes = 80 * 1024 * 1024;
  static const int _leakSamples = 3;
  static const Duration _heavyCooldown = Duration(seconds: 20);

  final List<MemorySnapshot> _history = [];
  Timer? _timer;
  Timer? _soonTimer;
  Duration _interval = const Duration(seconds: 60);
  bool _foreground = true;
  bool _sampling = false;
  int _openTabs = 0;
  int? _baselineRss;
  int _peakRss = 0;
  int _overThreshold = 0;
  int _lastLeakLogAt = 0;
  DateTime? _lastHeavyWork;
  DateTime? _startedAt;

  MemorySnapshot? _latest;
  FutureOr<Map<String, int>> Function()? _counts;

  List<MemorySnapshot> get history => List.unmodifiable(_history);
  MemorySnapshot? get latest => _latest;
  int get baselineRss => _baselineRss ?? 0;
  int get peakRss => _peakRss;
  int get openTabs => _openTabs;

  /// Growth of Dart RSS since the baseline was taken (first sample or reset).
  int get growthBytes =>
      _baselineRss == null || _latest == null ? 0 : _latest!.rss - _baselineRss!;

  /// Registers a callback that returns screen counts for every sample. Kept as
  /// a callback so the monitor does not depend on any store.
  void setCounts(FutureOr<Map<String, int>> Function() counts) {
    _counts = counts;
  }

  void setOpenTabs(int count) {
    _openTabs = count;
  }

  /// Marks native-heavy work (downloads, FFmpeg thumbnails) so temporary
  /// allocations are not mistaken for a leak.
  void noteHeavyWork() {
    _lastHeavyWork = DateTime.now();
  }

  bool get _heavyRecently {
    final last = _lastHeavyWork;
    return last != null && DateTime.now().difference(last) < _heavyCooldown;
  }

  static int _currentImageCacheBytes() {
    try {
      return PaintingBinding.instance.imageCache.currentSizeBytes;
    } catch (_) {
      return 0;
    }
  }

  Future<void> start({
    Duration interval = const Duration(seconds: 60),
  }) async {
    _interval = interval;
    _startedAt = DateTime.now();
    await sample(reason: 'start');
    _schedule();
  }

  /// Called from the shell's lifecycle observer so no timers run in background.
  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!foreground) {
      _timer?.cancel();
      _timer = null;
      _soonTimer?.cancel();
      _soonTimer = null;
      unawaited(sample(reason: 'pause'));
    } else {
      unawaited(sample(reason: 'resume'));
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (!_foreground) return;
    _timer = Timer.periodic(_interval, (_) {
      unawaited(sample(reason: 'periodic'));
    });
  }

  /// Logs a notable action next to the current memory reading. Does not start
  /// a full sample, so it is cheap enough for tab switches and probe starts.
  void event(String name) {
    final latest = _latest;
    final suffix = latest == null
        ? ''
        : ' (rss=${_mb(latest.rss)}, tabs=${latest.openTabs})';
    AppLogger.log('memory', 'event: $name$suffix');
  }

  /// Records the memory right after a release-worthy action, such as closing
  /// a browser tab or finishing a download. Rapid calls (a bulk download
  /// finishes hundreds of items) collapse into one delayed sample, which keeps
  /// the debug log readable and lets earlier history survive rotation longer.
  void sampleSoon(String reason) {
    if (!_foreground) return;
    _soonTimer?.cancel();
    _soonTimer = Timer(const Duration(seconds: 4), () {
      _soonTimer = null;
      unawaited(sample(reason: reason));
    });
  }

  /// Drops decoded images held by Flutter's image cache. Safe to call on
  /// Android memory-pressure signals and from the Memory & performance screen.
  void releaseImageCache({String reason = 'manual'}) {
    try {
      final cache = PaintingBinding.instance.imageCache;
      final before = cache.currentSizeBytes;
      cache.clear();
      cache.clearLiveImages();
      AppLogger.log(
        'memory',
        'image cache cleared (${_mb(before)} -> '
        '${_mb(cache.currentSizeBytes)}) - $reason',
      );
    } catch (_) {}
  }

  void resetBaseline() {
    final rss = _latest?.rss ?? 0;
    _baselineRss = rss > 0 ? rss : null;
    _overThreshold = 0;
    AppLogger.log('memory', 'baseline reset at ${_mb(rss)}');
    notifyListeners();
  }

  Future<void> sample({String reason = 'manual'}) async {
    if (_sampling) return;
    _sampling = true;
    try {
      final rss = ProcessInfo.currentRss;
      var pss = 0;
      var javaUsed = 0;
      var javaMax = 0;
      var nativePss = 0;
      var systemAvailable = 0;
      var systemTotal = 0;
      var lowMemory = false;
      try {
        final raw = await _channel.invokeMapMethod<String, Object?>('stats');
        if (raw != null) {
          pss = (raw['pss'] as num?)?.toInt() ?? 0;
          javaUsed = (raw['javaUsed'] as num?)?.toInt() ?? 0;
          javaMax = (raw['javaMax'] as num?)?.toInt() ?? 0;
          nativePss = (raw['nativePss'] as num?)?.toInt() ?? 0;
          systemAvailable = (raw['systemAvailable'] as num?)?.toInt() ?? 0;
          systemTotal = (raw['systemTotal'] as num?)?.toInt() ?? 0;
          lowMemory = raw['lowMemory'] == true;
        }
      } catch (_) {
        // Missing plugin (tests/desktop) is fine; Dart RSS still works.
      }
      var activeDownloads = 0;
      var libraryItems = 0;
      var historyItems = 0;
      var bookmarks = 0;
      try {
        final counts = await _counts?.call();
        if (counts != null) {
          activeDownloads = counts['downloads'] ?? 0;
          libraryItems = counts['library'] ?? 0;
          historyItems = counts['history'] ?? 0;
          bookmarks = counts['bookmarks'] ?? 0;
        }
      } catch (_) {}

      final imageCacheBytes = _currentImageCacheBytes();
      final snapshot = MemorySnapshot(
        at: DateTime.now(),
        reason: reason,
        rss: rss,
        pss: pss,
        javaUsed: javaUsed,
        javaMax: javaMax,
        nativePss: nativePss,
        imageCacheBytes: imageCacheBytes,
        systemAvailable: systemAvailable,
        systemTotal: systemTotal,
        lowMemory: lowMemory,
        openTabs: _openTabs,
        activeDownloads: activeDownloads,
        libraryItems: libraryItems,
        historyItems: historyItems,
        bookmarks: bookmarks,
      );
      _latest = snapshot;
      _history.add(snapshot);
      if (_history.length > maxHistory) _history.removeAt(0);

      // The first few minutes after launch allocate Flutter's UI, providers
      // and initial images. Let the baseline follow that startup warm-up so it
      // is not mistaken for a leak on a pause/resume sample.
      final started = _startedAt;
      final warmingUp = started != null &&
          DateTime.now().difference(started) < const Duration(minutes: 3);
      final baseline = _baselineRss;
      if (baseline == null || baseline <= 0 || warmingUp) {
        _baselineRss = rss;
      }
      if (rss > _peakRss) _peakRss = rss;

      AppLogger.log(
        'memory',
        '$reason rss=${_mb(rss)} pss=${_mb(pss)} '
            'java=${_mb(javaUsed)}/${_mb(javaMax)} native=${_mb(nativePss)} '
            'images=${_mb(imageCacheBytes)} '
            'avail=${_mb(systemAvailable)}/${_mb(systemTotal)} '
            'low=$lowMemory tabs=$openTabs downloads=$activeDownloads '
            'library=$libraryItems history=$historyItems bookmarks=$bookmarks',
      );

      final growth = rss - (_baselineRss ?? rss);
      // Downloads, thumbnails and freshly decoded GIFs raise RSS temporarily.
      // Only count quiet idle samples so a burst is not labelled a leak.
      final idle = activeDownloads == 0 &&
          reason != 'download finished' &&
          !_heavyRecently;
      if (!idle || warmingUp) {
        _overThreshold = 0;
      } else if (growth > _leakThresholdBytes) {
        _overThreshold++;
        if (_overThreshold >= _leakSamples) {
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - _lastLeakLogAt > const Duration(minutes: 5).inMilliseconds) {
            _lastLeakLogAt = now;
            AppLogger.log(
              'memory',
              'possible leak: rss grew +${_mb(growth)} over baseline '
                  '(${_mb(_baselineRss ?? rss)} -> ${_mb(rss)}) for '
                  '$_overThreshold idle samples; tabs=$openTabs '
                  'downloads=$activeDownloads library=$libraryItems '
                  'images=${_mb(imageCacheBytes)}',
            );
          }
        }
      } else {
        _overThreshold = 0;
      }
      notifyListeners();
    } finally {
      _sampling = false;
    }
  }
}

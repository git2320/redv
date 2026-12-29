import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../core/app_logger.dart';
import '../data/settings.dart';
import '../services/download_service.dart';
import 'reddit_account.dart';

/// Downloads media from the newest saved Reddit posts automatically.
///
/// It checks when redv opens, when the app returns to the foreground, and every
/// 30 minutes while the app is open. New saves are read first, then a few older
/// saved pages are caught up per check until the whole account history has
/// been reached. Media already in the library or queue is skipped, failed
/// downloads are tried again, and downloads always use a fresh filename
/// instead of overwriting an existing file.
class SavedAutoSync extends ChangeNotifier with WidgetsBindingObserver {
  SavedAutoSync({
    required this.settings,
    required this.account,
    required this.downloads,
  });

  final Settings settings;
  final RedditAccount account;
  final DownloadService downloads;

  static const _interval = Duration(minutes: 30);
  static const _pagesPerCheck = 3;
  static const _olderPagesPerCheck = 2;

  Timer? _timer;
  bool _started = false;
  bool _running = false;
  bool _wasEnabled = false;
  bool _wasConnected = false;
  DateTime? _lastCheck;
  int _lastScanned = 0;
  int _lastQueued = 0;
  int _lastSkipped = 0;
  int _lastUnavailable = 0;
  String? _lastError;

  bool get checking => _running;
  DateTime? get lastCheck => _lastCheck;
  int get lastScanned => _lastScanned;
  int get lastQueued => _lastQueued;
  int get lastSkipped => _lastSkipped;
  int get lastUnavailable => _lastUnavailable;
  String? get lastError => _lastError;

  void start() {
    if (_started) return;
    _started = true;
    WidgetsBinding.instance.addObserver(this);
    settings.addListener(_onSettingsChanged);
    account.addListener(_onAccountChanged);
    _wasEnabled = settings.autoDownloadSaved;
    _wasConnected = account.connected;
    _schedule();
    if (_wasEnabled && _wasConnected) {
      Timer(const Duration(seconds: 6), () => unawaited(checkNow()));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    settings.removeListener(_onSettingsChanged);
    account.removeListener(_onAccountChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _schedule();
      unawaited(checkNow());
    } else if (state == AppLifecycleState.paused) {
      _timer?.cancel();
      _timer = null;
    }
  }

  void _onSettingsChanged() {
    final enabled = settings.autoDownloadSaved;
    if (enabled == _wasEnabled) return;
    _wasEnabled = enabled;
    _schedule();
    if (enabled) unawaited(checkNow());
  }

  void _onAccountChanged() {
    final connected = account.connected;
    if (connected && !_wasConnected && settings.autoDownloadSaved) {
      unawaited(checkNow());
    }
    _wasConnected = connected;
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!settings.autoDownloadSaved) return;
    _timer = Timer.periodic(_interval, (_) => unawaited(checkNow()));
  }

  Future<void> checkNow() async {
    if (!settings.autoDownloadSaved || !account.connected || _running) return;
    if (account.syncing) return;
    if (settings.wifiOnly && await downloads.isMeteredNow()) return;

    _running = true;
    _lastError = null;
    notifyListeners();
    try {
      final report = await account.syncSaved(
        enqueue: (url, title) async {
          await downloads.enqueue(url, title: title);
        },
        isKnown: downloads.isKnown,
        maxPages: _pagesPerCheck,
        stopWhenNoNew: true,
        backfillPages: _olderPagesPerCheck,
      );
      _lastCheck = DateTime.now();
      _lastScanned = report.scanned;
      _lastQueued = report.queued;
      _lastSkipped = report.skipped;
      _lastUnavailable = report.unavailable;
    } catch (e) {
      AppLogger.log('saved_auto', e.toString());
      _lastCheck = DateTime.now();
      _lastError = e.toString();
    } finally {
      _running = false;
      notifyListeners();
    }
  }
}

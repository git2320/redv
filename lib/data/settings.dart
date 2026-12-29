import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/utils.dart';

/// Outcome of the last periodic background saved-posts check.
enum BackgroundSyncResult { success, skipped, failed }

class Settings extends ChangeNotifier {
  SharedPreferences? _prefs;

  ThemeMode _themeMode = ThemeMode.system;
  String _locale = 'en';
  String _downloadDir = '';
  bool _wifiOnly = false;
  bool _highestQuality = true;
  bool _autoBackup = false;
  bool _autoDownloadSaved = false;
  bool _autoVaultNewMedia = false;
  bool _useSurfaceView = true;
  bool _backgroundAudio = true;
  bool _backgroundSavedSync = false;
  bool _onboarded = false;
  String _sort = 'newest';
  bool _breakInCapture = false;
  bool _autoDetectVideos = true;
  bool _blockAds = true;
  int? _backgroundSyncLastRunAt;
  BackgroundSyncResult? _backgroundSyncLastResult;
  int _backgroundSyncLastScanned = 0;
  int _backgroundSyncLastQueued = 0;
  int _backgroundSyncLastSkipped = 0;
  int _backgroundSyncLastUnavailable = 0;
  String? _backgroundSyncLastMessage;

  ThemeMode get themeMode => _themeMode;
  String get locale => _locale;
  String get downloadDir => _downloadDir;
  bool get wifiOnly => _wifiOnly;
  bool get highestQuality => _highestQuality;
  bool get autoBackup => _autoBackup;
  bool get autoDownloadSaved => _autoDownloadSaved;
  bool get autoVaultNewMedia => _autoVaultNewMedia;
  bool get useSurfaceView => _useSurfaceView;
  bool get backgroundAudio => _backgroundAudio;
  bool get backgroundSavedSync => _backgroundSavedSync;

  /// When the last background saved-posts check ran, in milliseconds.
  int? get backgroundSyncLastRunAt => _backgroundSyncLastRunAt;

  /// Whether the last background check succeeded, was skipped or failed.
  BackgroundSyncResult? get backgroundSyncLastResult =>
      _backgroundSyncLastResult;

  int get backgroundSyncLastScanned => _backgroundSyncLastScanned;
  int get backgroundSyncLastQueued => _backgroundSyncLastQueued;
  int get backgroundSyncLastSkipped => _backgroundSyncLastSkipped;
  int get backgroundSyncLastUnavailable => _backgroundSyncLastUnavailable;

  /// Why the last check was skipped, or what made it fail.
  String? get backgroundSyncLastMessage => _backgroundSyncLastMessage;
  bool get onboarded => _onboarded;
  String get sort => _sort;
  bool get breakInCapture => _breakInCapture;

  /// The in-app browser asks yt-dlp about a page as soon as it loads when the
  /// page usually carries one video (YouTube, X, Reddit, Pinterest, TikTok…).
  bool get autoDetectVideos => _autoDetectVideos;

  /// Hides ad slots, blocks third-party ad hosts and stops automatic pop-ups
  /// while the in-app browser is open.
  bool get blockAds => _blockAds;

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final p = _prefs!;
    _themeMode = switch (p.getString('theme')) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    _locale = p.getString('locale') ?? 'en';
    _downloadDir = p.getString('downloadDir') ?? '';
    _wifiOnly = p.getBool('wifiOnly') ?? false;
    _highestQuality = p.getBool('highestQuality') ?? true;
    _autoBackup = p.getBool('autoBackup') ?? false;
    _autoDownloadSaved = p.getBool('autoDownloadSaved') ?? false;
    _autoVaultNewMedia = p.getBool('autoVaultNewMedia') ?? false;
    _useSurfaceView = p.getBool('useSurfaceView') ?? true;
    _backgroundAudio = p.getBool('backgroundAudio') ?? true;
    _backgroundSavedSync = p.getBool('backgroundSavedSync') ?? false;
    _onboarded = p.getBool('onboarded') ?? false;
    _sort = p.getString('sort') ?? 'newest';
    _breakInCapture = p.getBool('breakInCapture') ?? false;
    _autoDetectVideos = p.getBool('autoDetectVideos') ?? true;
    _blockAds = p.getBool('blockAds') ?? true;
    _readBackgroundSyncStatus(p);

    if (_downloadDir.isEmpty) {
      _downloadDir = await _defaultDir();
      await p.setString('downloadDir', _downloadDir);
    } else {
      await ensureDir(_downloadDir);
    }
    notifyListeners();
  }

  Future<String> _defaultDir() async {
    Directory? base;
    try {
      base = await getExternalStorageDirectory();
    } catch (_) {
      base = null;
    }
    base ??= await getApplicationDocumentsDirectory();
    final dir = p.join(base.path, 'redv');
    await ensureDir(dir);
    return dir;
  }

  Future<void> setTheme(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    await _prefs?.setString('theme', mode.name);
  }

  Future<void> setLocale(String code) async {
    _locale = code;
    notifyListeners();
    await _prefs?.setString('locale', code);
  }

  Future<void> setDownloadDir(String dir) async {
    _downloadDir = dir;
    notifyListeners();
    await _prefs?.setString('downloadDir', dir);
  }

  Future<void> setWifiOnly(bool value) async {
    _wifiOnly = value;
    notifyListeners();
    await _prefs?.setBool('wifiOnly', value);
  }

  Future<void> setHighestQuality(bool value) async {
    _highestQuality = value;
    notifyListeners();
    await _prefs?.setBool('highestQuality', value);
  }

  Future<void> setAutoBackup(bool value) async {
    _autoBackup = value;
    notifyListeners();
    await _prefs?.setBool('autoBackup', value);
  }

  Future<void> setAutoDownloadSaved(bool value) async {
    _autoDownloadSaved = value;
    notifyListeners();
    await _prefs?.setBool('autoDownloadSaved', value);
  }

  Future<void> setAutoVaultNewMedia(bool value) async {
    _autoVaultNewMedia = value;
    notifyListeners();
    await _prefs?.setBool('autoVaultNewMedia', value);
  }

  Future<void> setUseSurfaceView(bool value) async {
    _useSurfaceView = value;
    notifyListeners();
    await _prefs?.setBool('useSurfaceView', value);
  }

  Future<void> setBackgroundAudio(bool value) async {
    _backgroundAudio = value;
    notifyListeners();
    await _prefs?.setBool('backgroundAudio', value);
  }

  Future<void> setBackgroundSavedSync(bool value) async {
    _backgroundSavedSync = value;
    notifyListeners();
    await _prefs?.setBool('backgroundSavedSync', value);
  }

  void _readBackgroundSyncStatus(SharedPreferences p) {
    _backgroundSyncLastRunAt = p.getInt('backgroundSyncLastRunAt');
    _backgroundSyncLastResult = switch (p.getString(
      'backgroundSyncLastResult',
    )) {
      'success' => BackgroundSyncResult.success,
      'skipped' => BackgroundSyncResult.skipped,
      'failed' => BackgroundSyncResult.failed,
      _ => null,
    };
    _backgroundSyncLastScanned = p.getInt('backgroundSyncLastScanned') ?? 0;
    _backgroundSyncLastQueued = p.getInt('backgroundSyncLastQueued') ?? 0;
    _backgroundSyncLastSkipped = p.getInt('backgroundSyncLastSkipped') ?? 0;
    _backgroundSyncLastUnavailable =
        p.getInt('backgroundSyncLastUnavailable') ?? 0;
    _backgroundSyncLastMessage = p.getString('backgroundSyncLastMessage');
  }

  /// Refreshes only the background-sync status, so a check that finished in a
  /// background isolate while redv was paused is shown without restarting.
  Future<void> reloadBackgroundSyncStatus() async {
    final p = await SharedPreferences.getInstance();
    _readBackgroundSyncStatus(p);
    notifyListeners();
  }

  /// Persists the outcome of one background saved-posts check.
  Future<void> recordBackgroundSync({
    required BackgroundSyncResult result,
    DateTime? at,
    int scanned = 0,
    int queued = 0,
    int skipped = 0,
    int unavailable = 0,
    String? message,
  }) async {
    _backgroundSyncLastRunAt = (at ?? DateTime.now()).millisecondsSinceEpoch;
    _backgroundSyncLastResult = result;
    _backgroundSyncLastScanned = scanned;
    _backgroundSyncLastQueued = queued;
    _backgroundSyncLastSkipped = skipped;
    _backgroundSyncLastUnavailable = unavailable;
    _backgroundSyncLastMessage = message;
    notifyListeners();
    final p = _prefs;
    if (p == null) return;
    await p.setInt('backgroundSyncLastRunAt', _backgroundSyncLastRunAt!);
    await p.setString('backgroundSyncLastResult', result.name);
    await p.setInt('backgroundSyncLastScanned', scanned);
    await p.setInt('backgroundSyncLastQueued', queued);
    await p.setInt('backgroundSyncLastSkipped', skipped);
    await p.setInt('backgroundSyncLastUnavailable', unavailable);
    if (message == null || message.isEmpty) {
      await p.remove('backgroundSyncLastMessage');
    } else {
      await p.setString('backgroundSyncLastMessage', message);
    }
  }

  Future<void> setOnboarded(bool value) async {
    _onboarded = value;
    notifyListeners();
    await _prefs?.setBool('onboarded', value);
  }

  Future<void> setSort(String value) async {
    _sort = value;
    notifyListeners();
    await _prefs?.setString('sort', value);
  }

  Future<void> setBreakInCapture(bool value) async {
    _breakInCapture = value;
    notifyListeners();
    await _prefs?.setBool('breakInCapture', value);
  }

  Future<void> setAutoDetectVideos(bool value) async {
    _autoDetectVideos = value;
    notifyListeners();
    await _prefs?.setBool('autoDetectVideos', value);
  }

  Future<void> setBlockAds(bool value) async {
    _blockAds = value;
    notifyListeners();
    await _prefs?.setBool('blockAds', value);
  }

  Map<String, Object?> toJson() => {
    'theme': _themeMode.name,
    'locale': _locale,
    'downloadDir': _downloadDir,
    'wifiOnly': _wifiOnly,
    'highestQuality': _highestQuality,
    'autoBackup': _autoBackup,
    'autoDownloadSaved': _autoDownloadSaved,
    'autoVaultNewMedia': _autoVaultNewMedia,
    'useSurfaceView': _useSurfaceView,
    'backgroundAudio': _backgroundAudio,
    'backgroundSavedSync': _backgroundSavedSync,
    'sort': _sort,
    'breakInCapture': _breakInCapture,
    'autoDetectVideos': _autoDetectVideos,
    'blockAds': _blockAds,
    'exportedAt': DateTime.now().toIso8601String(),
  };

  Future<File> exportSettings(String dir) async {
    final file = File(p.join(dir, 'settings.json'));
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(toJson()),
    );
    return file;
  }
}

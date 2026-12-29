import 'dart:io';

import 'package:redv/data/db.dart';
import 'package:redv/data/download_history.dart';
import 'package:redv/data/media_store.dart';
import 'package:redv/data/models.dart';
import 'package:redv/data/queue_store.dart';
import 'package:redv/data/settings.dart';
import 'package:redv/pinterest/pinterest_client.dart';
import 'package:redv/reddit/reddit_account.dart';
import 'package:redv/reddit/reddit_client.dart';
import 'package:redv/services/download_service.dart';
import 'package:redv/services/vault_service.dart';
import 'package:redv/x/x_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Loads real settings backed by mocked shared preferences and a temp folder.
Future<Settings> loadTestSettings(
  Directory dir, {
  Map<String, Object> extra = const {},
}) async {
  SharedPreferences.setMockInitialValues({'downloadDir': dir.path, ...extra});
  final settings = Settings();
  await settings.load();
  return settings;
}

Future<Settings> reloadSettings() async {
  final settings = Settings();
  await settings.load();
  return settings;
}

class FakeMediaStore extends MediaStore {
  FakeMediaStore(List<MediaItem> items)
    : _items = List<MediaItem>.of(items),
      super(AppDb.instance);

  final List<MediaItem> _items;

  @override
  List<MediaItem> get all => List.unmodifiable(_items);

  @override
  List<MediaItem> get library =>
      _items.where((e) => !e.vaulted && !e.isTrashed).toList(growable: false);

  @override
  List<MediaItem> get trashed =>
      _items.where((e) => e.isTrashed && !e.vaulted).toList(growable: false);

  @override
  List<MediaItem> get vaulted =>
      _items.where((e) => e.vaulted).toList(growable: false);

  @override
  List<Collection> get collections => const [];

  @override
  int get totalBytes => _items
      .where((e) => !e.vaulted)
      .fold(0, (sum, item) => sum + item.sizeBytes);

  @override
  Future<MediaItem> add(MediaItem item) async {
    final nextId = _items.fold<int>(
      0,
      (max, entry) => entry.id != null && entry.id! > max ? entry.id! : max,
    );
    final saved = item.copyWith(id: item.id ?? nextId + 1);
    _items.insert(0, saved);
    notifyListeners();
    return saved;
  }

  @override
  Future<void> update(MediaItem item) async {
    final index = _items.indexWhere((e) => e.id == item.id);
    if (index >= 0) {
      _items[index] = item;
      notifyListeners();
    }
  }

  @override
  Future<void> moveToTrash(MediaItem item) async {
    await update(
      item.copyWith(deletedAt: DateTime.now().millisecondsSinceEpoch),
    );
  }

  @override
  Future<void> restore(MediaItem item) async {
    await update(item.copyWith(clearDeletedAt: true));
  }

  @override
  Future<void> deleteForever(MediaItem item) async {
    _items.removeWhere((e) => e.id == item.id);
    notifyListeners();
  }

  @override
  Future<void> emptyTrash() async {
    _items.removeWhere((e) => e.isTrashed && !e.vaulted);
    notifyListeners();
  }
}

class FakeQueueStore extends QueueStore {
  FakeQueueStore(List<QueueItem> items)
    : _items = List<QueueItem>.of(items),
      super(AppDb.instance);

  final List<QueueItem> _items;
  bool cleared = false;

  @override
  List<QueueItem> get items => List.unmodifiable(_items);

  @override
  Future<void> update(QueueItem item) async {
    final index = _items.indexWhere((e) => e.id == item.id);
    if (index >= 0) {
      _items[index] = item;
      notifyListeners();
    }
  }

  @override
  Future<void> remove(QueueItem item) async {
    _items.removeWhere((e) => e.id == item.id);
    notifyListeners();
  }

  @override
  Future<void> clearFinished() async {
    cleared = true;
    _items.removeWhere(
      (e) =>
          e.status == QueueStatus.done ||
          e.status == QueueStatus.failed ||
          e.status == QueueStatus.canceled ||
          e.status == QueueStatus.unavailable,
    );
    notifyListeners();
  }
}

class FakeDownloadHistoryStore extends DownloadHistoryStore {
  FakeDownloadHistoryStore(List<DownloadHistoryItem> items)
    : _items = List<DownloadHistoryItem>.of(items),
      super(AppDb.instance);

  final List<DownloadHistoryItem> _items;
  bool cleared = false;

  @override
  List<DownloadHistoryItem> get items => List.unmodifiable(_items);

  @override
  Future<void> record(QueueItem item, {int? at}) async {
    final queueId = item.id;
    if (queueId == null) return;
    DownloadHistoryItem? existing;
    for (final entry in _items) {
      if (entry.queueId == queueId) {
        existing = entry;
        break;
      }
    }
    final entry = DownloadHistoryItem(
      id: existing?.id ?? (_items.length + 1),
      queueId: queueId,
      url: item.url,
      title: item.title,
      status: item.status,
      error: item.error,
      kind: item.kind,
      usedFallback: item.usedFallback,
      createdAt: item.createdAt,
      finishedAt: at ?? DateTime.now().millisecondsSinceEpoch,
    );
    _items.removeWhere((e) => e.queueId == queueId);
    _items.insert(0, entry);
    notifyListeners();
  }

  @override
  Future<void> remove(DownloadHistoryItem item) async {
    _items.removeWhere((e) => e.id == item.id);
    notifyListeners();
  }

  @override
  Future<void> clear() async {
    cleared = true;
    _items.clear();
    notifyListeners();
  }
}

class FakeDownloadService extends DownloadService {
  FakeDownloadService({
    required FakeQueueStore queue,
    required FakeMediaStore library,
    required Settings settings,
  }) : super(
         queue: queue,
         library: library,
         settings: settings,
         reddit: RedditClient(account: RedditAccount()),
         x: XClient(),
         pinterest: PinterestClient(cookie: () => ''),
         vault: VaultService(),
       );

  final List<String> enqueued = [];
  final List<QueueItem> retried = [];
  final List<QueueItem> canceled = [];
  int retryFailedCalls = 0;
  int enqueueResult = 1;

  @override
  Future<int> enqueue(String input, {String? title}) async {
    enqueued.add(input);
    return enqueueResult;
  }

  @override
  Future<void> retry(QueueItem item) async {
    retried.add(item);
  }

  @override
  Future<void> cancel(QueueItem item) async {
    canceled.add(item);
  }

  @override
  Future<int> retryFailed() async {
    retryFailedCalls++;
    return 0;
  }
}

class FakeVaultService extends VaultService {
  String? _pin;
  bool _unlocked = false;

  @override
  bool get hasPin => _pin != null;

  @override
  bool get unlocked => _unlocked;

  @override
  bool get decoySession => false;

  @override
  bool get biometricEnabled => false;

  @override
  Future<void> setPin(String pin, {bool decoy = false}) async {
    if (!decoy) _pin = pin;
    _unlocked = false;
    notifyListeners();
  }

  @override
  PinResult verifyPin(String pin) {
    if (_pin != null && pin == _pin) {
      _unlocked = true;
      notifyListeners();
      return PinResult.real;
    }
    return PinResult.wrong;
  }

  @override
  void lock() {
    _unlocked = false;
    notifyListeners();
  }

  @override
  Future<void> wipeCache() async {}
}

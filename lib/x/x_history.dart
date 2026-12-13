import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../data/db.dart';
import '../data/models.dart';
import 'x_client.dart';

/// One media file discovered by an X (Twitter) account import.
class XHistoryItem {
  const XHistoryItem({
    this.id,
    required this.tweetId,
    required this.source,
    this.author,
    this.title,
    this.tweetUrl,
    required this.mediaUrl,
    this.thumbUrl,
    required this.kind,
    this.status = 'queued',
    this.account,
    required this.createdAt,
  });

  final int? id;
  final String tweetId;
  final String source;
  final String? author;
  final String? title;
  final String? tweetUrl;
  final String mediaUrl;
  final String? thumbUrl;
  final MediaKind kind;
  final String status;
  final String? account;
  final int createdAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'tweetId': tweetId,
    'source': source,
    'author': author,
    'title': title,
    'tweetUrl': tweetUrl,
    'mediaUrl': mediaUrl,
    'thumbUrl': thumbUrl,
    'kind': mediaKindToDb(kind),
    'status': status,
    'account': account,
    'created': createdAt,
  };

  static XHistoryItem fromMap(Map<String, Object?> map) => XHistoryItem(
    id: map['id'] as int?,
    tweetId: (map['tweetId'] as String?) ?? '',
    source: (map['source'] as String?) ?? 'media',
    author: map['author'] as String?,
    title: map['title'] as String?,
    tweetUrl: map['tweetUrl'] as String?,
    mediaUrl: (map['mediaUrl'] as String?) ?? '',
    thumbUrl: map['thumbUrl'] as String?,
    kind: mediaKindFromDb(map['kind'] as String?),
    status: (map['status'] as String?) ?? 'queued',
    account: map['account'] as String?,
    createdAt: (map['created'] as int?) ?? 0,
  );
}

/// Persistent history of X imports. The unique tweet/media pair makes a
/// repeated import safe: media already seen is not queued again.
///
/// [tweetId] alone is tracked in a small `x_seen` table so text-only posts in
/// likes or bookmarks are not resolved again on every sync.
class XHistoryStore extends ChangeNotifier {
  XHistoryStore(this._db);

  final AppDb _db;
  final List<XHistoryItem> _items = [];
  final Set<String> _seen = {};
  final Set<String> _tweetIds = {};

  /// Canonical direct media URLs already recorded, across every post.
  final Set<String> _mediaKeys = {};
  bool _loaded = false;

  bool get isLoaded => _loaded;
  List<XHistoryItem> get items => List.unmodifiable(_items);
  int get count => _items.length;
  int get tweetCount => _items.map((e) => e.tweetId).toSet().length;

  Future<void> load() async {
    final db = await _db.database;
    final rows = await db.query('x_history', orderBy: 'created DESC');
    final seenRows = await db.query('x_seen', columns: ['tweetId']);
    _items
      ..clear()
      ..addAll(rows.map(XHistoryItem.fromMap));
    _seen
      ..clear()
      ..addAll(
        seenRows
            .map((row) => row['tweetId']?.toString() ?? '')
            .where((id) => id.isNotEmpty),
      );
    _tweetIds
      ..clear()
      ..addAll(_items.map((e) => e.tweetId).where((id) => id.isNotEmpty));
    _mediaKeys
      ..clear()
      ..addAll(
        _items
            .map((e) => XClient.mediaKey(e.mediaUrl))
            .where((key) => key.isNotEmpty),
      );
    _loaded = true;
    notifyListeners();
  }

  bool hasSeen(String tweetId) =>
      tweetId.isNotEmpty &&
      (_seen.contains(tweetId) || _tweetIds.contains(tweetId));

  bool hasTweet(String tweetId) =>
      tweetId.isNotEmpty && _tweetIds.contains(tweetId);

  bool hasMedia(String tweetId, String mediaUrl) =>
      _items.any((e) => e.tweetId == tweetId && e.mediaUrl == mediaUrl);

  /// True when the same direct media file was imported under any post.
  bool hasMediaUrl(String mediaUrl) {
    final key = XClient.mediaKey(mediaUrl);
    return key.isNotEmpty && _mediaKeys.contains(key);
  }

  Future<bool> add(XHistoryItem item) async {
    final db = await _db.database;
    final id = await db.insert(
      'x_history',
      item.toMap()..remove('id'),
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    if (id <= 0) return false;
    _items.insert(0, item.copyWith(id: id));
    _tweetIds.add(item.tweetId);
    final key = XClient.mediaKey(item.mediaUrl);
    if (key.isNotEmpty) _mediaKeys.add(key);
    notifyListeners();
    return true;
  }

  /// Inserts a post's media in one transaction and marks the post as seen.
  Future<int> addAll(
    Iterable<XHistoryItem> items, {
    required String tweetId,
    required String source,
    String? account,
  }) async {
    final list = items.toList(growable: false);
    final unique = <String>{};
    final fresh = <XHistoryItem>[];
    for (final item in list) {
      final mediaKey = XClient.mediaKey(item.mediaUrl);
      final key = '${item.tweetId}\u0000$mediaKey';
      if (!unique.add(key)) continue;
      // The same photo or clip can be attached to several posts. Record it
      // once instead of adding a duplicate history row per post.
      if (mediaKey.isNotEmpty && _mediaKeys.contains(mediaKey)) continue;
      if (_items.any(
        (old) => old.tweetId == item.tweetId && old.mediaUrl == item.mediaUrl,
      )) {
        continue;
      }
      fresh.add(item);
    }
    final db = await _db.database;
    var added = 0;
    final inserted = <XHistoryItem>[];
    await db.transaction((txn) async {
      for (final item in fresh) {
        final id = await txn.insert(
          'x_history',
          item.toMap()..remove('id'),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (id > 0) {
          added++;
          inserted.add(item.copyWith(id: id));
        }
      }
      await txn.insert('x_seen', {
        'tweetId': tweetId,
        'source': source,
        'account': account,
        'created': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
    if (inserted.isNotEmpty) {
      _items.insertAll(0, inserted);
      _tweetIds.add(tweetId);
      for (final item in inserted) {
        final key = XClient.mediaKey(item.mediaUrl);
        if (key.isNotEmpty) _mediaKeys.add(key);
      }
    }
    _seen.add(tweetId);
    notifyListeners();
    return added;
  }

  Future<void> markSeen(
    String tweetId, {
    required String source,
    String? account,
  }) async {
    if (tweetId.isEmpty || _seen.contains(tweetId)) return;
    final db = await _db.database;
    await db.insert('x_seen', {
      'tweetId': tweetId,
      'source': source,
      'account': account,
      'created': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    _seen.add(tweetId);
  }

  Future<void> remove(XHistoryItem item) async {
    final id = item.id;
    if (id == null) return;
    final db = await _db.database;
    await db.delete('x_history', where: 'id = ?', whereArgs: [id]);
    _items.removeWhere((e) => e.id == id);
    _mediaKeys
      ..clear()
      ..addAll(
        _items
            .map((e) => XClient.mediaKey(e.mediaUrl))
            .where((key) => key.isNotEmpty),
      );
    if (!_items.any((e) => e.tweetId == item.tweetId)) {
      await db.delete(
        'x_seen',
        where: 'tweetId = ?',
        whereArgs: [item.tweetId],
      );
      _seen.remove(item.tweetId);
      _tweetIds.remove(item.tweetId);
    }
    notifyListeners();
  }

  Future<void> clear() async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.delete('x_history');
      await txn.delete('x_seen');
    });
    _items.clear();
    _seen.clear();
    _tweetIds.clear();
    _mediaKeys.clear();
    notifyListeners();
  }
}

extension on XHistoryItem {
  XHistoryItem copyWith({int? id}) => XHistoryItem(
    id: id ?? this.id,
    tweetId: tweetId,
    source: source,
    author: author,
    title: title,
    tweetUrl: tweetUrl,
    mediaUrl: mediaUrl,
    thumbUrl: thumbUrl,
    kind: kind,
    status: status,
    account: account,
    createdAt: createdAt,
  );
}

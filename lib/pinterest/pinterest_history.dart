import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../data/db.dart';
import '../data/models.dart';
import 'pinterest_client.dart';

/// One media file discovered by a Pinterest account import.
class PinterestHistoryItem {
  const PinterestHistoryItem({
    this.id,
    required this.pinId,
    this.board,
    this.author,
    this.title,
    this.pinUrl,
    required this.mediaUrl,
    this.thumbUrl,
    required this.kind,
    this.status = 'queued',
    this.account,
    required this.createdAt,
  });

  final int? id;
  final String pinId;
  final String? board;
  final String? author;
  final String? title;
  final String? pinUrl;
  final String mediaUrl;
  final String? thumbUrl;
  final MediaKind kind;
  final String status;
  final String? account;
  final int createdAt;

  Map<String, Object?> toMap() => {
    'id': id,
    'pinId': pinId,
    'board': board,
    'author': author,
    'title': title,
    'pinUrl': pinUrl,
    'mediaUrl': mediaUrl,
    'thumbUrl': thumbUrl,
    'kind': mediaKindToDb(kind),
    'status': status,
    'account': account,
    'created': createdAt,
  };

  static PinterestHistoryItem fromMap(Map<String, Object?> map) =>
      PinterestHistoryItem(
        id: map['id'] as int?,
        pinId: (map['pinId'] as String?) ?? '',
        board: map['board'] as String?,
        author: map['author'] as String?,
        title: map['title'] as String?,
        pinUrl: map['pinUrl'] as String?,
        mediaUrl: (map['mediaUrl'] as String?) ?? '',
        thumbUrl: map['thumbUrl'] as String?,
        kind: mediaKindFromDb(map['kind'] as String?),
        status: (map['status'] as String?) ?? 'queued',
        account: map['account'] as String?,
        createdAt: (map['created'] as int?) ?? 0,
      );
}

/// Persistent history of Pinterest imports. The unique pin/media pair makes a
/// repeated import safe: media already seen is not queued again.
class PinterestHistoryStore extends ChangeNotifier {
  PinterestHistoryStore(this._db);

  final AppDb _db;
  final List<PinterestHistoryItem> _items = [];
  final Set<String> _seen = {};
  final Set<String> _pinIds = {};

  /// Canonical direct media URLs already recorded, across every pin.
  final Set<String> _mediaKeys = {};
  bool _loaded = false;

  bool get isLoaded => _loaded;
  List<PinterestHistoryItem> get items => List.unmodifiable(_items);
  int get count => _items.length;
  int get pinCount => _items.map((e) => e.pinId).toSet().length;

  Future<void> load() async {
    final db = await _db.database;
    final rows = await db.query('pinterest_history', orderBy: 'created DESC');
    final seenRows = await db.query('pinterest_seen', columns: ['pinId']);
    _items
      ..clear()
      ..addAll(rows.map(PinterestHistoryItem.fromMap));
    _seen
      ..clear()
      ..addAll(
        seenRows
            .map((row) => row['pinId']?.toString() ?? '')
            .where((id) => id.isNotEmpty),
      );
    _pinIds
      ..clear()
      ..addAll(_items.map((e) => e.pinId).where((id) => id.isNotEmpty));
    _mediaKeys
      ..clear()
      ..addAll(
        _items
            .map((e) => PinterestClient.mediaKey(e.mediaUrl))
            .where((key) => key.isNotEmpty),
      );
    _loaded = true;
    notifyListeners();
  }

  bool hasSeen(String pinId) =>
      pinId.isNotEmpty && (_seen.contains(pinId) || _pinIds.contains(pinId));

  bool hasPin(String pinId) => pinId.isNotEmpty && _pinIds.contains(pinId);

  /// True when the same direct media file was imported under any pin.
  bool hasMediaUrl(String mediaUrl) {
    final key = PinterestClient.mediaKey(mediaUrl);
    return key.isNotEmpty && _mediaKeys.contains(key);
  }

  /// Inserts a pin's media in one transaction and marks the pin as seen.
  Future<int> addAll(
    Iterable<PinterestHistoryItem> items, {
    required String pinId,
    required String source,
    String? account,
  }) async {
    final list = items.toList(growable: false);
    final unique = <String>{};
    final fresh = <PinterestHistoryItem>[];
    for (final item in list) {
      final mediaKey = PinterestClient.mediaKey(item.mediaUrl);
      final key = '${item.pinId}\u0000$mediaKey';
      if (!unique.add(key)) continue;
      // The same image can be saved to several boards. Record it once.
      if (mediaKey.isNotEmpty && _mediaKeys.contains(mediaKey)) continue;
      fresh.add(item);
    }
    final db = await _db.database;
    var added = 0;
    final inserted = <PinterestHistoryItem>[];
    await db.transaction((txn) async {
      for (final item in fresh) {
        final id = await txn.insert(
          'pinterest_history',
          item.toMap()..remove('id'),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (id > 0) {
          added++;
          inserted.add(item.copyWith(id: id));
        }
      }
      await txn.insert('pinterest_seen', {
        'pinId': pinId,
        'source': source,
        'account': account,
        'created': DateTime.now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    });
    if (inserted.isNotEmpty) {
      _items.insertAll(0, inserted);
      _pinIds.add(pinId);
      for (final item in inserted) {
        final key = PinterestClient.mediaKey(item.mediaUrl);
        if (key.isNotEmpty) _mediaKeys.add(key);
      }
    }
    _seen.add(pinId);
    notifyListeners();
    return added;
  }

  Future<void> markSeen(
    String pinId, {
    required String source,
    String? account,
  }) async {
    if (pinId.isEmpty || _seen.contains(pinId)) return;
    final db = await _db.database;
    await db.insert('pinterest_seen', {
      'pinId': pinId,
      'source': source,
      'account': account,
      'created': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    _seen.add(pinId);
  }

  Future<void> remove(PinterestHistoryItem item) async {
    final id = item.id;
    if (id == null) return;
    final db = await _db.database;
    await db.delete('pinterest_history', where: 'id = ?', whereArgs: [id]);
    _items.removeWhere((e) => e.id == id);
    _mediaKeys
      ..clear()
      ..addAll(
        _items
            .map((e) => PinterestClient.mediaKey(e.mediaUrl))
            .where((key) => key.isNotEmpty),
      );
    if (!_items.any((e) => e.pinId == item.pinId)) {
      await db.delete(
        'pinterest_seen',
        where: 'pinId = ?',
        whereArgs: [item.pinId],
      );
      _seen.remove(item.pinId);
      _pinIds.remove(item.pinId);
    }
    notifyListeners();
  }

  Future<void> clear() async {
    final db = await _db.database;
    await db.transaction((txn) async {
      await txn.delete('pinterest_history');
      await txn.delete('pinterest_seen');
    });
    _items.clear();
    _seen.clear();
    _pinIds.clear();
    _mediaKeys.clear();
    notifyListeners();
  }
}

extension on PinterestHistoryItem {
  PinterestHistoryItem copyWith({int? id}) => PinterestHistoryItem(
    id: id ?? this.id,
    pinId: pinId,
    board: board,
    author: author,
    title: title,
    pinUrl: pinUrl,
    mediaUrl: mediaUrl,
    thumbUrl: thumbUrl,
    kind: kind,
    status: status,
    account: account,
    createdAt: createdAt,
  );
}

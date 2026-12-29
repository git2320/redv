import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'db.dart';
import 'models.dart';

/// One finished queue entry kept after the queue is cleared.
class DownloadHistoryItem {
  const DownloadHistoryItem({
    this.id,
    required this.queueId,
    required this.url,
    required this.title,
    required this.status,
    this.error,
    this.kind,
    this.usedFallback = false,
    required this.createdAt,
    required this.finishedAt,
  });

  final int? id;
  final int queueId;
  final String url;
  final String title;
  final QueueStatus status;
  final String? error;
  final String? kind;
  final bool usedFallback;
  final int createdAt;
  final int finishedAt;

  DownloadHistoryItem copyWith({int? id}) => DownloadHistoryItem(
    id: id ?? this.id,
    queueId: queueId,
    url: url,
    title: title,
    status: status,
    error: error,
    kind: kind,
    usedFallback: usedFallback,
    createdAt: createdAt,
    finishedAt: finishedAt,
  );

  Map<String, Object?> toMap() => {
    'id': id,
    'queueId': queueId,
    'url': url,
    'title': title,
    'status': status.name,
    'error': error,
    'kind': kind,
    'usedFallback': usedFallback ? 1 : 0,
    'created': createdAt,
    'finished': finishedAt,
  };

  static DownloadHistoryItem fromMap(Map<String, Object?> map) =>
      DownloadHistoryItem(
        id: map['id'] as int?,
        queueId: (map['queueId'] as int?) ?? 0,
        url: (map['url'] as String?) ?? '',
        title: (map['title'] as String?) ?? '',
        status: queueStatusFromDb(map['status'] as String?),
        error: map['error'] as String?,
        kind: map['kind'] as String?,
        usedFallback: (map['usedFallback'] as int?) == 1,
        createdAt: (map['created'] as int?) ?? 0,
        finishedAt: (map['finished'] as int?) ?? 0,
      );
}

/// Persistent history of finished downloads.
///
/// Entries are keyed by the queue row they came from, so a retried or canceled
/// item updates its history row instead of adding duplicates. Clearing the
/// queue keeps this history until the user clears it explicitly.
class DownloadHistoryStore extends ChangeNotifier {
  DownloadHistoryStore(this._db);

  final AppDb _db;
  final List<DownloadHistoryItem> _items = [];

  static const int maxEntries = 500;

  List<DownloadHistoryItem> get items => List.unmodifiable(_items);

  Future<void> load() async {
    final db = await _db.database;
    final rows = await db.query(
      'download_history',
      orderBy: 'finished DESC, id DESC',
    );
    _items
      ..clear()
      ..addAll(rows.map(DownloadHistoryItem.fromMap));
    notifyListeners();
  }

  /// Saves or updates the history row for [item]'s terminal state.
  Future<void> record(QueueItem item, {int? at}) async {
    final queueId = item.id;
    if (queueId == null) return;
    final finished = at ?? DateTime.now().millisecondsSinceEpoch;
    DownloadHistoryItem? existing;
    for (final entry in _items) {
      if (entry.queueId == queueId) {
        existing = entry;
        break;
      }
    }
    var entry = DownloadHistoryItem(
      id: existing?.id,
      queueId: queueId,
      url: item.url,
      title: item.title,
      status: item.status,
      error: item.error,
      kind: item.kind,
      usedFallback: item.usedFallback,
      createdAt: item.createdAt,
      finishedAt: finished,
    );
    final db = await _db.database;
    if (existing?.id != null) {
      await db.update(
        'download_history',
        entry.toMap()..remove('id'),
        where: 'id = ?',
        whereArgs: [existing!.id],
      );
    } else {
      final id = await db.insert(
        'download_history',
        entry.toMap()..remove('id'),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      entry = entry.copyWith(id: id);
    }
    _items
      ..removeWhere((e) => e.queueId == queueId)
      ..add(entry)
      ..sort((a, b) {
        final byTime = b.finishedAt.compareTo(a.finishedAt);
        if (byTime != 0) return byTime;
        return (b.id ?? 0).compareTo(a.id ?? 0);
      });
    if (_items.length > maxEntries) {
      final removed = _items.sublist(maxEntries);
      _items.removeRange(maxEntries, _items.length);
      final ids = removed.map((e) => e.id).whereType<int>().toList();
      if (ids.isNotEmpty) {
        await db.delete(
          'download_history',
          where: 'id IN (${List.filled(ids.length, '?').join(',')})',
          whereArgs: ids,
        );
      }
    }
    notifyListeners();
  }

  Future<void> remove(DownloadHistoryItem item) async {
    final id = item.id;
    if (id == null) return;
    final db = await _db.database;
    await db.delete('download_history', where: 'id = ?', whereArgs: [id]);
    _items.removeWhere((e) => e.id == id);
    notifyListeners();
  }

  Future<void> clear() async {
    final db = await _db.database;
    await db.delete('download_history');
    _items.clear();
    notifyListeners();
  }
}

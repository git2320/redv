import 'package:flutter/foundation.dart';

import 'db.dart';
import 'models.dart';

class QueueStore extends ChangeNotifier {
  QueueStore(this._db);
  final AppDb _db;

  final List<QueueItem> _items = [];

  List<QueueItem> get items => List.unmodifiable(_items);
  List<QueueItem> get active =>
      _items.where((e) => e.isActive).toList(growable: false);
  List<QueueItem> get pending => _items
      .where((e) => e.status == QueueStatus.queued)
      .toList(growable: false);

  Future<void> load() async {
    final db = await _db.database;
    final rows = await db.query('queue', orderBy: 'created ASC');
    _items
      ..clear()
      ..addAll(rows.map(QueueItem.fromMap));
    notifyListeners();
  }

  Future<QueueItem> add(String url, String title) async {
    final db = await _db.database;
    final item = QueueItem(
      url: url,
      title: title,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    final id = await db.insert('queue', item.toMap()..remove('id'));
    final saved = item.copyWith(id: id);
    _items.add(saved);
    notifyListeners();
    return saved;
  }

  Future<void> update(QueueItem item) async {
    final db = await _db.database;
    await db.update(
      'queue',
      item.toMap()..remove('id'),
      where: 'id = ?',
      whereArgs: [item.id],
    );
    final index = _items.indexWhere((e) => e.id == item.id);
    if (index >= 0) {
      _items[index] = item;
      notifyListeners();
    }
  }

  Future<void> remove(QueueItem item) async {
    final db = await _db.database;
    await db.delete('queue', where: 'id = ?', whereArgs: [item.id]);
    _items.removeWhere((e) => e.id == item.id);
    notifyListeners();
  }

  Future<void> clearFinished() async {
    final done = _items
        .where(
          (e) =>
              e.status == QueueStatus.done ||
              e.status == QueueStatus.failed ||
              e.status == QueueStatus.canceled ||
              e.status == QueueStatus.unavailable,
        )
        .map((e) => e.id)
        .toList();
    if (done.isEmpty) return;
    final db = await _db.database;
    await db.delete(
      'queue',
      where: 'id IN (${List.filled(done.length, '?').join(',')})',
      whereArgs: done,
    );
    _items.removeWhere((e) => done.contains(e.id));
    notifyListeners();
  }

  QueueItem? byId(int? id) {
    if (id == null) return null;
    for (final item in _items) {
      if (item.id == id) return item;
    }
    return null;
  }
}

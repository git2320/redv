import 'dart:io';

import 'package:flutter/foundation.dart';

import 'db.dart';
import 'models.dart';

/// In-memory mirror of the media table, kept in sync with SQLite.
class MediaStore extends ChangeNotifier {
  MediaStore(this._db);
  final AppDb _db;

  final List<MediaItem> _items = [];
  final List<Collection> _collections = [];
  bool _loaded = false;

  bool get isLoaded => _loaded;
  List<MediaItem> get all => List.unmodifiable(_items);
  List<Collection> get collections => List.unmodifiable(_collections);

  /// Library items (not vaulted, not trashed).
  List<MediaItem> get library =>
      _items.where((e) => !e.vaulted && !e.isTrashed).toList(growable: false);

  List<MediaItem> get trashed =>
      _items.where((e) => e.isTrashed && !e.vaulted).toList(growable: false);

  List<MediaItem> get vaulted =>
      _items.where((e) => e.vaulted).toList(growable: false);

  /// True when a row (including trashed or vaulted media) already uses [path].
  bool knowsPath(String path) => _items.any((e) => e.path == path);

  /// True when a file for the canonical [mediaKey] is already in the library.
  ///
  /// The key is the direct media URL (see `XClient.mediaKey`). Matching on it
  /// stops the same photo or video from being saved twice when it appears in
  /// more than one post, or under both x.com and twitter.com links.
  bool knowsMedia(String mediaKey) {
    if (mediaKey.isEmpty) return false;
    return _items.any((e) => e.mediaUrl == mediaKey);
  }

  Collection? collectionById(int? id) {
    if (id == null) return null;
    for (final c in _collections) {
      if (c.id == id) return c;
    }
    return null;
  }

  Future<void> load() async {
    final db = await _db.database;
    final mediaRows = await db.query('media', orderBy: 'created DESC');
    final collectionRows = await db.query(
      'collections',
      orderBy: 'created ASC',
    );
    _items
      ..clear()
      ..addAll(mediaRows.map(MediaItem.fromMap));
    _collections
      ..clear()
      ..addAll(collectionRows.map(Collection.fromMap));
    _loaded = true;
    notifyListeners();
  }

  Future<MediaItem> add(MediaItem item) async {
    final db = await _db.database;
    final id = await db.insert('media', item.toMap()..remove('id'));
    final saved = item.copyWith(id: id);
    _items.insert(0, saved);
    notifyListeners();
    return saved;
  }

  Future<void> update(MediaItem item) async {
    final db = await _db.database;
    await db.update(
      'media',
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

  Future<void> moveToTrash(MediaItem item) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    await update(item.copyWith(deletedAt: now));
  }

  Future<void> restore(MediaItem item) async {
    await update(item.copyWith(clearDeletedAt: true));
  }

  /// Permanently removes the database row and deletes both files.
  Future<void> deleteForever(MediaItem item) async {
    final db = await _db.database;
    await db.delete('media', where: 'id = ?', whereArgs: [item.id]);
    _items.removeWhere((e) => e.id == item.id);
    await _deleteFile(item.path);
    if (item.thumbPath != null) await _deleteFile(item.thumbPath!);
    notifyListeners();
  }

  Future<void> emptyTrash() async {
    for (final item in trashed) {
      await deleteForever(item);
    }
  }

  Future<void> _deleteFile(String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (e) {
      debugPrint('redv: could not delete $path: $e');
    }
  }

  Future<Collection> addCollection(String name, int color) async {
    final db = await _db.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = await db.insert('collections', {
      'name': name,
      'color': color,
      'created': now,
    });
    final collection = Collection(
      id: id,
      name: name,
      color: color,
      createdAt: now,
    );
    _collections.add(collection);
    notifyListeners();
    return collection;
  }

  Future<void> deleteCollection(Collection collection) async {
    final db = await _db.database;
    await db.delete('collections', where: 'id = ?', whereArgs: [collection.id]);
    await db.update(
      'media',
      {'collectionId': null},
      where: 'collectionId = ?',
      whereArgs: [collection.id],
    );
    _collections.removeWhere((e) => e.id == collection.id);
    for (var i = 0; i < _items.length; i++) {
      if (_items[i].collectionId == collection.id) {
        _items[i] = _items[i].copyWith(clearCollection: true);
      }
    }
    notifyListeners();
  }

  Future<void> setCollection(
    Iterable<MediaItem> items,
    Collection? collection,
  ) async {
    for (final item in items) {
      await update(
        item.copyWith(
          collectionId: collection?.id,
          clearCollection: collection == null,
        ),
      );
    }
  }

  Future<void> setTags(Iterable<MediaItem> items, String tags) async {
    for (final item in items) {
      await update(item.copyWith(tags: tags));
    }
  }

  Set<String> get allTags {
    final set = <String>{};
    for (final item in _items) {
      set.addAll(item.tagList);
    }
    final list = set.toList()..sort();
    return list.toSet();
  }

  int get totalBytes => _items
      .where((e) => !e.vaulted)
      .fold(0, (sum, item) => sum + item.sizeBytes);
}

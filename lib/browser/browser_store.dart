import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../data/db.dart';

/// A page the user pinned from the in-app browser.
class BrowserBookmark {
  const BrowserBookmark({
    required this.id,
    required this.url,
    required this.title,
    required this.created,
  });

  final int id;
  final String url;
  final String title;
  final int created;

  factory BrowserBookmark.fromMap(Map<String, Object?> map) => BrowserBookmark(
        id: (map['id'] as num).toInt(),
        url: (map['url'] as String?) ?? '',
        title: (map['title'] as String?) ?? '',
        created: (map['created'] as num?)?.toInt() ?? 0,
      );

  String get label {
    final name = title.trim();
    if (name.isNotEmpty) return name;
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? url : host;
  }
}

/// One page in the browser history. Repeated visits update the same row so the
/// list stays a list of pages, not of every reload.
class BrowserVisit {
  const BrowserVisit({
    required this.id,
    required this.url,
    required this.title,
    required this.visited,
    required this.visits,
  });

  final int id;
  final String url;
  final String title;
  final int visited;
  final int visits;

  factory BrowserVisit.fromMap(Map<String, Object?> map) => BrowserVisit(
        id: (map['id'] as num).toInt(),
        url: (map['url'] as String?) ?? '',
        title: (map['title'] as String?) ?? '',
        visited: (map['visited'] as num?)?.toInt() ?? 0,
        visits: (map['visits'] as num?)?.toInt() ?? 1,
      );

  String get label {
    final name = title.trim();
    if (name.isNotEmpty) return name;
    final host = Uri.tryParse(url)?.host ?? '';
    return host.isEmpty ? url : host;
  }
}

/// Bookmarks and browsing history of the in-app browser, kept in the app
/// database next to the library so they survive restarts and backups.
class BrowserStore extends ChangeNotifier {
  BrowserStore(this._db);

  final AppDb _db;

  static const int historyLimit = 500;

  final List<BrowserBookmark> _bookmarks = [];
  final List<BrowserVisit> _history = [];

  List<BrowserBookmark> get bookmarks => List.unmodifiable(_bookmarks);
  List<BrowserVisit> get history => List.unmodifiable(_history);

  Future<void> load() async {
    final db = await _db.database;
    await _loadBookmarks(db);
    await _loadHistory(db);
    notifyListeners();
  }

  bool isBookmarked(String url) {
    final value = url.trim();
    if (value.isEmpty) return false;
    return _bookmarks.any((bookmark) => bookmark.url == value);
  }

  /// Adds the page, or removes it again when it is already pinned.
  Future<bool> toggleBookmark(String url, String title) async {
    final value = url.trim();
    if (!value.startsWith('http')) return false;
    final db = await _db.database;
    final index = _bookmarks.indexWhere((bookmark) => bookmark.url == value);
    if (index >= 0) {
      await db.delete(
        'browser_bookmarks',
        where: 'url = ?',
        whereArgs: [value],
      );
      _bookmarks.removeAt(index);
      notifyListeners();
      return false;
    }
    final created = DateTime.now().millisecondsSinceEpoch;
    final cleanTitle = title.trim();
    final id = await db.insert('browser_bookmarks', {
      'url': value,
      'title': cleanTitle,
      'created': created,
    });
    _bookmarks.insert(
      0,
      BrowserBookmark(
        id: id,
        url: value,
        title: cleanTitle,
        created: created,
      ),
    );
    notifyListeners();
    return true;
  }

  Future<void> removeBookmark(BrowserBookmark bookmark) async {
    final db = await _db.database;
    await db.delete(
      'browser_bookmarks',
      where: 'id = ?',
      whereArgs: [bookmark.id],
    );
    _bookmarks.removeWhere((item) => item.id == bookmark.id);
    notifyListeners();
  }

  /// Records a visit. Empty titles do not overwrite a known title, so a slow
  /// `document.title` cannot erase the name from an earlier visit.
  Future<void> visit(String url, String title) async {
    final value = url.trim();
    if (!value.startsWith('http')) return;
    final db = await _db.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    final cleanTitle = title.trim();
    final rows = await db.query(
      'browser_history',
      columns: ['id', 'visits'],
      where: 'url = ?',
      whereArgs: [value],
      limit: 1,
    );
    if (rows.isEmpty) {
      await db.insert('browser_history', {
        'url': value,
        'title': cleanTitle,
        'visited': now,
        'visits': 1,
      });
    } else {
      final row = rows.first;
      final visits = ((row['visits'] as num?)?.toInt() ?? 1) + 1;
      await db.update(
        'browser_history',
        {
          'visited': now,
          'visits': visits,
          if (cleanTitle.isNotEmpty) 'title': cleanTitle,
        },
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
    await _loadHistory(db);
    notifyListeners();
  }

  Future<void> removeVisit(BrowserVisit visit) async {
    final db = await _db.database;
    await db.delete(
      'browser_history',
      where: 'id = ?',
      whereArgs: [visit.id],
    );
    _history.removeWhere((item) => item.id == visit.id);
    notifyListeners();
  }

  Future<void> clearHistory() async {
    final db = await _db.database;
    await db.delete('browser_history');
    _history.clear();
    notifyListeners();
  }

  Future<void> _loadBookmarks(Database db) async {
    final rows = await db.query(
      'browser_bookmarks',
      orderBy: 'created DESC',
    );
    _bookmarks
      ..clear()
      ..addAll(rows.map(BrowserBookmark.fromMap));
  }

  Future<void> _loadHistory(Database db) async {
    final rows = await db.query(
      'browser_history',
      orderBy: 'visited DESC',
      limit: historyLimit,
    );
    _history
      ..clear()
      ..addAll(rows.map(BrowserVisit.fromMap));
  }
}

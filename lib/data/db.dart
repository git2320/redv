import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();

  Database? _db;

  Future<Database> get database async {
    final existing = _db;
    if (existing != null) return existing;
    final dir = await getApplicationSupportDirectory();
    final path = p.join(dir.path, 'redv.db');
    final db = await openDatabase(
      path,
      version: 1,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _create,
    );
    _db = db;
    return db;
  }

  Future<void> _create(Database db, int version) async {
    await db.execute('''
      CREATE TABLE media (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        path TEXT NOT NULL UNIQUE,
        thumb TEXT,
        title TEXT NOT NULL,
        subreddit TEXT,
        author TEXT,
        source TEXT,
        kind TEXT NOT NULL,
        size INTEGER NOT NULL DEFAULT 0,
        duration INTEGER NOT NULL DEFAULT 0,
        width INTEGER NOT NULL DEFAULT 0,
        height INTEGER NOT NULL DEFAULT 0,
        created INTEGER NOT NULL,
        collectionId INTEGER,
        tags TEXT NOT NULL DEFAULT '',
        vaulted INTEGER NOT NULL DEFAULT 0,
        deletedAt INTEGER
      )
    ''');
    await db.execute('CREATE INDEX idx_media_created ON media(created DESC)');
    await db.execute('CREATE INDEX idx_media_collection ON media(collectionId)');
    await db.execute('CREATE INDEX idx_media_vaulted ON media(vaulted)');

    await db.execute('''
      CREATE TABLE collections (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        color INTEGER NOT NULL,
        created INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE queue (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        url TEXT NOT NULL,
        title TEXT NOT NULL,
        status TEXT NOT NULL,
        progress REAL NOT NULL DEFAULT 0,
        error TEXT,
        created INTEGER NOT NULL,
        kind TEXT
      )
    ''');
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

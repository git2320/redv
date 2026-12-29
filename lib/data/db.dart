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
      version: 9,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _create,
      onUpgrade: _upgrade,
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
        mediaUrl TEXT,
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
    await db.execute(
      'CREATE INDEX idx_media_collection ON media(collectionId)',
    );
    await db.execute('CREATE INDEX idx_media_vaulted ON media(vaulted)');
    await db.execute('CREATE INDEX idx_media_mediaurl ON media(mediaUrl)');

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
        kind TEXT,
        usedFallback INTEGER NOT NULL DEFAULT 0,
        attempts INTEGER NOT NULL DEFAULT 0,
        nextRetryAt INTEGER
      )
    ''');

    await _createXHistory(db);
    await _createPinterestHistory(db);
    await _createBrowser(db);
    await _createDownloadHistory(db);
  }

  Future<void> _upgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createXHistory(db);
    }
    if (oldVersion < 3) {
      // Stores the direct media URL so the same photo or video is not saved
      // again when it shows up under another post or tweet.
      await db.execute('ALTER TABLE media ADD COLUMN mediaUrl TEXT');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_media_mediaurl ON media(mediaUrl)',
      );
    }
    if (oldVersion < 4) {
      await _createPinterestHistory(db);
    }
    if (oldVersion < 5) {
      // 1.10.0 marked a pin as seen when its page could not be resolved, so a
      // private pin that failed once stayed skipped. Drop those markers and
      // let the improved resolver try them again.
      await db.rawDelete(
        'DELETE FROM pinterest_seen WHERE pinId NOT IN '
        '(SELECT DISTINCT pinId FROM pinterest_history)',
      );
    }
    if (oldVersion < 6) {
      await _createBrowser(db);
    }
    if (oldVersion < 7) {
      // Records whether a queued video was saved through its Reddit preview
      // fallback, so old rows default to a normal download.
      await db.execute(
        'ALTER TABLE queue ADD COLUMN usedFallback INTEGER NOT NULL DEFAULT 0',
      );
    }
    if (oldVersion < 8) {
      // Automatic retries store how many attempts were scheduled and when the
      // next attempt is due.
      await db.execute(
        'ALTER TABLE queue ADD COLUMN attempts INTEGER NOT NULL DEFAULT 0',
      );
      await db.execute('ALTER TABLE queue ADD COLUMN nextRetryAt INTEGER');
    }
    if (oldVersion < 9) {
      await _createDownloadHistory(db);
    }
  }

  Future<void> _createDownloadHistory(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS download_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        queueId INTEGER NOT NULL UNIQUE,
        url TEXT NOT NULL,
        title TEXT NOT NULL,
        status TEXT NOT NULL,
        error TEXT,
        kind TEXT,
        usedFallback INTEGER NOT NULL DEFAULT 0,
        created INTEGER NOT NULL,
        finished INTEGER NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_download_history_finished '
      'ON download_history(finished DESC)',
    );
  }

  Future<void> _createXHistory(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS x_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        tweetId TEXT NOT NULL,
        source TEXT NOT NULL DEFAULT 'media',
        author TEXT,
        title TEXT,
        tweetUrl TEXT,
        mediaUrl TEXT NOT NULL,
        thumbUrl TEXT,
        kind TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'queued',
        account TEXT,
        created INTEGER NOT NULL,
        UNIQUE(tweetId, mediaUrl)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_x_history_created ON x_history(created DESC)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS x_seen (
        tweetId TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        account TEXT,
        created INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _createPinterestHistory(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pinterest_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        pinId TEXT NOT NULL,
        board TEXT,
        author TEXT,
        title TEXT,
        pinUrl TEXT,
        mediaUrl TEXT NOT NULL,
        thumbUrl TEXT,
        kind TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'queued',
        account TEXT,
        created INTEGER NOT NULL,
        UNIQUE(pinId, mediaUrl)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pinterest_history_created '
      'ON pinterest_history(created DESC)',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS pinterest_seen (
        pinId TEXT PRIMARY KEY,
        source TEXT NOT NULL,
        account TEXT,
        created INTEGER NOT NULL
      )
    ''');
  }

  Future<void> _createBrowser(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS browser_bookmarks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        url TEXT NOT NULL UNIQUE,
        title TEXT NOT NULL DEFAULT '',
        created INTEGER NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS browser_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        url TEXT NOT NULL UNIQUE,
        title TEXT NOT NULL DEFAULT '',
        visited INTEGER NOT NULL,
        visits INTEGER NOT NULL DEFAULT 1
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_browser_history_visited '
      'ON browser_history(visited DESC)',
    );
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

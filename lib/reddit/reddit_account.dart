import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'saved_posts.dart';

/// Result of one saved-posts sync.
class SavedSyncReport {
  const SavedSyncReport({
    required this.scanned,
    required this.queued,
    required this.skipped,
    this.unavailable = 0,
  });

  /// Saved posts inspected during the sync.
  final int scanned;

  /// Downloadable media links added to the queue.
  final int queued;

  /// Media links already saved or queued, plus non-media posts.
  final int skipped;

  /// Saved posts that were removed or had no valid media left.
  final int unavailable;
}

/// One connected Reddit account.
class RedditAccountInfo {
  const RedditAccountInfo({
    required this.id,
    this.username,
    required this.active,
  });

  final String id;
  final String? username;
  final bool active;
}

/// A Reddit session captured from the in-app login WebView.
///
/// Android does not let apps read Chrome's cookie jar, so "connect Reddit"
/// opens Reddit's own login page in a WebView. Sessions stay on this device
/// (encrypted at rest) and are used to read your saved posts. Multiple accounts
/// can be connected and switched between.
class RedditAccount extends ChangeNotifier {
  RedditAccount();

  static const _legacyCookieKey = 'reddit_cookie_v1';
  static const _legacyUserKey = 'reddit_user_v1';
  static const _legacySeenKey = 'reddit_saved_seen_v1';
  static const _accountsKey = 'reddit_accounts_v1';
  static const _activeKey = 'reddit_active_account_v1';
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36';

  final _secure = const FlutterSecureStorage();
  late final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 25),
      receiveTimeout: const Duration(seconds: 60),
      followRedirects: true,
      headers: {
        'User-Agent': _userAgent,
        'Accept': 'application/json, text/plain, */*',
      },
    ),
  );

  final Map<String, String> _cookies = {};
  final Map<String, String> _usernames = {};
  String? _activeId;
  bool _syncing = false;

  bool get connected =>
      ((_cookies[_activeId] ?? '').contains('reddit_session='));
  String? get username => _usernames[_activeId];
  String? get cookie => _cookies[_activeId];
  bool get syncing => _syncing;
  String? get activeAccountId => _activeId;

  List<RedditAccountInfo> get accounts => [
    for (final id in _cookies.keys)
      RedditAccountInfo(
        id: id,
        username: _usernames[id],
        active: id == _activeId,
      ),
  ];

  Future<void> load() async {
    _cookies.clear();
    _usernames.clear();

    final idsRaw = await _secure.read(key: _accountsKey);
    if (idsRaw != null && idsRaw.isNotEmpty) {
      try {
        final ids = jsonDecode(idsRaw);
        if (ids is List) {
          for (final rawId in ids) {
            final id = rawId.toString();
            final cookie = await _secure.read(key: _cookieKeyFor(id));
            if (cookie == null || cookie.isEmpty) continue;
            _cookies[id] = cookie;
            final name = await _secure.read(key: _userKeyFor(id));
            if (name != null && name.isNotEmpty) _usernames[id] = name;
          }
        }
      } catch (_) {}
    }

    // Migrate a previous single-account install.
    if (_cookies.isEmpty) {
      final legacy = await _secure.read(key: _legacyCookieKey);
      if (legacy != null && legacy.isNotEmpty) {
        const id = 'default';
        _cookies[id] = legacy;
        final name = await _secure.read(key: _legacyUserKey);
        if (name != null && name.isNotEmpty) _usernames[id] = name;
        await _persist();
        await _secure.delete(key: _legacyCookieKey);
        await _secure.delete(key: _legacyUserKey);
      }
    }

    _activeId = await _secure.read(key: _activeKey);
    if (_activeId == null || !_cookies.containsKey(_activeId)) {
      _activeId = _cookies.isEmpty ? null : _cookies.keys.first;
    }
    notifyListeners();
  }

  /// Stores the cookie jar read from the login WebView as a new account.
  Future<void> connect(String cookieJar) async {
    final id = 'acc_${DateTime.now().millisecondsSinceEpoch}';
    _cookies[id] = cookieJar;
    _usernames.remove(id);
    _activeId = id;
    await _persist();
    notifyListeners();
    // The username is cosmetic; do not block the login screen on it.
    unawaited(_refreshUsername(id));
  }

  Future<void> _refreshUsername(String id) async {
    final name = await _fetchUsername();
    if (name == null || name.isEmpty) return;
    _usernames[id] = name;
    await _persist();
    notifyListeners();
  }

  Future<void> switchAccount(String id) async {
    if (!_cookies.containsKey(id)) return;
    _activeId = id;
    await _persist();
    notifyListeners();
  }

  Future<void> removeAccount(String id) async {
    if (!_cookies.containsKey(id)) return;
    _cookies.remove(id);
    _usernames.remove(id);
    await _secure.delete(key: _cookieKeyFor(id));
    await _secure.delete(key: _userKeyFor(id));
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_seenKeyFor(id));
    await prefs.remove(_cursorKeyFor(id));
    if (_activeId == id) {
      _activeId = _cookies.isEmpty ? null : _cookies.keys.first;
    }
    await _persist();
    notifyListeners();
  }

  /// Removes the active account.
  Future<void> disconnect() async {
    final id = _activeId;
    if (id != null) await removeAccount(id);
  }

  Future<void> _persist() async {
    await _secure.write(
      key: _accountsKey,
      value: jsonEncode(_cookies.keys.toList()),
    );
    final id = _activeId;
    if (id == null) {
      await _secure.delete(key: _activeKey);
    } else {
      await _secure.write(key: _activeKey, value: id);
    }
    for (final id in _cookies.keys) {
      await _secure.write(key: _cookieKeyFor(id), value: _cookies[id]!);
      final name = _usernames[id];
      if (name == null) {
        await _secure.delete(key: _userKeyFor(id));
      } else {
        await _secure.write(key: _userKeyFor(id), value: name);
      }
    }
  }

  String _cookieKeyFor(String id) => 'reddit_cookie_$id';
  String _userKeyFor(String id) => 'reddit_user_$id';
  String _seenKeyFor(String id) => 'reddit_saved_seen_$id';
  String _cursorKeyFor(String id) => 'reddit_saved_cursor_$id';

  Options _authOptions() => Options(
    headers: {
      'Cookie': cookie ?? '',
      'Accept': 'application/json',
      'X-Requested-With': 'XMLHttpRequest',
      'Referer': 'https://www.reddit.com/saved/',
    },
  );

  Future<String?> _fetchUsername() async {
    if (!connected) return null;
    try {
      final response = await _dio.get<dynamic>(
        'https://www.reddit.com/api/v1/me.json',
        options: _authOptions(),
      );
      final data = response.data;
      if (data is Map) return (data['name'] as String?)?.trim();
    } catch (_) {
      // A missing username is not fatal; saved posts still work.
    }
    return null;
  }

  /// Walks pages of `/saved.json` and hands each media URL to [enqueue].
  ///
  /// [isKnown] lets the caller skip links already in the library or queue.
  /// Set [stopWhenNoNew] for the automatic check: because Reddit lists newest
  /// saves first, it can stop as soon as a page contains no new posts and
  /// nothing had to be queued again. [maxPages] caps how much history one
  /// automatic check reads.
  ///
  /// Every post on a visited page is inspected even when it was seen before,
  /// so a failed or canceled download can be queued again. When [backfillPages]
  /// is positive, older saved pages that did not fit in earlier automatic
  /// checks are resumed from a per-account cursor.
  Future<SavedSyncReport> syncSaved({
    required Future<void> Function(String url, String? title) enqueue,
    required bool Function(String url) isKnown,
    void Function(int scanned, int queued)? onProgress,
    int? maxPages,
    bool stopWhenNoNew = false,
    int backfillPages = 0,
  }) async {
    if (!connected) throw StateError('Connect your Reddit account first.');
    if (_syncing) throw StateError('A saved-posts sync is already running.');
    _syncing = true;
    notifyListeners();
    final seenKeyId = _activeId ?? 'default';
    try {
      final seen = await _loadSeen(seenKeyId);
      var scanned = 0;
      var queued = 0;
      var skipped = 0;
      var unavailable = 0;

      Future<({bool reachedEnd, bool cutByBudget, String? next})> scanFrom(
        String? startAfter, {
        int? pageLimit,
        bool stopAtSeen = false,
      }) async {
        var after = startAfter;
        var pages = 0;
        while (true) {
          final page = await _fetchSavedPage(after);
          final data =
              (page['data'] as Map?)?.cast<String, dynamic>() ??
              const <String, dynamic>{};
          final children = (data['children'] as List?) ?? const [];
          var newPostsOnPage = 0;
          var queuedOnPage = 0;

          for (final raw in children) {
            if (raw is! Map || raw['kind'] != 't3') continue;
            final post = (raw['data'] as Map?)?.cast<String, dynamic>();
            if (post == null) continue;
            scanned++;

            final id = (post['name'] ?? post['id'])?.toString();
            final isNew = id == null || !seen.contains(id);
            if (isNew) newPostsOnPage++;

            final gone = savedPostUnavailable(post);
            final urls = gone ? const <String>[] : savedMediaUrls(post);
            var added = 0;
            if (urls.isEmpty) {
              if (gone) {
                unavailable++;
              } else {
                skipped++;
              }
            } else {
              for (final url in urls) {
                if (isKnown(url)) {
                  skipped++;
                  continue;
                }
                await enqueue(url, post['title'] as String?);
                added++;
              }
            }
            // Text-only posts are remembered too, so the automatic check can
            // stop at a page it has already processed. Media failures are
            // retried because the seen check never hides a post's media.
            if (id != null) seen.add(id);
            queued += added;
            queuedOnPage += added;
          }

          onProgress?.call(scanned, queued);
          final next = data['after'] as String?;
          if (next == null || next.isEmpty) {
            return (reachedEnd: true, cutByBudget: false, next: null);
          }
          after = next;
          pages++;
          if (stopAtSeen &&
              stopWhenNoNew &&
              newPostsOnPage == 0 &&
              queuedOnPage == 0) {
            return (reachedEnd: false, cutByBudget: false, next: after);
          }
          if (pageLimit != null && pageLimit > 0 && pages >= pageLimit) {
            return (reachedEnd: false, cutByBudget: true, next: after);
          }
          await Future<void>.delayed(const Duration(milliseconds: 700));
        }
      }

      final top = await scanFrom(null, pageLimit: maxPages, stopAtSeen: true);
      var cursor = await _loadCursor(seenKeyId);
      if (top.reachedEnd) {
        cursor = '';
      } else if (top.next != null && top.next!.isNotEmpty) {
        if (cursor == null) {
          cursor = top.next;
        } else if (cursor.isEmpty && top.cutByBudget) {
          // More than [maxPages] pages of brand-new saves accumulated since
          // the last check; continue where this pass stopped next time.
          cursor = top.next;
        }
      }
      await _saveCursor(seenKeyId, cursor);

      if (backfillPages > 0 && cursor != null && cursor.isNotEmpty) {
        final older = await scanFrom(cursor, pageLimit: backfillPages);
        cursor = older.reachedEnd ? '' : (older.next ?? cursor);
        await _saveCursor(seenKeyId, cursor);
      }

      await _saveSeen(seenKeyId, seen);
      return SavedSyncReport(
        scanned: scanned,
        queued: queued,
        skipped: skipped,
        unavailable: unavailable,
      );
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> _fetchSavedPage(String? after) async {
    final failures = <String>[];
    final name = username;
    final urls = <String>[
      'https://www.reddit.com/saved.json',
      'https://old.reddit.com/saved.json',
      if (name != null && name.isNotEmpty) ...[
        'https://www.reddit.com/user/$name/saved.json',
        'https://old.reddit.com/user/$name/saved.json',
      ],
    ];
    for (final url in urls) {
      try {
        final response = await _dio.get<dynamic>(
          url,
          queryParameters: {
            'limit': 100,
            'raw_json': 1,
            if (after != null) 'after': after,
          },
          options: _authOptions(),
        );
        final raw = response.data;
        final data = raw is String ? jsonDecode(raw) : raw;
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          if (map['error'] != null) {
            failures.add('$url: ${map['error']}');
            continue;
          }
          return map;
        }
        failures.add('$url: unexpected response');
      } on DioException catch (e) {
        failures.add('$url: ${e.response?.statusCode ?? e.type.name}');
      } catch (e) {
        failures.add('$url: $e');
      }
    }
    throw Exception(
      'Reddit did not return your saved posts (${failures.join(', ')}). '
      'Log in again, or check that Reddit still allows this session.',
    );
  }

  Future<String?> _loadCursor(String keyId) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_cursorKeyFor(keyId));
  }

  Future<void> _saveCursor(String keyId, String? cursor) async {
    final prefs = await SharedPreferences.getInstance();
    if (cursor == null) {
      await prefs.remove(_cursorKeyFor(keyId));
    } else {
      await prefs.setString(_cursorKeyFor(keyId), cursor);
    }
  }

  Future<Set<String>> _loadSeen(String keyId) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_seenKeyFor(keyId));
    if (raw != null && raw.isNotEmpty) return _decodeSeen(raw);
    // Migrate seen list saved by a previous single-account build.
    final legacy = prefs.getString(_legacySeenKey);
    if (legacy != null && legacy.isNotEmpty) return _decodeSeen(legacy);
    return <String>{};
  }

  Set<String> _decodeSeen(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.map((e) => e.toString()).toSet();
    } catch (_) {}
    return <String>{};
  }

  Future<void> _saveSeen(String keyId, Set<String> seen) async {
    final prefs = await SharedPreferences.getInstance();
    final list = seen.toList();
    final trimmed = list.length > 5000
        ? list.sublist(list.length - 5000)
        : list;
    await prefs.setString(_seenKeyFor(keyId), jsonEncode(trimmed));
  }
}

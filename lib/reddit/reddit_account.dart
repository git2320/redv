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
  });

  final int scanned;
  final int queued;
  final int skipped;
}

/// A Reddit session captured from the in-app login WebView.
///
/// Android does not let apps read Chrome's cookie jar, so "connect Reddit"
/// opens Reddit's own login page in a WebView. The session cookie stays on this
/// device (encrypted at rest) and is used to read your saved posts.
class RedditAccount extends ChangeNotifier {
  RedditAccount();

  static const _cookieKey = 'reddit_cookie_v1';
  static const _userKey = 'reddit_user_v1';
  static const _seenKey = 'reddit_saved_seen_v1';
  static const _userAgent =
      'Mozilla/5.0 (Linux; Android 13; Pixel 7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36';

  final _secure = const FlutterSecureStorage();
  late final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 25),
    receiveTimeout: const Duration(seconds: 60),
    followRedirects: true,
    headers: {
      'User-Agent': _userAgent,
      'Accept': 'application/json, text/plain, */*',
    },
  ));

  String? _cookie;
  String? _username;
  bool _syncing = false;

  bool get connected => (_cookie ?? '').contains('reddit_session=');
  String? get username => _username;
  String? get cookie => _cookie;
  bool get syncing => _syncing;

  Future<void> load() async {
    _cookie = await _secure.read(key: _cookieKey);
    _username = await _secure.read(key: _userKey);
    notifyListeners();
  }

  /// Stores the cookie jar read from the login WebView.
  Future<void> connect(String cookieJar) async {
    _cookie = cookieJar;
    await _secure.write(key: _cookieKey, value: cookieJar);
    notifyListeners();
    // The username is cosmetic; do not block the login screen on it.
    unawaited(_refreshUsername());
  }

  Future<void> _refreshUsername() async {
    final name = await _fetchUsername();
    if (name == null || name.isEmpty) return;
    _username = name;
    await _secure.write(key: _userKey, value: name);
    notifyListeners();
  }

  Future<void> disconnect() async {
    _cookie = null;
    _username = null;
    await _secure.delete(key: _cookieKey);
    await _secure.delete(key: _userKey);
    notifyListeners();
  }

  Options _authOptions() => Options(headers: {
        'Cookie': _cookie ?? '',
        'Accept': 'application/json',
        'X-Requested-With': 'XMLHttpRequest',
        'Referer': 'https://www.reddit.com/saved/',
      });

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
  /// saves first, it can stop as soon as a page contains no unseen posts.
  /// [maxPages] caps how much history one automatic check reads.
  Future<SavedSyncReport> syncSaved({
    required Future<void> Function(String url, String? title) enqueue,
    required bool Function(String url) isKnown,
    void Function(int scanned, int queued)? onProgress,
    int? maxPages,
    bool stopWhenNoNew = false,
  }) async {
    if (!connected) throw StateError('Connect your Reddit account first.');
    if (_syncing) throw StateError('A saved-posts sync is already running.');
    _syncing = true;
    notifyListeners();
    try {
      final seen = await _loadSeen();
      var scanned = 0;
      var queued = 0;
      var skipped = 0;
      var pages = 0;
      String? after;

      while (true) {
        final page = await _fetchSavedPage(after);
        final data = (page['data'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
        final children = (data['children'] as List?) ?? const [];
        var newPostsOnPage = 0;

        for (final raw in children) {
          if (raw is! Map || raw['kind'] != 't3') continue;
          final post = (raw['data'] as Map?)?.cast<String, dynamic>();
          if (post == null) continue;
          scanned++;

          final id = (post['name'] ?? post['id'])?.toString();
          final isNew = id == null || !seen.contains(id);
          if (!isNew) {
            skipped++;
            continue;
          }
          newPostsOnPage++;

          var added = 0;
          for (final url in savedMediaUrls(post)) {
            if (isKnown(url)) {
              skipped++;
              continue;
            }
            await enqueue(url, post['title'] as String?);
            added++;
          }
          // Remember text-only posts too, so an automatic check can stop at a
          // page it has already processed instead of scanning it again.
          if (id != null) seen.add(id);
          queued += added;
          if (added == 0) skipped++;
        }

        pages++;
        onProgress?.call(scanned, queued);
        after = data['after'] as String?;
        if (after == null || after.isEmpty) break;
        if (stopWhenNoNew && newPostsOnPage == 0) break;
        if (maxPages != null && maxPages > 0 && pages >= maxPages) break;
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }

      await _saveSeen(seen);
      return SavedSyncReport(scanned: scanned, queued: queued, skipped: skipped);
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>> _fetchSavedPage(String? after) async {
    final failures = <String>[];
    final urls = <String>[
      'https://www.reddit.com/saved.json',
      'https://old.reddit.com/saved.json',
      if (_username != null && _username!.isNotEmpty) ...[
        'https://www.reddit.com/user/$_username/saved.json',
        'https://old.reddit.com/user/$_username/saved.json',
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

  Future<Set<String>> _loadSeen() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_seenKey);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) return decoded.map((e) => e.toString()).toSet();
    } catch (_) {}
    return <String>{};
  }

  Future<void> _saveSeen(Set<String> seen) async {
    final prefs = await SharedPreferences.getInstance();
    final list = seen.toList();
    final trimmed = list.length > 5000 ? list.sublist(list.length - 5000) : list;
    await prefs.setString(_seenKey, jsonEncode(trimmed));
  }
}

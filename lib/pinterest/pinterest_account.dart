import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../reddit/link_parser.dart';

/// A single Pinterest session captured from the in-app login WebView.
///
/// Only the cookies needed to keep the session alive are stored, encrypted with
/// Android Keystore-backed secure storage. They are used to open the saved-pins
/// page and are never sent anywhere else.
class PinterestAccount extends ChangeNotifier {
  PinterestAccount();

  static const _cookieKey = 'pinterest_cookie_v1';
  static const _userKey = 'pinterest_user_v1';
  static const _boardKey = 'pinterest_board_v1';

  final _secure = const FlutterSecureStorage();

  String? _cookie;
  String? _username;
  String? _lastBoardUrl;

  bool get connected {
    final cookie = _cookie;
    if (cookie == null) return false;
    for (final part in cookie.split(';')) {
      final raw = part.trim();
      if (raw == 'auth=1' || raw == '_auth=1') return true;
    }
    return false;
  }

  String? get cookie => _cookie;
  String? get username => _username;

  /// The board last imported, so the import page can reopen it instead of
  /// Pinterest's saved tab, which can show an ideas feed. Secret and private
  /// boards are only reachable while the stored session is valid.
  String? get lastBoardUrl => _lastBoardUrl;

  Future<void> load() async {
    _cookie = await _secure.read(key: _cookieKey);
    _username = await _secure.read(key: _userKey);
    _lastBoardUrl = await _secure.read(key: _boardKey);
    notifyListeners();
  }

  Future<void> connect(String cookieJar, {String? username}) async {
    final cleaned = normalizeUsername(username);
    _username = cleaned.isEmpty ? null : cleaned;
    _cookie = cookieJar.trim();
    await _persist();
    notifyListeners();
  }

  Future<void> setUsername(String value) async {
    final cleaned = normalizeUsername(value);
    _username = cleaned.isEmpty ? null : cleaned;
    await _persist();
    notifyListeners();
  }

  /// Remembers the board the user imported. Only Pinterest board addresses
  /// are kept; anything else is ignored.
  Future<void> setLastBoardUrl(String? value) async {
    final url = (value ?? '').trim();
    if (!LinkParser.isPinterestHost(url)) return;
    _lastBoardUrl = url;
    await _secure.write(key: _boardKey, value: url);
    notifyListeners();
  }

  Future<void> clearLastBoard() async {
    _lastBoardUrl = null;
    await _secure.delete(key: _boardKey);
    notifyListeners();
  }

  /// True when [url] is an absolute Pinterest board address for [username].
  /// Pin pages, the saved tab and other sites are rejected, so a remembered
  /// address can only ever reopen a board.
  static bool isBoardUrlFor(String url, String? username) {
    if (!LinkParser.isPinterestHost(url)) return false;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return false;
    final segments = uri.pathSegments.where((e) => e.isNotEmpty).toList();
    if (segments.length < 2 || segments.first == 'pin') return false;
    // /<user>/_saved/, /<user>/_created/ and similar are profile tabs, not
    // boards, and the saved tab is the page this is meant to avoid.
    if (segments[1].startsWith('_')) return false;
    final name = normalizeUsername(username);
    if (name.isEmpty) return true;
    return segments.first.toLowerCase() == name.toLowerCase();
  }

  Future<void> disconnect() async {
    _cookie = null;
    _username = null;
    _lastBoardUrl = null;
    await _secure.delete(key: _cookieKey);
    await _secure.delete(key: _userKey);
    await _secure.delete(key: _boardKey);
    notifyListeners();
  }

  Future<void> _persist() async {
    final cookie = _cookie;
    if (cookie == null || cookie.isEmpty) {
      await _secure.delete(key: _cookieKey);
    } else {
      await _secure.write(key: _cookieKey, value: cookie);
    }
    final name = _username;
    if (name == null || name.isEmpty) {
      await _secure.delete(key: _userKey);
    } else {
      await _secure.write(key: _userKey, value: name);
    }
  }

  static String normalizeUsername(String? value) {
    var name = (value ?? '').trim();
    while (name.startsWith('@')) {
      name = name.substring(1);
    }
    final uri = Uri.tryParse(name.contains('://') ? name : 'https://$name');
    final host = uri?.host.toLowerCase() ?? '';
    if (uri != null && host.contains('pinterest.')) {
      final segments = uri.pathSegments.where((e) => e.isNotEmpty).toList();
      if (segments.isNotEmpty) name = segments.first;
    } else if (name.contains('/')) {
      name = name.split('/').firstWhere((e) => e.isNotEmpty, orElse: () => '');
    }
    name = name.replaceAll(RegExp(r'[^A-Za-z0-9_.]'), '');
    return name.length > 40 ? name.substring(0, 40) : name;
  }
}

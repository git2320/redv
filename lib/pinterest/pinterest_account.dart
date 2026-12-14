import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// A single Pinterest session captured from the in-app login WebView.
///
/// Only the cookies needed to keep the session alive are stored, encrypted with
/// Android Keystore-backed secure storage. They are used to open the saved-pins
/// page and are never sent anywhere else.
class PinterestAccount extends ChangeNotifier {
  PinterestAccount();

  static const _cookieKey = 'pinterest_cookie_v1';
  static const _userKey = 'pinterest_user_v1';

  final _secure = const FlutterSecureStorage();

  String? _cookie;
  String? _username;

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

  Future<void> load() async {
    _cookie = await _secure.read(key: _cookieKey);
    _username = await _secure.read(key: _userKey);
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

  Future<void> disconnect() async {
    _cookie = null;
    _username = null;
    await _secure.delete(key: _cookieKey);
    await _secure.delete(key: _userKey);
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

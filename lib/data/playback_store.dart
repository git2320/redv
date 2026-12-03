import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the last playback position of each library item.
class PlaybackStore {
  static const _prefix = 'playback_pos_';

  Future<int?> position(int id) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt('$_prefix$id');
  }

  Future<void> save(int id, int milliseconds) async {
    if (milliseconds < 1000) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('$_prefix$id', milliseconds);
  }

  Future<void> clear(int id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$_prefix$id');
  }
}

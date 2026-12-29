import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'config.dart';

/// Small append-only log kept in the app's private storage.
///
/// It is only written when redv is running and can be shared from Settings,
/// which makes debugging possible without adb or a desktop connection.
class AppLogger {
  AppLogger._();

  static const fileName = 'redv_debug.log';
  static const _maxBytes = 512 * 1024;
  static File? _file;
  static Future<void> _writes = Future<void>.value();

  static Future<void> init() async {
    try {
      final dir = await getApplicationSupportDirectory();
      _file = File(p.join(dir.path, fileName));
      FlutterError.onError = (details) {
        log('flutter', '${details.exception}\n${details.stack}');
        FlutterError.presentError(details);
      };
      log('app', 'redv started (v${AppConfig.version})');
    } catch (_) {
      // Logging must never block startup.
    }
  }

  static void log(String tag, Object? message) {
    final file = _file;
    if (file == null) return;
    final line = '${DateTime.now().toIso8601String()} [$tag] $message\n';
    // Serialise writes: concurrent appends and rotation used to race and cut
    // lines in half when many downloads failed at once.
    _writes = _writes.then((_) => _append(file, line));
  }

  static Future<void> _append(File file, String line) async {
    try {
      if (await file.exists() && await file.length() > _maxBytes) {
        final contents = await file.readAsString();
        var cut = contents.indexOf('\n', contents.length ~/ 2);
        if (cut < 0) cut = contents.length ~/ 2;
        await file.writeAsString(
          cut + 1 >= contents.length ? '' : contents.substring(cut + 1),
        );
      }
      await file.writeAsString(line, mode: FileMode.append);
    } catch (_) {}
  }

  /// Waits for pending log writes before the log file is moved or removed.
  static Future<void> flush() async {
    await _writes;
  }

  /// Returns the current log file, creating an empty one if needed.
  static Future<File?> export() async {
    final file = _file;
    if (file == null) return null;
    try {
      await _writes;
      if (!await file.exists()) await file.create(recursive: true);
      return file;
    } catch (_) {
      return null;
    }
  }
}

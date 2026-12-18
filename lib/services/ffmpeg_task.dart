import 'dart:async';

import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit_config.dart';

Future<void> _queue = Future<void>.value();

/// Runs an FFmpeg/FFprobe operation after earlier ones finish, then clears
/// FFmpegKit's session history.
///
/// FFmpegKit keeps completed sessions and their logs in a native registry.
/// Bulk downloads used to leave hundreds of sessions behind, which kept
/// hundreds of megabytes of native/log memory alive. Running one command at a
/// time also avoids stacking several FFmpeg instances on a low-memory phone.
Future<T> runFfmpegExclusive<T>(Future<T> Function() action) {
  final completer = Completer<T>();
  _queue = _queue.then((_) async {
    try {
      completer.complete(await action());
    } catch (e, st) {
      completer.completeError(e, st);
    } finally {
      try {
        await FFmpegKitConfig.clearSessions();
      } catch (_) {}
    }
  });
  return completer.future;
}

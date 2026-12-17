import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:path/path.dart' as p;

import '../data/media_store.dart';
import '../data/models.dart';
import '../data/settings.dart';

Future<void> _thumbnailQueue = Future<void>.value();

/// Extracts a still frame for a video or GIF using the bundled FFmpeg.
///
/// The converter build is deliberately small, so several output formats are
/// tried: MJPEG first, then PNG. No `scale` filter is used — older FFmpeg builds
/// can fail on `scale=640:-1` for odd-height videos, which left downloads with
/// no thumbnail at all.
///
/// Calls are queued, so parallel downloads never run several FFmpeg instances
/// at once (each one holds native memory).
Future<String?> makeThumbnail(
  String mediaPath,
  int stamp,
  String downloadDir,
) {
  final result = _thumbnailQueue.then(
    (_) => _makeThumbnail(mediaPath, stamp, downloadDir),
  );
  _thumbnailQueue = result.then<void>((_) {}, onError: (Object _) {});
  return result;
}

Future<String?> _makeThumbnail(
  String mediaPath,
  int stamp,
  String downloadDir,
) async {
  final dir = Directory(p.join(downloadDir, '.thumbs'));
  if (!await dir.exists()) await dir.create(recursive: true);
  final base = p.join(dir.path, 'thumb_$stamp');

  final commands = <List<String>>[
    for (final seek in ['1', '0']) ...[
      [seek, '-frames:v', '1', '-q:v', '3', '$base.jpg'],
      [seek, '-frames:v', '1', '-an', '$base.png'],
    ],
  ];

  for (final parts in commands) {
    final seek = parts.first;
    final output = parts.last;
    final args = parts.sublist(1, parts.length - 1).join(' ');
    final command = '-y -ss $seek -i "$mediaPath" $args "$output"';
    try {
      final session = await FFmpegKit.execute(command);
      final code = await session.getReturnCode();
      if (!ReturnCode.isSuccess(code)) continue;
      final file = File(output);
      if (await file.exists() && await file.length() > 0) return output;
    } catch (_) {
      // Try the next format.
    }
  }
  return null;
}

/// Fills in missing thumbnails for downloads made by older builds.
class ThumbnailRepair {
  ThumbnailRepair({required this.library, required this.settings});

  final MediaStore library;
  final Settings settings;

  Future<int> run({int limit = 30}) async {
    final candidates = library.all
        .where((e) =>
            !e.vaulted &&
            !e.isTrashed &&
            (e.kind == MediaKind.video || e.kind == MediaKind.gif) &&
            (e.thumbPath == null || !File(e.thumbPath!).existsSync()))
        .take(limit)
        .toList();
    var fixed = 0;
    for (final item in candidates) {
      if (!File(item.path).existsSync()) continue;
      final thumb = await makeThumbnail(
        item.path,
        item.createdAt,
        settings.downloadDir,
      );
      if (thumb == null) continue;
      await library.update(item.copyWith(thumbPath: thumb));
      fixed++;
    }
    return fixed;
  }
}

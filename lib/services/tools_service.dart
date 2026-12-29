import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_converter_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_converter_gpl/return_code.dart';
import 'package:path/path.dart' as p;

import '../core/utils.dart';
import '../data/settings.dart';
import 'ffmpeg_task.dart';

enum ToolOp { mp3, compress, trim, gifToMp4, convert }

extension ToolOpX on ToolOp {
  String get title => switch (this) {
    ToolOp.mp3 => 'Extract audio (MP3)',
    ToolOp.compress => 'Compress',
    ToolOp.trim => 'Trim',
    ToolOp.gifToMp4 => 'GIF to MP4',
    ToolOp.convert => 'Convert to MP4',
  };
}

class ToolResult {
  const ToolResult.success(this.path) : error = null;
  const ToolResult.failure(this.error) : path = null;
  final String? path;
  final String? error;
  bool get ok => path != null;
}

class ToolsService {
  ToolsService(this.settings);
  final Settings settings;

  Future<ToolResult> run(
    ToolOp op,
    String input, {
    int startMs = 0,
    int endMs = 0,
    int crf = 27,
  }) async {
    final base = sanitizeFileName(p.basenameWithoutExtension(input));
    await ensureDir(settings.downloadDir);

    final ext = switch (op) {
      ToolOp.mp3 => '.mp3',
      ToolOp.gifToMp4 => '.mp4',
      _ => '.mp4',
    };
    final output = uniquePath(settings.downloadDir, '${base}_${op.name}', ext);

    final commands = <String>[];
    switch (op) {
      case ToolOp.mp3:
        commands.add('-y -i "$input" -vn -c:a libmp3lame -q:a 2 "$output"');
      case ToolOp.compress:
        commands.addAll([
          '-y -i "$input" -c:v libx264 -preset veryfast -crf $crf -c:a aac -b:a 128k "$output"',
          '-y -i "$input" -c:v libopenh264 -b:v 2M -c:a aac -b:a 128k "$output"',
          '-y -i "$input" -c:v mpeg4 -q:v 6 -c:a aac -b:a 128k "$output"',
        ]);
      case ToolOp.trim:
        final end = endMs > startMs ? endMs : 0;
        final duration = end > 0
            ? ((end - startMs) / 1000).toStringAsFixed(3)
            : null;
        if (duration != null) {
          commands.add(
            '-y -ss ${(startMs / 1000).toStringAsFixed(3)} -i "$input" -t $duration '
            '-c copy -avoid_negative_ts make_zero "$output"',
          );
        } else {
          commands.add(
            '-y -ss ${(startMs / 1000).toStringAsFixed(3)} -i "$input" '
            '-c copy -avoid_negative_ts make_zero "$output"',
          );
        }
      case ToolOp.gifToMp4:
        commands.addAll([
          '-y -i "$input" -movflags +faststart -pix_fmt yuv420p -c:v libx264 -crf 20 "$output"',
          '-y -i "$input" -movflags +faststart -pix_fmt yuv420p -c:v mpeg4 -q:v 4 "$output"',
        ]);
      case ToolOp.convert:
        commands.addAll([
          '-y -i "$input" -c copy -movflags +faststart "$output"',
          '-y -i "$input" -c:v libx264 -preset veryfast -crf 22 -c:a aac -b:a 160k "$output"',
        ]);
    }

    for (final command in commands) {
      final success = await runFfmpegExclusive(() async {
        final session = await FFmpegKit.execute(command);
        final code = await session.getReturnCode();
        return ReturnCode.isSuccess(code);
      });
      if (success) {
        final file = File(output);
        if (await file.exists() && await file.length() > 0) {
          return ToolResult.success(output);
        }
      }
      final failed = File(output);
      if (await failed.exists()) {
        try {
          await failed.delete();
        } catch (_) {}
      }
    }
    return const ToolResult.failure('Conversion failed on this device.');
  }

  /// Reads duration in milliseconds with ffprobe-style output.
  Future<int> probeDurationMs(String path) async {
    return runFfmpegExclusive(() async {
      try {
        final session = await FFmpegKit.execute('-i "$path"');
        final logs = await session.getOutput();
        if (logs == null) return 0;
        final match = RegExp(
          r'Duration:\s*(\d+):(\d+):(\d+)\.(\d+)',
        ).firstMatch(logs);
        if (match == null) return 0;
        final h = int.parse(match.group(1)!);
        final m = int.parse(match.group(2)!);
        final s = int.parse(match.group(3)!);
        return ((h * 3600 + m * 60 + s) * 1000);
      } catch (_) {
        return 0;
      }
    });
  }
}

import 'dart:io';

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;

String formatBytes(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 || unit == 0 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[unit]}';
}

String formatDuration(int ms) {
  if (ms <= 0) return '';
  final d = Duration(milliseconds: ms);
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60);
  if (h > 0)
    return '${h}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  return '${m}:${s.toString().padLeft(2, '0')}';
}

String formatDate(int ms) =>
    DateFormat.yMMMd().add_Hm().format(DateTime.fromMillisecondsSinceEpoch(ms));

String sanitizeFileName(String input, {int max = 80}) {
  var name = input.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').trim();
  name = name.replaceAll(RegExp(r'\s+'), ' ');
  if (name.isEmpty) name = 'redv';
  if (name.length > max) name = name.substring(0, max).trim();
  return name;
}

final Set<String> _reservedPaths = <String>{};

bool _pathTaken(String path, bool Function(String path)? isTaken) =>
    _reservedPaths.contains(path) ||
    File(path).existsSync() ||
    (isTaken?.call(path) ?? false);

/// Returns a file path in [dir] that is not on disk and not already claimed
/// by an in-flight download.
String uniquePath(
  String dir,
  String base,
  String ext, {
  bool Function(String path)? isTaken,
}) {
  var candidate = p.join(dir, '$base$ext');
  var i = 2;
  while (_pathTaken(candidate, isTaken)) {
    candidate = p.join(dir, '$base ($i)$ext');
    i++;
  }
  return candidate;
}

/// Like [uniquePath], but also reserves the result until [releaseReservedPath]
/// is called. Parallel downloads with the same title must reserve their target
/// before awaiting the download, otherwise they all see the same free name and
/// overwrite each other's file (and the second database insert fails).
String reserveUniquePath(
  String dir,
  String base,
  String ext, {
  bool Function(String path)? isTaken,
}) {
  final candidate = uniquePath(dir, base, ext, isTaken: isTaken);
  _reservedPaths.add(candidate);
  return candidate;
}

void releaseReservedPath(String path) {
  _reservedPaths.remove(path);
}

String prettyUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return url;
  return '${uri.host}${uri.path}';
}

Future<void> ensureDir(String path) async {
  final dir = Directory(path);
  if (!await dir.exists()) await dir.create(recursive: true);
}

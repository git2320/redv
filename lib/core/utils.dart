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
  if (h > 0) return '${h}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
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

String uniquePath(String dir, String base, String ext) {
  var candidate = p.join(dir, '$base$ext');
  var i = 2;
  while (File(candidate).existsSync()) {
    candidate = p.join(dir, '$base ($i)$ext');
    i++;
  }
  return candidate;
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

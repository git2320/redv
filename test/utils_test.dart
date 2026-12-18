import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:redv/core/utils.dart';

void main() {
  test('reserveUniquePath avoids disk files and other reservations', () async {
    final dir = await Directory.systemTemp.createTemp('redv_paths_');
    addTearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });
    File(p.join(dir.path, 'Same.jpg')).writeAsStringSync('existing');

    final first = reserveUniquePath(dir.path, 'Same', '.jpg');
    expect(p.basename(first), 'Same (2).jpg');
    final second = reserveUniquePath(dir.path, 'Same', '.jpg');
    expect(p.basename(second), 'Same (3).jpg');

    // Plain uniquePath also respects reservations so imports/tools cannot
    // collide with an in-flight download.
    expect(p.basename(uniquePath(dir.path, 'Same', '.jpg')), 'Same (4).jpg');

    releaseReservedPath(first);
    expect(p.basename(uniquePath(dir.path, 'Same', '.jpg')), 'Same (2).jpg');
    releaseReservedPath(second);
  });

  test('reserveUniquePath skips paths already stored in the library', () async {
    final dir = await Directory.systemTemp.createTemp('redv_db_paths_');
    addTearDown(() async {
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });

    final reserved = reserveUniquePath(
      dir.path,
      'Taken',
      '.jpg',
      isTaken: (path) => p.basename(path) == 'Taken.jpg',
    );
    expect(p.basename(reserved), 'Taken (2).jpg');
    releaseReservedPath(reserved);
  });
}

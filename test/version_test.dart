import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:redv/core/config.dart';

void main() {
  test('pubspec, AppConfig and changelogs share the same version', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(
      r'^version:\s*([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)\s*$',
      multiLine: true,
    ).firstMatch(pubspec);
    expect(
      match,
      isNotNull,
      reason: 'pubspec.yaml must declare version: x.y.z+build',
    );
    final version = match!.group(1)!;
    final build = match.group(2)!;

    expect(
      AppConfig.version,
      version,
      reason:
          'Update AppConfig.version in lib/core/config.dart with pubspec.yaml',
    );

    final changelog = File('CHANGELOG.md').readAsStringSync();
    final topEntry = RegExp(
      r'^##\s+(\S+)',
      multiLine: true,
    ).firstMatch(changelog);
    expect(
      topEntry?.group(1),
      version,
      reason: 'Add a CHANGELOG.md section for $version',
    );

    final releaseNotes = File(
      'fastlane/metadata/android/en-US/changelogs/$build.txt',
    );
    expect(
      releaseNotes.existsSync(),
      isTrue,
      reason: 'Add fastlane release notes for build $build',
    );
    expect(releaseNotes.readAsStringSync().trim(), isNotEmpty);
  });
}

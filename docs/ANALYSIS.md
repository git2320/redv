# Analysis notes

These notes record what was learned from the supplied APK set
(`rev.apks`) and why the rebuild is a clean-room Flutter implementation rather
than a patch.

## Target

- Package: `com.devayo.revvid`, label **Revvid**, version 2.4.0 (versionCode 20400)
- Flutter app, AOT Dart, **not obfuscated**
- Dart VM **3.13.4** (stable, Sep 2026), arm64 split + 8 locale splits
- Firebase project `estate-3ae7b`; backend domain `revvid.devayotechnologies.com`
- OAuth redirect scheme `com.revvid`

## Tools used

- `apktool` 3.0.3 — decoded `AndroidManifest.xml` and resources
- `jadx` 1.5.7 — Java/Kotlin shell (thin: the app is Dart)
- `strings` on `libapp.so` / `libflutter.so` — identifiers, enum names, UI copy
- `blutter` (worawit/blutter) — attempted, blocked (see below)

## blutter result

The repository's latest commit at the time (August 2026) supports Dart up to
3.11. This build is Dart 3.13.4, which renamed the snapshot symbols:

| blutter expects | this build exports |
| --- | --- |
| `_kDartVmSnapshotData` | `_kDartSnapshotData` |
| `_kDartVmSnapshotInstructions` | `_kDartSnapshotText` |

`extract_dart_info.py` fails at the first lookup, and the C++ runtime would not
compile against 3.13 internals without porting. Since the app is not obfuscated,
the useful identifiers were recovered with `strings` instead.

## Recovered behaviour

Class and enum names visible in the snapshot include `BaseDownloader`,
`QueueItemState`, `ProPackageType`, `BackupPhase`, `VaultManager`, plus screen
copy for:

- Downloading Reddit posts, direct links, galleries, and `v.redd.it` video with
  separate DASH audio (muxed locally)
- A download queue with a free tier (1 concurrent) and Pro tier (3 concurrent)
- Library with collections, tags, search, trash
- Encrypted vault: PIN, decoy PIN, biometrics, break-in front-camera capture
- FFmpeg tools: MP3 extraction, GIF→MP4, convert, trim, compress
- Google Drive backup and auto-backup
- RevenueCat billing (Play + Amazon), themes, 8 languages
- Firebase Analytics/Crashlytics/Messaging/Remote Config

## Rebuild decisions

- AOT Dart cannot be decompiled back to maintainable source, and patching the
  original binary would not produce an Android Studio project. The app was
  therefore reimplemented from scratch in Flutter.
- No original code or artwork is used. The three empty-state SVGs are new,
  simple line drawings. Inter (SIL OFL) is bundled with its licence.
- Third-party services that require an account or client id (Reddit OAuth,
  RevenueCat, Google Drive, Firebase) are either optional via `--dart-define`
  or replaced with local equivalents, documented in the README.
- The public Reddit JSON endpoint the original relied on is being retired
  ("About the Reddit sunset"); the resolver handles refusal with a clear
  message and direct media links keep working.

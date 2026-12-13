# redv

<img src="docs/banner.png" alt="redv — Reddit and X media library for Android" width="100%">

[![Build](https://github.com/git2320/redv/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/git2320/redv/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/git2320/redv)](https://github.com/git2320/redv/releases/latest)
[![License: MIT](https://img.shields.io/github/license/git2320/redv)](LICENSE)
[![Platform: Android](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white)](#install)
[![Made with Flutter](https://img.shields.io/badge/Flutter-3.50-02569B?logo=flutter&logoColor=white)](https://flutter.dev)

**[Download the APK](https://github.com/git2320/redv/releases/latest)** ·
[Features](#features) · [Install](#install) · [Build](#build) ·
[Changelog](CHANGELOG.md) · [Privacy](PRIVACY.md)

**redv** is a free, open-source Reddit and X (Twitter) media library for Android.
Save videos, images and galleries from Reddit posts, X posts and direct media
links, organize them in a searchable library, protect private files in an
encrypted vault, and edit them with built-in FFmpeg tools.

There are no subscriptions, paywalls, ads or locked features. Everything is
available to everyone, and the full source is in this repository.

## Install

1. Open the [latest release](https://github.com/git2320/redv/releases/latest).
2. Download the APK for your phone:
   - `redv-arm64-v8a.apk` — most modern phones
   - `redv-armeabi-v7a.apk` — older 32-bit phones
   - `redv-x86_64.apk` — emulators and x86 tablets
3. Open the downloaded APK and allow installs from your browser or file manager
   when Android asks. Android 7.0 or newer is required.

The release also includes a `.aab` for store publishing and `SHA256SUMS.txt` so
you can verify the download.

## Features

### Capture and download

- Paste one link or a whole list of links; every URL is queued.
- Share a link to redv from any app, or open Reddit, X or media links directly.
- Resolve Reddit posts, galleries, `i.redd.it` images and `v.redd.it` videos.
- Resolve X posts into their original photos, highest-bitrate MP4s and GIFs.
- Download direct media: MP4, WebM, MOV, MKV, JPG, PNG, WebP, GIF, MP3, M4A,
  AAC and WAV.
- Mux Reddit DASH video and audio into a single MP4 with FFmpeg.
- Re-encode clips with problematic codecs or odd dimensions to H.264/yuv420p,
  avoiding green or blurred frames in the player.
- Generate thumbnails for videos and GIFs, and repair missing ones from older
  installs at startup.
- Three downloads run in parallel, with live progress, cancel and retry.
- Choose the highest available quality or the smallest file.

### Library

- Responsive grid with search, sort and type filters: All, Images, GIFs, Videos
  and Audio.
- Full-screen viewer: images, GIFs and videos fill the screen with no metadata.
  Swipe left/right to move through the current filtered list, pinch to zoom
  images, and tap once for minimal controls.
- Video controls include scrub-to-seek, double-tap left/right for 10 seconds
  back/forward, play/pause, mute, loop and 0.5×–2× speed.
- A **System video surface** setting uses a SurfaceView by default to avoid
  green/blurred frames on some Android skins; switch it off if needed.
- Collections and tags for organizing media.
- Multi-select actions: add to collection, tag, share, move to vault, trash.
- Detail screen with metadata and tools, reachable from the viewer's info button.
- Trash with restore and delete-forever.
- **Find duplicates** by file content, then select all extra copies at once and
  move them to Trash while keeping one copy of each file.
- Share, open with another app, or export files.

### Reddit account

- Connect your Reddit account through Reddit's own login page inside redv.
- Fetch every saved post and queue the media it contains, or use the
  **Auto-download saved media** switch for the newest saves only.
- Auto-download checks when redv opens, when it returns to the foreground and
  every 30 minutes while it is open. It is off until you turn it on and can be
  turned off at any time.
- Galleries expand to all images, videos use the muxed fallback, and crossposts
  follow the parent post.
- Media already in the library, vault, trash or queue is skipped, and a download
  never overwrites an existing file. Syncing again only adds what is new.
- The session cookie is encrypted on the device and used only to read your saved
  posts. redv never posts, votes or changes anything on your account.

### X (Twitter) account

- Connect X through X's own login page inside redv.
- Import every photo, GIF and video from your own media page, your likes or your
  bookmarks. redv scrolls the page inside a cookie-backed WebView, resolves each
  post through X's public embed data and queues the direct files.
- Photos are saved at original size, videos at the highest MP4 bitrate, and
  animated GIFs are kept as GIF media in the library.
- Posts already imported are remembered in an X import history and skipped next
  time, so running an import again only adds new media. Photos and videos are
  also matched by their direct file URL, so the same file is not saved again
  when it appears under another post, retweet or x.com/twitter.com link.
- The history lists every imported file with its author, type and live queue or
  download status. Failed items can be retried, and the post can be opened on X.
- The X session is encrypted on the device and used only to open the media
  pages you choose. redv never posts, likes or changes anything on your account.

### Vault

- AES-256-GCM encryption with a random key held in Keystore-backed storage.
- Files are sealed in 2 MB chunks, so large videos never have to fit in memory.
- PIN unlock, a decoy PIN that opens an empty vault, and biometric unlock.
- Move items in and out of the vault from the detail screen.
- Optional **Auto-vault new media**: every new image, GIF and video goes straight
  into the Vault as it downloads, with no manual selection. Audio is unaffected.

### Tools

- Extract audio as MP3.
- Compress video to a smaller file.
- Trim a clip to a start and end time.
- Convert GIF to MP4.
- Convert other video files to MP4.
- Results are added straight to the library.

### Backup and personalization

- Local zip backup of settings, metadata and media, with restore.
- Automatic local backups keep the newest three copies.
- System, light and dark themes.
- English and Hindi translations, with more locales selectable.

## Screens

- **Library** — grid, search, filters, collections and multi-select actions.
- **Queue** — live progress, cancel, retry and clear finished downloads.
- **Tools** — MP3 extraction, compression, trimming, GIF→MP4 and MP4 conversion.
- **Vault** — PIN pad, biometrics, decoy PIN and encrypted storage.
- **Settings** — appearance, language, download folder, Wi-Fi-only mode, quality,
  storage, trash, Reddit account and saved-post sync, X account and media import,
  backup and restore.

## Build

Builds run on GitHub Actions, so no local Android SDK is required.

- Workflow: `.github/workflows/build.yml`
- Flutter `3.50.1` (Dart 3.14), AGP `9.3.1`, Gradle `9.5.0`, Kotlin `2.4.20`
- `compileSdk` / `targetSdk` 36, `minSdk` 24
- Pushing to `main` builds and uploads the `redv-apk` and `redv-aab` artifacts
- Pushing a `v*` tag publishes a GitHub release with the APKs, the AAB and
  `SHA256SUMS.txt`

CI builds one APK per ABI with `--split-per-abi`:

| File | Device | Download size |
| --- | --- | --- |
| `redv-arm64-v8a.apk` | most modern phones | about 30 MB |
| `redv-armeabi-v7a.apk` | older 32-bit phones | about 41 MB |
| `redv-x86_64.apk` | emulators and x86 tablets | about 31 MB |
| `redv.aab` | Google Play upload bundle | about 114 MB |

There is no universal APK. Download only the file for your device: most phones
need `redv-arm64-v8a.apk`, older 32-bit phones need `redv-armeabi-v7a.apk`, and
emulators need `redv-x86_64.apk`. If you are unsure, install the arm64 build
first; Android will reject it if the ABI does not match. The CI artifact and
release also include `INSTALL.txt` with the same short guide.

Shipping one ABI per APK, compressing native libraries and using the FFmpeg Kit
**converter-gpl** package (x264, LAME and common converters) keeps each download
small without removing any tool.

The release keystore is committed so CI can sign without secrets:

| Field | Value |
| --- | --- |
| Keystore | `android/app/redv-release.jks` |
| Alias | `redv` |
| Store password | `redv123456` |
| Key password | `redv123456` |

> The keystore and passwords are for development and side-loading. Generate a new
> keystore and move the credentials to GitHub Secrets before publishing to
> Google Play. Anyone with repository access can read this key.

Local build with Flutter 3.50.1 and the Android SDK:

```bash
flutter pub get
flutter build apk --release --split-per-abi
# or
flutter build appbundle --release
```

## Configuration

Optional build-time defines:

```bash
flutter build apk --release --split-per-abi \
  --dart-define=REDDIT_CLIENT_ID=your_reddit_app_id
```

| Define | Used for | Without it |
| --- | --- | --- |
| `REDDIT_CLIENT_ID` | Reserved for an OAuth path | Use the in-app Reddit login instead |

No billing keys are needed: every feature is unlocked.

## Architecture

```
lib/
  app.dart                 MaterialApp, theme, locale
  main.dart                service wiring (Provider)
  core/                    config, theme, l10n, helpers
  data/                    SQLite, models, stores (media, queue, settings)
  reddit/                  link parsing, post/DASH resolution, account + saved sync
  services/                downloads, tools, vault, backup
  features/                library, details, queue, tools, vault, settings, Reddit
  ui/                      shell, shared widgets, add-link sheet, onboarding
```

- **Storage** — `sqflite` for media, collections and the queue; files live in the
  app-specific external directory (`.../files/redv`) by default.
- **Downloads** — `dio` with cancellation and throttled progress; `v.redd.it`
  DASH video and audio are muxed with FFmpeg (`-c copy`, with an x264 fallback).
- **Vault** — AES-256-GCM (`encrypt`) sealed in 2 MB chunks (`RVL2`) so large
  videos never load into memory; random key in Keystore-backed secure storage,
  PIN hashes in preferences, `local_auth` for biometrics.
- **Tools** — `ffmpeg_kit_flutter_new_converter_gpl` (x264, LAME, AAC and common
  converters), with encoder fallbacks so a missing encoder still produces output.
- **Reddit account** — Reddit's login page opens in a `webview_flutter` WebView;
  the session cookie is stored with `flutter_secure_storage` and used to page
  through `/saved.json`. Media URLs are extracted from each saved post and queued
  like any other link.

## Contributing

Bug reports and pull requests are welcome. Open an issue with your Android
version, the app build and the link or page that caused the problem. See
[CONTRIBUTING.md](CONTRIBUTING.md) for the short version of the workflow.

If redv is useful to you, **star the repository** — it helps other people find
the project.

## Privacy

No account is required, and there are no analytics or telemetry. If you connect
Reddit, the session cookie is encrypted on the device and used only to read your
saved posts. Network access otherwise happens only for the links you ask to
download. See [PRIVACY.md](PRIVACY.md).

## Legal

redv is not affiliated with Reddit. Download only media you have the right to
save, and respect the terms of the services you use. See [TERMS.md](TERMS.md).

## Licence

Application code: MIT. Bundled Inter font: SIL Open Font License 1.1
(`assets/fonts/OFL.txt`). The APK bundles FFmpeg Kit converter-gpl, which includes
GPL-licensed codecs (x264, x265); as a combined work the published binary is
distributed under GPL-3.0. FFmpeg and its libraries keep their own licences. The
full source is this repository.

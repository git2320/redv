# redv

<img src="docs/banner.png" alt="redv — Reddit and X media library for Android" width="100%">

[![Build](https://github.com/git2320/redv/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/git2320/redv/actions/workflows/build.yml)
[![Latest release](https://img.shields.io/github/v/release/git2320/redv)](https://github.com/git2320/redv/releases/latest)
[![License: MIT](https://img.shields.io/github/license/git2320/redv)](LICENSE)
[![Platform: Android](https://img.shields.io/badge/platform-Android-3DDC84?logo=android&logoColor=white)](#install)

**[Download APK](https://github.com/git2320/redv/releases/latest)** ·
[Website](https://git2320.github.io/redv/) · [Changelog](CHANGELOG.md) ·
[Privacy](PRIVACY.md) · [Contributing](CONTRIBUTING.md) · [Maintaining](MAINTAINING.md) ·
[Releasing](RELEASING.md) · [Distribution](DISTRIBUTION.md)

A free, open-source Reddit, X (Twitter) and Pinterest media library for Android. Save
photos, GIFs and videos, keep them in a searchable offline library, lock private
files in an encrypted vault and edit clips with built-in FFmpeg tools. No ads,
subscriptions or locked features.

## Features

- **Download** — paste links, share from any app, or import from Reddit, X and Pinterest.
  Galleries, DASH video+audio muxing, per-ABI builds, three parallel downloads,
  automatic retry with backoff, persistent download history and queue filters.
- **Browser** — a built-in browser that keeps your Reddit, X and Pinterest
  logins and opens any website, with up to 8 tabs, bookmarks, searchable
  history and an ad and pop-up blocker. Bundled yt-dlp finds the videos on the
  page; pick a quality and redv downloads it (merging separate audio and
  video, remuxing HLS) into the same library and queue.
- **X (Twitter)** — import your media page, likes or bookmarks. Original-size
  photos, highest-bitrate MP4s, GIFs kept as GIF. Posts are matched by tweet id
  and media URL, so re-imports never save the same file twice.
- **Pinterest** — connect your account and import every image and video from
  your saved pins, including private and secret boards. Open the board or pin in
  the import page, then tap Import, so Pinterest's ideas feed is never picked up.
  Original-size images, MP4 videos, HLS-only videos remuxed to MP4, parallel
  resolution, pin and media-URL dedupe.
- **Reddit** — in-app login, saved-post sync and optional auto-download.
- **Library** — search, sort, type filters, collections, tags, multi-select,
  full-screen viewer with scrub, 10-second skip and 0.5×–2× speed.
- **Vault** — AES-256-GCM in 2 MB chunks, PIN, decoy PIN, biometrics.
- **Tools** — MP3 extraction, compression, trimming, GIF→MP4, MP4 conversion.
- **Housekeeping** — find duplicates by content, select all extras at once and
  move them to Trash; zip backup and restore.

## Install

Download the APK for your phone from the
[latest release](https://github.com/git2320/redv/releases/latest):

| File | Device |
| --- | --- |
| `redv-arm64-v8a.apk` | most modern phones |
| `redv-armeabi-v7a.apk` | older 32-bit phones |
| `redv-x86_64.apk` | emulators and x86 tablets |

There is no universal APK. Android 7.0 or newer is required. Verify downloads
with `SHA256SUMS.txt`.

**Updates without a store:** add `https://github.com/git2320/redv` in
[Obtainium](https://github.com/ImranR98/Obtainium) and new releases show up
automatically. redv is not on Google Play; see [DISTRIBUTION.md](DISTRIBUTION.md)
for the free channels it is submitted to.

> **Upgrading from 1.8.0 or older?** Releases from 1.8.1 use a new signing key.
> Uninstall the old build once, then install the new APK. Later updates install
> normally over 1.8.1.

## Build

Everything is built by GitHub Actions; no local Android SDK is needed.

```bash
flutter pub get
flutter build apk --release --split-per-abi
```

- Flutter 3.50.1, AGP 9.5.3, Gradle 9.9.4, Kotlin 2.5.0, `minSdk` 24
- `.github/workflows/build.yml` runs analyze, tests and the builds
- Every build uploads signed per-ABI APK artifacts; pushing a `v*` tag
  publishes a release with the three APKs and checksums
- Release signing uses the `KEYSTORE_BASE64`, `KEYSTORE_PASSWORD`, `KEY_ALIAS`
  and `KEY_PASSWORD` repository secrets, so no key lives in the repository.
  Local builds may instead use an untracked `android/key.properties`.

## Project

```
lib/
  core/        config, theme, l10n, helpers
  data/        SQLite, models, stores (media, queue, settings)
  reddit/      link parsing, post/DASH resolution, account + saved sync
  x/           link parsing, X login, media import and history
  pinterest/   pin parsing, Pinterest login, saved-pin import and history
  services/    downloads, tools, vault, backup
  browser/     in-app browser, page media scanner, yt-dlp formats
  features/    library, details, queue, tools, vault, settings
  ui/          shell, shared widgets, add-link sheet, onboarding
```

Maintained by [Git2320](https://github.com/git2320) · Surat, Gujarat, India.

Contributors: [costaOSS](https://github.com/costaOSS).

## Legal

redv is not affiliated with Reddit or X. Download only media you have the right
to save. Code is MIT; the APK bundles FFmpeg Kit converter-gpl and the
youtubedl-android/yt-dlp runtime, so the published binary is distributed under
GPL-3.0. See [TERMS.md](TERMS.md) and [LICENSE](LICENSE).

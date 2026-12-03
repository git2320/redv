# redv

A from-scratch Flutter reimplementation of a Reddit media library app — rebuilt as
**redv** (`com.redv`) for Android.

Save video, images and galleries from Reddit links and direct media URLs, keep
them in a searchable library with collections and tags, hide private files in an
encrypted vault, and convert them with built-in FFmpeg tools. Everything stays
on the device unless you export it yourself.

> redv is an independent project. It is not affiliated with Reddit, and it does
> not ship any code or assets from the original app.

## Status

The app builds and runs; the core flows are implemented end to end. Features
that need third-party credentials are scaffolded behind explicit switches (see
[Configuration](#configuration)) and listed under [Known gaps](#known-gaps).

| Area | State |
| --- | --- |
| Link capture (paste / share sheet / FAB) | Working |
| Direct media URLs (mp4, webm, jpg, png, gif, mp3…) | Working |
| Reddit post resolution (gallery, `i.redd.it`, `v.redd.it`) | Working while Reddit serves the public JSON; graceful error when it refuses |
| DASH video + audio download and mux | Working |
| Download queue, progress, cancel, retry | Working |
| Free: 1 parallel download · Pro: 3 | Working |
| Library grid, search, sort, filters | Working |
| Collections and tags | Working |
| Trash with restore / delete forever | Working |
| Detail screen with video player and metadata | Working |
| Share / open with | Working |
| Tools: MP3, compress, trim, GIF→MP4, convert | Working (FFmpeg Kit) |
| Vault: AES-256-GCM, PIN, decoy PIN, biometrics | Working |
| Vault: break-in photo capture | Toggle only — no camera capture yet |
| Backup: local zip of settings + media, restore | Working |
| Backup: Google Drive | Not implemented (no OAuth client) |
| Pro entitlement | Local unlock for test builds; RevenueCat call site ready |
| Themes (system/light/dark) | Working |
| Languages | English + Hindi translated; bn/gu/kn/mr/ta/te selectable with English fallback |
| Signed release APK + AAB | Built by GitHub Actions |

## Screens

- **Library** — responsive grid, search, type filters, collections, multi-select
  actions (collection, tags, share, vault, trash).
- **Queue** — live progress, per-item cancel/retry, clear finished.
- **Tools** — pick any file and run MP3 extraction, compression, trimming,
  GIF→MP4 or MP4 conversion; results land in the library.
- **Vault** — PIN pad, biometric unlock, decoy PIN that opens an empty vault,
  encrypted storage in the app's private directory.
- **Settings** — theme, language, download folder, Wi-Fi-only, quality,
  storage, trash, backup/restore, Pro, legal.

## Build

Builds run on GitHub Actions only — no local Android SDK is required.

- Workflow: `.github/workflows/build.yml`
- Flutter `3.50.1` (Dart 3.14), AGP `9.3.1`, Gradle `9.5.0`, Kotlin `2.4.20`
- `compileSdk`/`targetSdk` 36, `minSdk` 24
- Push to `main` builds and uploads `redv-apk` / `redv-aab` artifacts
- Push a `v*` tag publishes a GitHub release with APK, AAB and `SHA256SUMS.txt`

The release keystore is committed to the repository so CI can sign without
secrets:

| Field | Value |
| --- | --- |
| Keystore | `android/app/redv-release.jks` |
| Alias | `redv` |
| Store password | `redv123456` |
| Key password | `redv123456` |

> This keystore and its passwords are for development and side-loading only.
> Generate a new keystore and move the credentials to GitHub Secrets before
> publishing to Google Play. Anyone with repository access can read this key.

Local build (if you install Flutter 3.50.1 + Android SDK yourself):

```bash
flutter pub get
flutter build apk --release
# or
flutter build appbundle --release
```

## Configuration

Optional integrations are compiled in through `--dart-define`:

```bash
flutter build apk --release \
  --dart-define=REDDIT_CLIENT_ID=your_reddit_app_id \
  --dart-define=REVENUECAT_KEY=goog_your_key \
  --dart-define=DRIVE_CLIENT_ID=your_google_oauth_client_id
```

| Define | Used for | Without it |
| --- | --- | --- |
| `REDDIT_CLIENT_ID` | Reddit OAuth for post resolution | Public JSON is used; direct media links still work |
| `REVENUECAT_KEY` | Play/Amazon billing via RevenueCat | Paywall offers a local test unlock |
| `DRIVE_CLIENT_ID` | Google Drive backup | Local zip backup only |

## Architecture

```
lib/
  app.dart                 MaterialApp, theme, locale
  main.dart                service wiring (Provider)
  core/                    config, theme, l10n, helpers
  data/                    SQLite, models, stores (media, queue, settings)
  reddit/                  link parsing, post/DASH resolution
  services/                downloads, tools, vault, backup, pro
  features/                library, details, queue, tools, vault, settings, paywall
  ui/                      shell, shared widgets, add-link sheet, onboarding
```

- **Storage** — `sqflite` for media/collections/queue; files in the app-specific
  external directory (`.../files/redv`) by default.
- **Downloads** — `dio` with cancellation, progress throttled to the UI;
  `v.redd.it` DASH video and audio are muxed with FFmpeg (`-c copy`, with an
  x264 fallback).
- **Vault** — AES-256-GCM (`encrypt`), random key in Keystore-backed secure
  storage, PIN hashes in preferences, `local_auth` for biometrics.
- **Tools** — `ffmpeg_kit_flutter_new`, with encoder fallbacks so a build
  without GPL encoders still produces output.

## Known gaps

These are deliberate, documented limits of this build:

1. **Reddit OAuth is not wired.** The resolver uses the public post JSON; when
   Reddit refuses (403/429) the app explains the situation instead of failing
   silently. Adding a client id enables an OAuth path but still needs a
   registered app with Reddit.
2. **RevenueCat billing is not connected.** Without `REVENUECAT_KEY`, the
   paywall flips a local entitlement so Pro behaviour can be tested. No real
   purchase happens.
3. **Google Drive backup is not implemented.** Backup writes a zip you choose
   the destination for; restore imports it. Drive needs an OAuth client and a
   consent flow.
4. **Break-in capture does not take a photo.** The setting is stored and shown,
   but camera capture is not implemented.
5. **Translations.** English is complete; Hindi covers navigation, library,
   vault and settings headings. The other six locales appear in the picker and
   fall back to English.
6. **No background download service.** Downloads continue while the app is
   alive; Android may stop them when the process is killed.

## Privacy

No account, no analytics, no telemetry. Network access happens only for the
links you ask to download. See [PRIVACY.md](PRIVACY.md).

## Legal

redv is not affiliated with Reddit or with the authors of any app it was
inspired by. Download only media you have the right to save, and respect the
terms of the services you use. See [TERMS.md](TERMS.md).

## Licence

Application code: MIT. Bundled Inter font: SIL Open Font License 1.1
(`assets/fonts/OFL.txt`). FFmpeg is provided by FFmpeg Kit under its own
licence; check the encoder set of the build you ship.

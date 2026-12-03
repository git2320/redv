# Privacy policy — redv

_Last updated: 3 December 2026_

redv is a local media library. It has no account system, no analytics SDK and no
telemetry. This document explains what is stored and when data leaves the
device.

## What redv stores on your device

- **Media files** you download or import, in the download folder you choose
  (by default the app's private external directory).
- **Library database** (`redv.db`): titles, source links, collections, tags,
  sizes, timestamps and file paths.
- **Settings** (`SharedPreferences`): theme, language, download folder, quality,
  Wi-Fi-only, backup preference, Pro state.
- **Vault**: encrypted blobs (AES-256-GCM). The key is generated on first run and
  stored in Android Keystore-backed secure storage. PINs are stored only as
  salted SHA-256 hashes. Decrypted playback copies live in the app cache and are
  removed when you lock the vault or clear the cache.
- **Backups**: only where you choose to write them. They contain your settings,
  a manifest and the media files in your library.

Uninstalling redv removes the app's private data, including the vault key — and
therefore the vault contents. Keep backups if you need them.

## Network access

redv contacts the internet only to resolve and download links you provide:

- Reddit (`reddit.com`, `redd.it`, `v.redd.it`, `i.redd.it`) for post metadata,
  DASH manifests and media.
- The host of any direct media link you paste.

Requests carry a generic app user agent. No usage data is sent anywhere.

If you configure optional integrations at build time:

- **Reddit OAuth** sends an authorization request to Reddit.
- **RevenueCat** would process purchase receipts and an anonymous app user id.
- **Google Drive** would upload backups to your own Drive account.

This repository's default build has none of these configured.

## Permissions

| Permission | Why |
| --- | --- |
| Internet / network state | Downloading and Wi-Fi-only checks |
| Notifications | Download completion (Android 13+) |
| Read media (images/video/audio) | Picking files for tools and import |
| Camera | Reserved for the break-in capture feature; not used yet |
| Biometric | Unlocking the vault |

## Children

redv is not directed at children and collects no personal data.

## Changes

Updates to this policy will be committed to this repository.

## Contact

Open an issue at <https://github.com/git2320/redv/issues>.

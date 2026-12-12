# Privacy policy — redv

_Last updated: 12 December 2026_

redv is a local media library. It has no account system of its own, no
analytics SDK and no telemetry. This document explains what is stored and when data leaves the
device.

## What redv stores on your device

- **Media files** you download or import, in the download folder you choose
  (by default the app's private external directory).
- **Library database** (`redv.db`): titles, source links, collections, tags,
  sizes, timestamps and file paths. It also keeps an optional X import history
  so posts you already imported are not scanned again.
- **Settings** (`SharedPreferences`): theme, language, download folder, quality,
  Wi-Fi-only and backup preference.
- **Vault**: encrypted blobs (AES-256-GCM). The key is generated on first run and
  stored in Android Keystore-backed secure storage. PINs are stored only as
  salted SHA-256 hashes. Decrypted playback copies live in the app cache and are
  removed when you lock the vault or clear the cache.
- **Backups**: only where you choose to write them. They contain your settings,
  a manifest and the media files in your library.
- **Reddit session (optional)**: if you connect Reddit, the session cookie from
  the in-app login is stored with Android Keystore-backed encryption. It is
  used only to read your saved posts. Disconnecting deletes it.
- **X session (optional)**: if you connect X (Twitter), the session cookie from
  the in-app login is stored with Android Keystore-backed encryption. It is used
  only to open your own media page, your likes or your bookmarks when you ask
  redv to import them. Disconnecting deletes it.

Uninstalling redv removes the app's private data, including the vault key — and
therefore the vault contents. Keep backups if you need them.

## Network access

redv contacts the internet only to resolve and download links you provide:

- Reddit (`reddit.com`, `redd.it`, `v.redd.it`, `i.redd.it`) for post metadata,
  DASH manifests, media and — when you connect an account — your saved-post
  list and username. If **Auto-download saved media** is on (it is off by
  default), redv reads the newest saved posts when the app opens and every
  30 minutes while it is open.
- X (`x.com`, `twitter.com`, `cdn.syndication.twimg.com`, `pbs.twimg.com` and
  `video.twimg.com`) only when you connect X or paste an X link. The saved X
  session is used to open the media, likes or bookmarks page you choose. Post
  details and direct media URLs are read through X's public embed endpoint.
  **redv never imports anything from X automatically.**
- The host of any direct media link you paste.

redv cannot read cookies from Chrome or another browser. Connecting Reddit or X
opens that service's own login page inside redv, and only that session is used.

Reddit and X requests use a mobile browser user agent so the services serve the
same pages and JSON they serve to a browser. No usage data is sent anywhere.

If you configure the optional Reddit OAuth client id at build time, redv sends
an authorization request to Reddit. The default build uses the in-app login
instead. There is no billing SDK, no subscription and no purchase data.

## Permissions

| Permission | Why |
| --- | --- |
| Internet / network state | Downloading and Wi-Fi-only checks |
| Notifications | Download completion (Android 13+) |
| Read media (images/video/audio) | Picking files for tools and import |
| Camera | Optional break-in capture |
| WebView | Reddit and X login when you choose to connect an account |
| Biometric | Unlocking the vault |

## Children

redv is not directed at children and collects no personal data.

## Changes

Updates to this policy will be committed to this repository.

## Contact

Open an issue at <https://github.com/git2320/redv/issues>.

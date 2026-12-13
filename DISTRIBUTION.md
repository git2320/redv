# Where redv is published

redv is free to distribute. There is no paid store, no developer fee and no
account needed to publish. These are the channels that cost nothing.

## 1. GitHub Releases — primary

Every `v*` tag makes CI build and sign three APKs and attach them to a release.
This is the download link used everywhere else.

- Releases: https://github.com/git2320/redv/releases
- Each release ships `SHA256SUMS.txt` so users can verify the file.

## 2. Obtainium — automatic updates, no store

Users install [Obtainium](https://github.com/ImranR98/Obtainium), tap **Add app**
and paste `https://github.com/git2320/redv`. Obtainium watches the releases and
offers each new APK. Nothing to maintain on our side; it works today, and it is
the quickest way for someone to get update notifications without a store.

## 3. IzzyOnDroid — free F-Droid-style repo (recommended)

[IzzyOnDroid](https://apt.izzysoft.de/fdroid/) is a free, independent F-Droid
compatible repository. It accepts apps distributed as APKs from GitHub releases,
so the bundled FFmpeg binaries are not a problem.

To be listed:

1. Make sure the newest release has the APKs attached and is **not** a draft.
2. Open an inclusion request at https://codeberg.org/IzzyOnDroid/repodata/issues
   using the *App inclusion* template and paste
   `https://github.com/git2320/redv`.
3. Answer their checks: licence (MIT source, GPL-3.0 binary), no ads, no
   tracking, what data the app accesses.

It usually takes a few days to a couple of weeks. They re-check the app and
fetch new versions from GitHub automatically.

## 4. F-Droid main repository — possible, but blocked by binaries

F-Droid builds every app from source on their own build servers. It does **not**
accept prebuilt native libraries. redv currently ships FFmpeg Kit
(`ffmpeg_kit_flutter_new_converter_gpl`) as prebuilt `.so` files from Maven, so
the app cannot go into the main F-Droid repository as it stands.

Two honest options:

- **Keep the tools and stay out of main F-Droid.** Use IzzyOnDroid instead,
  which has the same client experience.
- **Drop the prebuilt FFmpeg and build it from source in the F-Droid recipe.**
  This needs an `ffmpeg-kit` srclib and a custom build, and the resulting APK is
  large; it would also remove the MP3/compress/trim tools unless they are
  rebuilt. Not worth it unless main-repo listing becomes the priority.

If you still want to ask, open a *Request For Packaging* issue at
https://gitlab.com/fdroid/rfp with the repository link. The discussion will
confirm the binary issue.

## 5. Other free listings

| Site | Cost | Notes |
| --- | --- | --- |
| GitHub Releases | free | already used; the real source of truth |
| IzzyOnDroid | free | F-Droid compatible, APK based |
| APKPure | free | upload APK, no fee; slower review |
| Uptodown | free | submit the app and a download link |
| APKMirror | free | accepts only established apps; not a first step |
| Google Play | **$25 once** | not used; the AAB build was removed |

Do not upload to sites that wrap the APK in their own installer or inject ads.
The signature is public, so users can always check that a file matches
`SHA256SUMS.txt` in the release.

## What CI already prepares

- `fastlane/metadata/android/en-US/` — title, short and full description,
  changelog, 512×512 icon and 1024×500 feature graphic. F-Droid and
  IzzyOnDroid both read this folder, and storefronts that use the Fastlane
  layout pick it up for free.
- `docs/` — the Pages site at https://git2320.github.io/redv/, usable as the
  app's website on any listing.

## Signing identity

Storefronts and users can confirm they have a genuine build by comparing the
signing certificate SHA-256 fingerprint with:

```
0C:17:73:75:29:4B:07:A9:11:60:2C:CC:CF:40:48:18:62:74:31:D9:7D:26:31:71:EC:44:CB:CC:9F:B4:42:1B
```

The `Verify signature` step of every CI build prints the same value, so it can be
checked against any release.

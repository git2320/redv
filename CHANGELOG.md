# Changelog

## 1.8.1

- Release builds are now signed with a private key stored in GitHub Secrets. The
  keystore and its password are no longer in the repository, so nobody can build
  an APK that Android treats as an official redv update.
- Because the signing key changed, uninstall 1.8.0 or older once before
  installing 1.8.1. Later updates install normally over 1.8.1.
- Compact README; removed signing credentials from the documentation.
- Drop the `.aab` build and release asset. redv is distributed as APKs through
  GitHub Releases, Obtainium and free F-Droid-compatible repositories instead of
  Google Play. Added Fastlane metadata for those listings.

## 1.8.0

### X (Twitter)

- Connect an X account through X's own login page; the session cookie is stored
  with Keystore-backed secure storage.
- Import photos, GIFs and videos from your own media page, likes or bookmarks.
- Save photos at original size, videos at the highest MP4 bitrate and animated
  GIFs as GIF media.
- Keep an X import history with live queue status, retry, open-on-X and clear.
- Deduplicate by tweet id and direct media URL, so the same file is not saved
  again when it appears under another post, retweet or x.com/twitter.com link.

### Duplicate finder

- Select all duplicate copies at once and move them to Trash while keeping one
  copy of each file. Individual groups can also be selected or cleared.

### Downloads

- Stop queueing links that are already saved or active.
- Skip media already in the library during multi-image downloads.
- Accept X and Twitter links in the add-link sheet and Android share intents.

## 1.7.0

- Reddit account login, saved-post sync and automatic saved-media downloads.
- Media library with collections, tags, search and type filters.
- Full-screen image, GIF and video viewer with playback controls.
- Encrypted vault with PIN, decoy PIN and biometrics.
- FFmpeg tools: MP3 extraction, compression, trimming, GIF→MP4 and MP4 conversion.
- Local zip backup and restore.

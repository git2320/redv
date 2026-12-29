# Changelog

## 1.14.0

### Queue and downloads

- Added persistent **Download history** with done, failed, canceled and
  unavailable entries, plus retry, remove and clear-all controls.
- Queue now has **All / Active / Finished** filters so finished items can be
  hidden while managing active downloads.
- Temporary network failures retry automatically with exponential backoff and
  `Retry-After` support; after the retry limit, failed items remain available
  for manual retry.
- Download errors now explain common problems in plain language instead of
  showing raw `yt-dlp` output.

### Saved Reddit sync

- Saved-post sync reports now include **unavailable** posts (removed or deleted
  posts and galleries with no downloadable media), separate from skipped posts.
  The unavailable count is saved with background sync status.

### Accessibility and translations

- Raised the smallest text sizes, kept touch targets at least 48×48, and added
  screen-reader labels for Library and Vault items plus missing tooltips.
- Completed app translations for **Hindi, Bengali, Gujarati, Kannada, Marathi,
  Tamil and Telugu**, with tests ensuring every supported language covers all
  strings.

### Maintenance

- Updated Android Gradle Plugin, Kotlin, Gradle wrapper, Flutter lints and
  bundled pub dependencies.
- CI now uploads signed per-ABI APK artifacts for every build, so test builds
  can be installed before a release is tagged.

## 1.13.5

### Reddit saved posts

- Dead or unavailable external video/GIF pages (for example deleted RedGIFs or
  Gfycat links whose provider is gone) now fall back to the Reddit-hosted
  animated preview or DASH/HLS copy saved with the post, instead of staying
  failed. Live external pages still download through yt-dlp first.
- Reddit preview fallbacks are carried inside the queued yt-dlp link, including
  copies from crosspost parents. Older failed entries are requeued in place
  with the repaired link so a repaired download does not leave a duplicate
  failure behind.

## 1.13.4

### Reddit saved posts

- Saved Reddit videos and GIFs are no longer queued as still preview images.
  Reddit-hosted videos without media metadata still queue their video page, and
  gallery `RedditVideo` / `AnimatedImage` metadata now keeps DASH/HLS or GIF
  sources instead of falling back to preview JPGs.
- External video and GIF pages (YouTube, RedGIFs, Giphy, Imgur, Streamable,
  etc.) saved on Reddit are queued for the bundled yt-dlp resolver instead of
  downloading the Reddit thumbnail image.
- Imgur `.gifv` links now download the direct `.mp4` file rather than the HTML
  player, and GIF previews recover the original `i.redd.it` GIF when needed.
- GIFs resolved through yt-dlp keep the GIF media kind; article link previews
  are no longer downloaded as images.

## 1.13.3

### Reddit saved posts

- Automatic saved-post sync now catches up older saved pages over later
  checks, instead of re-reading only the newest pages forever. **Fetch all
  saved posts** still scans the whole account immediately.
- Saved posts are re-checked even after their first sync, so media that failed
  or was canceled (for example a dropped connection) is queued again instead
  of being skipped permanently.
- Reddit videos saved from `/saved` now prefer the DASH manifest, or HLS when
  DASH is missing, so the audio track is downloaded and muxed instead of
  saving a silent `fallback_url` video.
- Crossposted galleries now take every image from the parent post rather than
  only the child's preview image, and gallery metadata without `is_gallery`
  or with only preview sizes is handled too.
- Reddit media URLs are matched by their stable media id/path, ignoring
  rotating signature queries, so clearing the queue does not re-download the
  same saved item.
- Disconnecting an account now also clears its saved-post seen list and
  backfill cursor.

### Memory diagnostics

- The memory baseline follows the first three minutes of launch warm-up, so a
  pause/resume sample right after opening the app is not reported as a
  possible leak while the UI and initial images are still settling.

## 1.13.2

### Download reliability

- Fixed parallel downloads with the same title (for example many Reddit
  images called “Ava Addams”) all choosing the same target filename. Files
  overwrote each other and later items failed with `UNIQUE constraint failed:
  media.path`; target paths are now reserved before downloading and checked
  against the library database as well as disk.
- Reddit `preview.redd.it` image links that return 404 are retried once against
  the original `i.redd.it` file name, which rescues queued gallery images whose
  signed preview URL expired.
- Queue errors now explain HTTP 403 / 404 / 410 / 429 responses instead of
  only saying “Download failed”, and diagnostic download errors are capped to
  one short line.

### Memory and diagnostics

- FFmpeg/FFprobe commands now run one at a time and FFmpegKit session history
  is cleared after each operation, so completed thumbnail, trim and HLS
  sessions cannot pile up in native memory.
- Android memory-pressure signals and a new **Clear image cache & sample**
  button on **Memory & performance** drop Flutter's decoded-image cache.
- Hundreds of “download finished” memory samples collapse into one delayed
  sample, so the debug log keeps more history before rotation.
- The debug log now records the app version on startup.

## 1.13.1

### Diagnostics and memory

- Fixed the debug log being corrupted when many downloads failed at once:
  writes are now serialised and old-log trimming stops at a line break, so
  shared diagnostics no longer contain chopped lines.
- Download failures are logged on one line instead of repeating multi-line
  Dio errors, and DNS failures / timeouts now show a clear connection message
  in the queue instead of the generic “Download failed”.
- The memory monitor now ignores samples taken during downloads and for 20
  seconds afterwards, so temporary download/thumbnail allocations no longer
  trigger a false “possible leak” warning. Leak checks only count quiet idle
  samples.
- Memory samples and the Memory & performance screen now also show the
  Flutter image cache size.
- FFmpeg thumbnail extraction is queued one at a time, and the Library grid
  no longer decodes a full animated GIF as a fallback thumbnail, reducing
  memory peaks after downloading GIFs.


## 1.13.0

### Library

- The Library now has **All, Video, Reddit, X and Pinterest** tabs. The
  source tabs only show downloads from that site, while Video shows downloaded
  videos from every source. Images, GIFs and audio are still available from
  **Filters → Media type**, next to the subreddit, date, size, duration and
  resolution filters.

### Navigation

- The Android system Back button now behaves inside redv instead of closing
  the app straight away. From another bottom tab it returns to Library, and on
  the Library tab it asks for a second press before exiting. Subpages still
  close normally with Back.

### Performance and diagnostics

- Added a **Memory & performance** screen in Settings. It shows current Dart
  RSS, total process PSS (including WebViews), Java and native memory, system
  available memory and screen counts.
- A lightweight monitor logs a memory sample every minute (and around browser
  tab closes, downloads and Android memory-pressure signals) to the debug log,
  and flags possible leaks when RSS stays 80 MB above its baseline. The log is
  shared from the same screen for reporting.

## 1.12.0

### Browser

- **Tabs.** Open up to 8 tabs with the new tab button, switch between them
  from the tab sheet, and close them without losing the others. Each tab keeps
  its own page, history, desktop-site setting and media findings.
- **Bookmarks and history.** The star in the address bar saves or removes the
  current page. Bookmarks and recent history are listed on the start page and
  in **Bookmarks & history**, where they can be searched, reopened or deleted.
  History records SPA page changes (X, Reddit, YouTube) too, and repeated
  visits collapse into one row.
- **Ad and pop-up blocking** (on by default). Common ad containers are hidden,
  top-level navigations to ad networks are blocked and automatic pop-up
  windows are stopped. Switch it off in Settings → Browser or the overflow
  menu.
- **Direct media links.** Tapping a link that points straight at a video or
  audio file queues it with the page as its referer instead of opening a
  blank WebView page.
- The overflow menu now offers New tab, Tabs, Bookmarks, History, Share link,
  Clear browsing data and the ad-block toggle, and **Clear browsing data**
  wipes history, cache and local storage while keeping your Reddit, X and
  Pinterest logins.

## 1.11.0

### Browser

- New **Browser** tab that surfs any website inside redv and shares the
  Reddit, X and Pinterest sessions you already connected, so those sites open
  signed in. There is a start page with quick links, a desktop-site toggle and
  the usual back, forward and reload controls.
- Every page is scanned for media (videos, audio, images) in the page itself,
  its JSON-LD metadata and its network requests. Anything found is listed in a
  **Videos** sheet and can be saved to the library directly.
- yt-dlp is built into the app, so video pages are read properly instead of
  hoping for a plain MP4 link. The sheet lists every available rendition with
  its size, including streams that keep video and audio separate: redv
  downloads both and merges them with FFmpeg. HLS-only pages are remuxed to
  MP4 the same way Pinterest video pins already were.
- The probe runs automatically on YouTube, X, Reddit, Pinterest, TikTok,
  Instagram and similar pages (switchable in Settings), and can be run by hand
  from the browser bar or the overflow menu.
- Browser downloads keep the page they came from as their source, send the
  right `Referer` and session cookies to hotlink-protected CDNs, and reuse the
  existing queue, progress, cancel, thumbnail and deduplication paths.
- Session cookies are exported to yt-dlp for the current site only, so
  logged-in pages resolve privately.
- The overflow menu also offers **Update yt-dlp engine** for when a site
  changes and extraction starts failing.

## 1.10.6

### Pinterest

- Video pins that Pinterest only serves as HLS playlists (`.m3u8`) now
  download properly. redv reads the playlist, picks the highest-resolution
  rendition plus its audio track and remuxes both into a plain MP4 with FFmpeg,
  so the result plays in every gallery app.
- More pin layouts are understood: videos grouped under `videoDataV2` and
  videos inside story pins are now found, and pins with several renditions
  keep preferring a direct MP4 over an HLS stream before falling back to the
  largest file.
- The finished MP4 is validated (ISO-BMFF header and size) before it reaches
  the library, so a truncated conversion is reported as a failure instead of
  being saved as a broken video.
- Cancelling a queued HLS video now stops the running FFmpeg conversion
  immediately.
- Pasting a bare Pinterest pin id (for example `123456789012345678`) into
  **Add link** now works like pasting the pin URL.

## 1.10.5

### Pinterest

- Added a one-tap **Download all saved pins** button on the Pinterest account
  screen. It opens the import page, starts walking every saved board by itself
  and downloads all pins, including private and secret boards, with the same
  deduplication as before.
- Pin resolution is much faster on large and older boards: six pins resolve
  in parallel over HTTP and three private pins can resolve through the import
  WebView at once, with a single combined probe every 120 ms instead of
  serialised per-pin polling. An expired session now stops after the first
  login redirect instead of retrying other pin addresses.
- The import debug log now records how many saved boards were found, how many
  pins each board contributed and how long each pin took to resolve.

## 1.10.4

### Pinterest

- The WebView fallback now also reloads the pin page itself with the live
  session when Pinterest's page and JSON endpoints disagree, and stops waiting
  as soon as all three answers arrive.

## 1.10.3

### Pinterest

- Added **Download all saved pins**: redv walks every board in your saved tab,
  collects all of its pins and queues them in one go, so you no longer have to
  open and import boards one by one.
- Pins whose HTML page carries no pin data are now resolved through the logged-in
  import WebView itself, using Pinterest's own pin endpoints. This covers the
  secret and private pins that still failed to resolve.
- Resolved media files are queued directly, so the download worker no longer
  needs a second Pinterest request that could fail later for a private pin.
- Pinterest failures now write the status and page details to the debug log
  (Settings → Share debug log) so any remaining failing pin can be traced.

## 1.10.2

### Pinterest

- Pin pages are read from the data Pinterest renders into the page itself (its
  `__PWS_INITIAL_PROPS__` state and the streamed pin result), not only from the
  JSON-LD preview block. Pinterest has stopped including that block on many
  pins, especially secret-board and video pins, which is why those pins could
  open in the page but still fail to import.
- Secret-board pins resolve from the same page state with your saved session.
- Video pins use the highest-quality MP4 from the pin's `videoList`, with its
  poster, dimensions and duration. HEVC, HLS and related pins' videos are
  skipped.
- Carousel pins keep every slide, and related pins embedded in the same page
  state are no longer imported by mistake.

## 1.10.1

### Pinterest

- The import no longer scans Pinterest's default saved tab, which can show an
  ideas feed. Import stays disabled there until you open a private board or pin,
  and then only that page's pins are read. Recommendation pins are no longer
  queued by accident.
- Secret-board pins are found from their `/<user>/<board>/<pin-id>/` links, not
  only from `/pin/<id>/` cards.
- redv remembers the board you imported and reopens it next time, so the saved
  tab's ideas feed is skipped. The bookmark button in the import bar returns to
  the saved tab.
- Private pins are fetched from the exact board link they were saved under,
  with the live session attached, and fall back to `/pin/<id>/` when that link
  is gone.
- A single pin page imports only that pin, not the related pins below it.
- Pins that failed once are no longer marked as seen, so the next import retries
  them. The update also clears the old failure markers left by 1.10.0.
- Images whose `originals` file is missing now fall back to the largest
  available CDN size instead of failing.

### Settings

- Every row now uses the same tinted icon shape and one icon family, so switches
  and navigation rows line up.

## 1.10.0

### Pinterest

- Private and secret board pins now download. The import reads the live session
  from the Pinterest WebView before resolving, so pin pages use the same fresh
  cookie as the saved-pins page.
- Pins linked as `/<user>/<board>/<pin-id>/` are recognised as well as
  `/pin/<pin-id>/` links.
- Resolution is much faster: every pin is fetched once, cached for the session,
  and up to four pins resolve at the same time. The download queue no longer
  fetches the same pin page a second time.
- A session that expired during the import now asks you to reconnect Pinterest
  instead of reporting the pin as missing.

### Downloads

- The queue processes four downloads at once, and a pin with several photos
  downloads up to three of them in parallel.

## 1.9.0

### Pinterest

- Connect a Pinterest account through Pinterest's own login page; the session
  cookie is stored with Keystore-backed secure storage.
- Import every image and video from your saved-pins page. The import scrolls the
  page in a private WebView and stops before the recommendation feed.
- Save images at original size and video pins as the highest-resolution MP4.
- Keep a Pinterest import history with live queue status, retry, open and clear.
- Deduplicate by pin id and direct media URL. Pins saved to several boards, and
  pins that reuse the same image, are only downloaded once.
- Accept Pinterest pin links and pinimg files in the add-link sheet and share
  intents, alongside Reddit and X links.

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

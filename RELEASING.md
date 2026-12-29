# Releasing redv

Releases are built and signed by GitHub Actions. A release is ready only after
CI passes and the archive installs over the previous release on a phone.

## 1. Prepare the version

On a branch from `main`:

1. Pick a semver version `X.Y.Z` and a new build number `NN`.
2. Update all four version locations:
   - `pubspec.yaml` → `version: X.Y.Z+NN`
   - `lib/core/config.dart` → `AppConfig.version = 'X.Y.Z'`
   - `CHANGELOG.md` → new top entry `## X.Y.Z`
   - `fastlane/metadata/android/en-US/changelogs/NN.txt` → short release notes
3. Review `README.md` and the website if features or installation steps
   changed.
4. Run the version consistency test:

   ```bash
   flutter test test/version_test.dart
   ```

The test fails if the pubspec, `AppConfig.version`, changelog and fastlane
release notes disagree. Never reuse a build number that was already published
with the release keystore.

## 2. Open and validate the pull request

1. Open a PR with a summary of user-visible changes and test notes.
2. Wait for **Quick check** (formatting, analyze, test) and **Build signed
   APK** to pass.
3. Merge the PR into `main` once checks are green. Do not merge a release with
   failing checks.

## 3. Tag the release

```bash
git checkout main
git pull --ff-only
git tag vX.Y.Z
git push origin vX.Y.Z
```

Pushing the `v*` tag starts the **Build** workflow. On tags it runs analyze and
tests before building, verifies the APK signature, and publishes a GitHub
release when the build succeeds.

The release must contain all five assets:

- `redv-arm64-v8a.apk`
- `redv-armeabi-v7a.apk`
- `redv-x86_64.apk`
- `SHA256SUMS.txt`
- `INSTALL.txt`

Check the workflow log for the signature verification line and confirm the
release is public, not a draft. Pre-release tags containing `-` (for example
`v1.14.0-beta.1`) are published as pre-releases.

If a tag build fails before publishing, fix the problem on a PR and delete only
the unpublished tag, then push it again. Once a release is public, do not move
or reuse its tag or build number; publish a new patch release instead.

## 4. Smoke test before tagging

Install the arm64 APK from CI or the previous release on a real phone and check
the areas touched by the release:

- Reddit saved post with a photo, a video (with audio) and a GIF; a dead
  external video page should fall back to the Reddit preview when available.
- X media import and one download.
- Pinterest board/pin import and one download.
- Browser: sign in to a site, probe a page with yt-dlp and download a video.
- Queue: cancel, retry one failed item and **Retry all failed**.
- Library: search, type/source filters, trash and restore.
- Vault: unlock with PIN/biometric, lock, and move a file in and out.
- Tools: one convert/trim operation.
- Backup: create a zip backup and restore it on a clean library or test device.
- Settings: theme, language, diagnostic export and the **Storage used**
  breakdown.
- Background saved sync: enable it, open **Keep background sync reliable** and
  set redv to unrestricted battery. After a periodic check runs, reopen Settings
  and confirm **Last background check** shows the latest result.
- Storage cleanup: clear thumbnails, the debug log and temporary cache, then
  delete local backups after confirming. Check that library, trash and vault
  media are still intact.
- Install over the previous release without uninstalling first.

### Device-only checks

These checks need a real phone or emulator and cannot be covered by CI. Run
the relevant ones before tagging a release that changes that area:

- Background saved sync runs while redv is closed (WorkManager) and records
  its result. Test at least one OEM battery-optimization setup, such as
  Samsung or Xiaomi, where background restrictions are easy to trigger.
- Low-memory device or a 2 GB emulator: open Library, Queue, Browser and Vault,
  check **Memory & performance**, and confirm there are no crashes or OOM
  restarts.
- Fresh install, update install over the previous release, and backup/restore
  between two devices.

Record the phone/emulator model and Android version with the release PR or
release notes so a later regression can be compared like for like.

## 5. After publishing

- Install from the GitHub release or Obtainium once to confirm end-to-end.
- Read the generated release notes and correct any missing highlights.
- Confirm the size and SHA-256 values of the three APKs.
- Tell users what changed, especially if a fix requires re-importing or retrying
  queue items.
- Keep `fastlane/metadata/android/en-US/changelogs/` updated for store
  listings and the next release.
- Remove the merged release branch (automatic for new PRs).

## Signing and secrets

The workflow reads these repository secrets:

- `KEYSTORE_BASE64`
- `KEYSTORE_PASSWORD`
- `KEY_ALIAS`
- `KEY_PASSWORD`

Keep an offline backup of the release keystore and passwords. Losing the
keystore means future APKs cannot update an installed copy; users would have to
uninstall first. Never commit the keystore, `android/key.properties` or any
password/token to the repository or an issue.

# Maintaining redv

redv is maintained in small, tested changes. `main` should always be green,
and every user-visible change should arrive through a pull request that passes
Quick check (formatting, `flutter analyze`, `flutter test`) and the signed APK
build.

## Daily (10–15 minutes)

- Check GitHub notifications and new issues.
- Confirm the latest CI run on `main` is green.
- If a download failed, read the diagnostic log from **Settings → Share
  diagnostics** and reproduce it with the exact link or screen.
- Fix one small thing or improve one test, error message or doc when there is a
  clear task. A useful commit every few days is better than forcing a commit
  every day.

## Weekly (about an hour)

- Triage open issues with the existing labels (`bug`, `enhancement`,
  `question`, `good first issue`, `help wanted`, `needs info` if added later).
- Pick one to three focused fixes or features. Branch from `main`, keep one
  topic per pull request, add a test for behaviour changes, and let CI run.
- Install the arm64 APK on a real phone and run the smoke checks in
  [RELEASING.md](RELEASING.md#smoke-test-before-tagging) when a change touches
  downloads, imports, the browser, Vault or backups.
- Review Dependabot pull requests. Merge grouped minor/patch updates after CI is
  green; handle major updates one at a time.
- Delete merged feature branches. The repository setting
  **Automatically delete head branches** is enabled, but old branches can still
  be pruned from the GitHub Branches page.

## Monthly (two to four hours)

- Update Flutter, Gradle, Android Gradle Plugin and package dependencies on a
  separate branch and verify a full signed build.
- Check GitHub security advisories and dependency alerts.
- Verify the release signing secrets still work by running a tag or build
  workflow, and confirm the offline keystore backup is current.
- Test restore from an in-app backup, Vault unlock with PIN and biometrics, and
  an install over the previous release.
- Refresh the README, website and store descriptions when features or limits
  changed.
- Keep `fastlane/metadata/android/en-US/changelogs/` in sync with releases.

## Commits and pull requests

- Branch names: `fix/...`, `feat/...`, `chore/...`, `docs/...`, `test/...`.
- Commit messages use a clear type and imperative summary, for example
  `fix(downloads): explain failures and stop retrying gone media`.
- Keep one logical change per commit. Separate formatting or refactoring from
  behaviour changes when possible.
- Before pushing, run:

  ```bash
  flutter pub get
  dart format lib test
  flutter analyze --no-fatal-infos --no-fatal-warnings
  flutter test
  ```

  CI runs the same checks and enforces `dart format --output=none
  --set-exit-if-changed lib test`.
- Do not commit keystores, `android/key.properties`, cookies, private media or
  diagnostic logs. Security problems should go through the private advisory
  link in [CONTRIBUTING.md](CONTRIBUTING.md#security).

## CI layout

- `.github/workflows/check.yml` — Quick check: formatting, analyzer and tests.
- `.github/workflows/build.yml` — signed per-ABI APK build; publishes assets on
  `v*` tags.
- `.github/dependabot.yml` — weekly pub, Gradle and GitHub Actions updates.
- `.github/ISSUE_TEMPLATE/` — bug report and feature request forms.

The project is built and signed through GitHub Actions only. No Android SDK or
keystore is required on a contributor's machine.

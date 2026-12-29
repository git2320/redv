# Contributing to redv

Thanks for taking a look at redv. Small, focused changes are easiest to review.

## Report a bug

Open an [issue](https://github.com/git2320/redv/issues) with:

- What you expected and what happened.
- The exact link or page that caused it (Reddit post, X post, shared text).
- Android version, phone model and the redv version from Settings.
- If a download failed, the status shown in the Queue or X import history.

Remove anything private from screenshots before posting.

## Suggest a feature

Open an issue describing the problem first, not only the solution. For example:
"Downloads of gallery posts stop after the second image" is easier to act on
than "add a retry button".

## Pull requests

- Keep each pull request to one topic.
- Match the existing structure, naming and widget style.
- Run `dart format lib test` on the files you changed.
- Add or update tests under `test/` when behaviour changes.
- CI enforces formatting with `dart format --output=none --set-exit-if-changed lib test`, then runs `flutter analyze` and `flutter test` on every pull request.
- Builds run on GitHub Actions; you do not need a local Android SDK.
- Maintainers: see [MAINTAINING.md](MAINTAINING.md) and
  [RELEASING.md](RELEASING.md).

There is no CLA. By contributing you agree that your code is released under the
repository licence (MIT for source code, with the FFmpeg/APK notes in
[README.md](README.md#licence)).

## Security

Please do not open a public issue for a security problem. Send a private report
through GitHub's [security advisory form](https://github.com/git2320/redv/security/advisories/new).

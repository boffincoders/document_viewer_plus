# Contributing to Document Viewer Plus

Thanks for helping improve `document_viewer_plus`.

## Development setup

```bash
git clone https://github.com/boffincoders/document_viewer_plus.git
cd document_viewer_plus
./scripts/setup.sh
```

You need the Flutter SDK (stable channel). The minimum supported version is
listed in `pubspec.yaml`.

## Before opening a pull request

Run the same checks as CI:

```bash
./scripts/ci.sh
```

Useful subsets:

```bash
./scripts/ci.sh --test       # format, analyze and tests
./scripts/ci.sh --coverage   # tests with coverage report
./scripts/ci.sh --build      # build the example app
./scripts/ci.sh --devices    # integration tests on iOS Simulator + Android emulator
./scripts/ci.sh --help
```

To see what a change does to speed, memory or app size:

```bash
./scripts/benchmark.sh -d DEVICE   # on a phone, in profile mode
./scripts/measure_size.sh          # an empty app against one with the viewer
```

Add `--only .pdf` for one kind of file. The iOS Simulator has no profile mode
and needs `--debug`; compare such numbers only with each other.

On Windows, run the scripts from Git Bash or WSL, or run the underlying
commands directly: `dart format --set-exit-if-changed .`, `flutter analyze`,
`flutter test` and `dart pub publish --dry-run`.

## Guidelines

- Keep the public API small and documented. Every public member needs a doc
  comment with an example where useful.
- Add or update tests with every behavior change, and run
  `./scripts/test_devices.sh` so the example's integration tests pass on both
  an iOS Simulator and an Android emulator. Test documents live in
  `test/fixtures/` and `example/assets/documents/`; regenerate them with
  `python3 scripts/generate_fixtures.py` (needs `qpdf` for the encrypted
  sample).
- Never commit private or confidential documents as fixtures.
- Update `README.md`, `CHANGELOG.md` and the example app when behavior
  changes.
- Use [Conventional Commits](https://www.conventionalcommits.org/), for
  example `feat: add page jump to DocumentController` or `fix: release the
  PDF when the viewer is disposed`.
- Do not add runtime dependencies without discussing it in an issue first.

## Reporting bugs and requesting features

Use the issue templates. For bugs, include the Flutter version
(`flutter --version`), the platform and a minimal reproduction.

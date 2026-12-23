#!/usr/bin/env bash
# Tells the CI workflow which kinds of files a change touches.
set -euo pipefail

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" || $# -gt 2 ]]; then
  cat <<'USAGE'
Usage: ./scripts/ci_changes.sh [BASE [HEAD]]

Compares BASE with HEAD (default: HEAD) and prints, as name=true or false:

  app      Anything but documentation, the website and the package version.
  android  The Android project, the dependencies or the CI setup.
  apple    The iOS or macOS project, the dependencies or the CI setup.

Without a BASE that exists, everything is true, so that nothing is left out.
USAGE
  exit 0
fi

cd "$(dirname "$0")/.."
base="${1:-}"
head="${2:-HEAD}"
app=false
android=false
apple=false

if [[ -z "$base" ]] || ! git rev-parse --quiet --verify "$base^{commit}" >/dev/null; then
  app=true
  android=true
  apple=true
else
  files="$(git diff --name-only --no-renames "$base" "$head")"
  while IFS= read -r file; do
    case "$file" in
      '') ;;
      pubspec.yaml)
        # A release changes only the version line.
        lines="$(git diff --unified=0 "$base" "$head" -- pubspec.yaml \
          | awk '/^(---|\+\+\+) / { next } /^[-+]/ && !/^[-+]version: /')"
        if [[ -n "$lines" ]]; then
          app=true
          android=true
          apple=true
        fi
        ;;
      example/pubspec.yaml | .github/workflows/ci.yml | scripts/ci_changes.sh | scripts/ci.sh | scripts/setup.sh | scripts/lib/*)
        app=true
        android=true
        apple=true
        ;;
      example/android/*)
        app=true
        android=true
        ;;
      example/ios/* | example/macos/*)
        app=true
        apple=true
        ;;
      example/assets/*) app=true ;;
      website/* | screenshots/* | .github/* | *.md | LICENSE) ;;
      *) app=true ;;
    esac
  done <<<"$files"
fi

printf 'app=%s\nandroid=%s\napple=%s\n' "$app" "$android" "$apple"

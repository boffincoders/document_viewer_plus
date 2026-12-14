#!/usr/bin/env bash
# Local CI runner. GitHub Actions calls the same scripts, so a green local run
# means a green remote run (barring platform differences).
source "$(dirname "$0")/lib/common.sh"

usage() {
  cat <<USAGE
Usage: ./scripts/ci.sh [options]

With no options, runs the standard checks:
  setup, format, analyze, unit and widget tests, coverage, package validation.

Options:
  --all          Standard checks plus the example's integration tests on an
                 iOS Simulator and an Android emulator (macOS only).
  --test         Format, analyze and unit/widget tests only.
  --coverage     Tests with coverage and the minimum coverage gate.
  --devices      Example integration tests on an iOS Simulator and Android
                 emulator (and any connected phones).
  --build        Build the example app (Android debug APK, web JS and
                 WebAssembly, and iOS without code signing on macOS).
  --package      Package metadata, 160/160 pub points with the WASM-ready
                 tag, and a publish dry run.
  --no-setup     Skip toolchain checks and dependency installation.
  -h, --help     Show this help.

Options can be combined, for example: ./scripts/ci.sh --test --build
USAGE
}

S="$REPO_ROOT/scripts"
setup=true
selected=()
for arg in "$@"; do
  case "$arg" in
    --all) selected+=(format analyze coverage package devices) ;;
    --test) selected+=(format analyze test) ;;
    --coverage) selected+=(coverage) ;;
    --devices) selected+=(devices) ;;
    --build) selected+=(build) ;;
    --package) selected+=(package) ;;
    --no-setup) setup=false ;;
    -h|--help) usage; exit 0 ;;
    *) usage; fail "Unknown option: $arg" ;;
  esac
done
if [[ ${#selected[@]} -eq 0 ]]; then
  selected=(format analyze coverage package)
fi

has() { local item; for item in "${selected[@]}"; do [[ "$item" == "$1" ]] && return 0; done; return 1; }

started=$(date +%s)
$setup && "$S/setup.sh"
has format && "$S/format.sh"
has analyze && "$S/analyze.sh"
if has coverage; then
  "$S/coverage.sh"
elif has test; then
  "$S/test.sh"
fi
if has devices; then
  if [[ "$(uname -s)" == "Darwin" ]]; then
    "$S/test_devices.sh"
  else
    warn "Skipping simulator/emulator tests: the iOS Simulator needs macOS"
  fi
fi
has package && "$S/validate_package.sh"
if has build; then
  step "Building the example app"
  (cd "$EXAMPLE_DIR" && run flutter build apk --debug)
  (cd "$EXAMPLE_DIR" && run flutter build web)
  (cd "$EXAMPLE_DIR" && run flutter build web --wasm)
  if [[ "$(uname -s)" == "Darwin" ]]; then
    (cd "$EXAMPLE_DIR" && run flutter build ios --debug --no-codesign)
  fi
  ok "Example builds"
fi

printf '\n%sAll selected checks passed in %ss.%s\n' "$C_GREEN$C_BOLD" "$(( $(date +%s) - started ))" "$C_RESET"

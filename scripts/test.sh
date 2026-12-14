#!/usr/bin/env bash
# Runs unit and widget tests and, optionally, the device integration tests.
source "$(dirname "$0")/lib/common.sh"

usage() {
  cat <<USAGE
Usage: ./scripts/test.sh [options]

  --devices       Also run the example's integration tests on an iOS
                  Simulator and an Android emulator (see test_devices.sh).
  -h, --help      Show this help.
USAGE
}

devices=false
for arg in "$@"; do
  case "$arg" in
    --devices) devices=true ;;
    -h|--help) usage; exit 0 ;;
    *) fail "Unknown option: $arg" ;;
  esac
done

step "Running unit and widget tests"
run flutter test
ok "Unit and widget tests passed"
"$REPO_ROOT/scripts/test_web.sh"

if $devices; then
  "$REPO_ROOT/scripts/test_devices.sh"
fi

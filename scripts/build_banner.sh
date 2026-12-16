#!/usr/bin/env bash
# Renders website/assets/banner/banner.html to screenshots/banner.png, the
# image at the top of the README. Needs Google Chrome and a network
# connection for the fonts.
source "$(dirname "$0")/lib/common.sh"

CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[[ -x "$CHROME" ]] || fail "Google Chrome not found; set CHROME to its path"

profile="$(mktemp -d)"
trap 'rm -rf "$profile"' EXIT

step "Rendering the README banner"
"$CHROME" --headless=new --user-data-dir="$profile" --hide-scrollbars \
  --default-background-color=00000000 --force-device-scale-factor=2 \
  --window-size=1200,340 --virtual-time-budget=8000 \
  --screenshot="$REPO_ROOT/screenshots/banner.png" \
  "file://$REPO_ROOT/website/assets/banner/banner.html" >/dev/null 2>&1
ok "screenshots/banner.png"

#!/usr/bin/env bash
# Runs the browser-only tests in test/web/ in Chrome, compiled to JavaScript
# and to WebAssembly. Skips with a warning when Chrome is not available.
source "$(dirname "$0")/lib/common.sh"

if ! flutter devices --machine 2>/dev/null | grep -q '"id": *"chrome"'; then
  warn "Skipping browser tests: Chrome is not available"
  exit 0
fi
step "Running browser tests (JavaScript)"
run flutter test --platform chrome test/web
step "Running browser tests (WebAssembly)"
run flutter test --platform chrome --wasm test/web
ok "Browser tests passed"

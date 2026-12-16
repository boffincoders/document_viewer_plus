#!/usr/bin/env bash
# Runs the test suite with coverage and enforces a minimum line coverage.
source "$(dirname "$0")/lib/common.sh"

MIN_COVERAGE="${MIN_COVERAGE:-90}"

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  echo "Usage: MIN_COVERAGE=90 ./scripts/coverage.sh"
  echo "Writes coverage/lcov.info and coverage/badge.json, and fails below MIN_COVERAGE percent (default 90)."
  exit 0
fi

step "Running tests with coverage"
run flutter test --coverage
"$REPO_ROOT/scripts/test_web.sh"

step "Checking coverage of lib/"
summary="$(awk -F'[:,]' '
  /^SF:/ { inlib = ($2 ~ /lib\//) }
  /^DA:/ && inlib { total++; if ($3 > 0) hit++ }
  END { if (total == 0) { print "0 0 0" } else { printf "%d %d %.1f\n", hit, total, hit * 100 / total } }
' coverage/lcov.info)"
read -r hit total percent <<<"$summary"
info "Covered $hit of $total lines ($percent%)"
# The README's coverage badge reads this from the website (shields.io endpoint).
color="$(awk -v p="$percent" 'BEGIN { print (p + 0 >= 90 ? "brightgreen" : p + 0 >= 75 ? "yellow" : "red") }')"
printf '{"schemaVersion":1,"label":"coverage","message":"%s%%","color":"%s"}\n' \
  "$percent" "$color" > coverage/badge.json
awk -v p="$percent" -v m="$MIN_COVERAGE" 'BEGIN { exit !(p + 0 >= m + 0) }' \
  || fail "Coverage $percent% is below the required $MIN_COVERAGE%"
ok "Coverage $percent% meets the $MIN_COVERAGE% minimum"

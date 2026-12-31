#!/usr/bin/env bash
# Measures the viewer on one device with example/benchmark.
source "$(dirname "$0")/lib/common.sh"

usage() {
  cat <<'USAGE'
Usage: ./scripts/benchmark.sh -d DEVICE [--only TEXT] [--minutes N] [--debug]

Builds example/benchmark in profile mode, runs it on DEVICE (see `flutter
devices`) and prints what it measured: opening, scrolling, search, thumbnails
and memory for files of several sizes, which it makes on the device. The
lines are kept in build/benchmark/DEVICE.jsonl.

  --only TEXT   Only the files whose name contains TEXT, such as "xlsx".
  --minutes N   Stop the app after N minutes (default 25); building is extra.
  --debug       Run in debug mode, for the iOS Simulator, which has no profile
                mode. Compare such numbers only with each other.

The app stays installed. Use a phone: a simulator says nothing about speed.
USAGE
}

device=""
only=""
minutes=25
mode=--profile
while [[ $# -gt 0 ]]; do
  case "$1" in
    -d) device="${2:-}"; shift 2 ;;
    --only) only="${2:-}"; shift 2 ;;
    --minutes) minutes="${2:-}"; shift 2 ;;
    --debug) mode=--debug; shift ;;
    -h | --help) usage; exit 0 ;;
    *) usage; fail "Unknown option: $1" ;;
  esac
done
[[ -n "$device" ]] || { usage; fail "No device given"; }
[[ "$minutes" =~ ^[0-9]+$ ]] || fail "--minutes needs a number"

require flutter python3

out="$REPO_ROOT/build/benchmark"
mkdir -p "$out"
log="$out/$device.log"
results="$out/$device.jsonl"
: >"$log"

step "Benchmark of $(package_name) $(package_version) on $device"
# `flutter run` keeps the app installed, and quits when it reads "q".
# `flutter drive` would uninstall it.
input="$(mktemp -u "${TMPDIR:-/tmp}/document_viewer_plus_benchmark.XXXXXX")"
mkfifo "$input"
exec 3<>"$input"
rm -f "$input"
cd "$EXAMPLE_DIR"
flutter run "$mode" -d "$device" -t benchmark/benchmark.dart \
  --dart-define="ONLY=$only" <&3 >"$log" 2>&1 &
run=$!

shown=0
show_new() {
  local lines
  lines="$(grep -c 'BENCH {' "$log" || true)"
  if ((lines > shown)); then
    grep -o 'BENCH {.*}' "$log" | tail -n +"$((shown + 1))" | sed 's/^BENCH /    /'
    shown=$lines
  fi
}

# Asks the app to quit. A key is lost while `flutter run` is not listening, so
# this asks more than once, and then interrupts it.
quit_app() {
  local try
  for try in 1 2 3 4 5; do
    echo q >&3
    sleep 2
    kill -0 "$run" 2>/dev/null || return 0
  done
  kill -INT "$run" 2>/dev/null || true
}

end=0
state=running
while [[ "$state" == running ]]; do
  sleep 2
  show_new
  # The time counts from the first line: an install is never interrupted.
  ((shown == 0 || end > 0)) || end=$((SECONDS + minutes * 60))
  if grep -q 'BENCH_DONE' "$log"; then
    state=done
  elif ! kill -0 "$run" 2>/dev/null; then
    state=stopped
  elif ((end > 0 && SECONDS > end)); then
    state=late
  fi
done
[[ "$state" == stopped ]] || quit_app
wait "$run" || true
exec 3>&-

grep -o 'BENCH {.*}' "$log" | sed 's/^BENCH //' >"$results" || true
case "$state" in
  stopped) tail -n 20 "$log" >&2; fail "The app stopped before the end" ;;
  late) fail "Not finished after $minutes minutes; see $log" ;;
esac
ok "Results in ${results#"$REPO_ROOT"/}"

#!/usr/bin/env bash
# Measures how much the package adds to the size of an app.
source "$(dirname "$0")/lib/common.sh"

usage() {
  cat <<'USAGE'
Usage: ./scripts/measure_size.sh [--android] [--ios] [--web] [--keep]

Builds an empty Flutter app, and the same app with one DocumentViewer, in
release mode, and prints the size of both. Without a platform it measures all
of them. iOS needs macOS and is built without signing.

  Android  the APK of each ABI (what a phone downloads is close to this)
  iOS      Runner.app, and the sum of its files compressed one by one
  web      build/web without source maps, and its files compressed the same way

  --keep   Leaves the two apps in the temporary directory.
USAGE
}

want=()
keep=false
for arg in "$@"; do
  case "$arg" in
    --android | --ios | --web) want+=("${arg#--}") ;;
    --keep) keep=true ;;
    -h | --help) usage; exit 0 ;;
    *) usage; fail "Unknown option: $arg" ;;
  esac
done
[[ ${#want[@]} -gt 0 ]] || want=(android ios web)

require flutter python3

work="$(mktemp -d "${TMPDIR:-/tmp}/document_viewer_plus_size.XXXXXX")"
cleanup() { $keep || rm -rf "$work"; }
trap cleanup EXIT

# Creates the app $1; with "viewer" as $2 it shows a document.
create_app() {
  local app="$work/$1"
  flutter create --empty --platforms android,ios,web --project-name "$1" "$app" >/dev/null
  # The package needs iOS 15, so both apps get it.
  sed -i.bak 's/IPHONEOS_DEPLOYMENT_TARGET = [0-9.]*;/IPHONEOS_DEPLOYMENT_TARGET = 15.0;/' \
    "$app/ios/Runner.xcodeproj/project.pbxproj"
  # Android's lint 9.3.1 crashes on webview_flutter. It adds nothing to the APK.
  sed -i.bak 's/^    buildTypes {/    lint { checkReleaseBuilds = false }\
&/' "$app/android/app/build.gradle.kts"
  [[ "${2:-}" == viewer ]] || return 0
  (cd "$app" && flutter pub add "$(package_name):{\"path\":\"$REPO_ROOT\"}" >/dev/null)
  cat >"$app/lib/main.dart" <<'DART'
import 'package:document_viewer_plus/document_viewer_plus.dart';
import 'package:material_ui/material_ui.dart';

void main() => runApp(
  MaterialApp(
    home: Scaffold(
      body: DocumentViewer.network(
        uri: Uri.parse('https://example.com/report.pdf'),
        toolbar: const DocumentToolbarOptions(),
      ),
    ),
  ),
);
DART
}

# Builds the app $1 for the platform $2.
build_app() {
  local log="$work/$1-$2.log"
  local args=()
  case "$2" in
    android) args=(apk --release --split-per-abi) ;;
    ios) args=(ios --release --no-codesign) ;;
    web) args=(web --release) ;;
  esac
  info "$1: flutter build ${args[*]}"
  if ! (cd "$work/$1" && flutter build "${args[@]}") >"$log" 2>&1; then
    tail -n 30 "$log" >&2
    fail "Could not build $1 for $2"
  fi
}

step "Creating the two apps"
create_app app_empty
create_app app_viewer viewer
ok "Created in $work"

for platform in "${want[@]}"; do
  if [[ "$platform" == ios && "$(uname)" != Darwin ]]; then
    warn "iOS needs macOS; skipped"
    continue
  fi
  step "Building for $platform"
  build_app app_empty "$platform"
  build_app app_viewer "$platform"
done

step "Size with $(package_name) $(package_version)"
python3 - "$work" <<'PY'
import pathlib
import sys
import zlib

work = pathlib.Path(sys.argv[1])


def files(folder):
    return [
        path
        for path in folder.rglob("*")
        if path.is_file() and not path.is_symlink() and path.suffix != ".map"
    ]


def packed(folder):
    return sum(len(zlib.compress(path.read_bytes(), 6)) for path in files(folder))


def sizes(app):
    build = work / app / "build"
    found = {}
    for apk in sorted((build / "app/outputs/flutter-apk").glob("app-*-release.apk")):
        found["Android " + apk.name[4:-12]] = apk.stat().st_size
    for name, folder in (("iOS", build / "ios/iphoneos/Runner.app"), ("Web", build / "web")):
        if folder.is_dir():
            found[name] = sum(path.stat().st_size for path in files(folder))
            found[name + ", compressed"] = packed(folder)
    return found


empty, viewer = sizes("app_empty"), sizes("app_viewer")
print("| Build | Empty app | With the viewer | Added |")
print("| --- | ---: | ---: | ---: |")
for name, size in empty.items():
    other = viewer[name]
    row = [f"{value / 1e6:.1f} MB" for value in (size, other, other - size)]
    print(f"| {name} | " + " | ".join(row) + " |")
PY
$keep && info "Apps kept in $work"
exit 0

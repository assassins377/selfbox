#!/usr/bin/env bash
# Rename the app from the values in identity.env (repo root).
# Usage:  scripts/rename.sh
# Replaces the *current* names found in identity.env's comments? No:
# it records the previous names from the files themselves via a lock
# file `.identity.prev`, falling back to the original placeholders
# (selfbox / com.assassins377.selfbox).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# shellcheck disable=SC1091
source "$ROOT/identity.env"

need() { [[ -n "${!1:-}" ]] || { echo "identity.env: $1 is empty" >&2; exit 1; }; }
need APP_NAME
need DART_PACKAGE
need APPLICATION_ID
need GO_MODULE

if ! [[ "$DART_PACKAGE" =~ ^[a-z][a-z0-9_]*$ ]]; then
  echo "DART_PACKAGE must be a Dart identifier (lowercase, underscores): got $DART_PACKAGE" >&2
  exit 1
fi
if ! [[ "$APPLICATION_ID" =~ ^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$ ]]; then
  echo "APPLICATION_ID must look like com.example.app: got $APPLICATION_ID" >&2
  exit 1
fi

PREV="$ROOT/.identity.prev"
if [[ -f "$PREV" ]]; then
  # shellcheck disable=SC1090
  source "$PREV"
fi
OLD_APP_NAME="${OLD_APP_NAME:-selfbox}"
OLD_DART_PACKAGE="${OLD_DART_PACKAGE:-selfbox}"
OLD_APPLICATION_ID="${OLD_APPLICATION_ID:-com.assassins377.selfbox}"
OLD_GO_MODULE="${OLD_GO_MODULE:-github.com/assassins377/selfbox/server}"

if [[ "$APP_NAME" == "$OLD_APP_NAME" && "$DART_PACKAGE" == "$OLD_DART_PACKAGE" \
   && "$APPLICATION_ID" == "$OLD_APPLICATION_ID" && "$GO_MODULE" == "$OLD_GO_MODULE" ]]; then
  echo "identity.env already matches the tree; nothing to do."
  exit 0
fi

# Longest tokens first so com.assassins377.selfbox is replaced before selfbox.
replace() {
  local file="$1"
  [[ -f "$file" ]] || return 0
  python3 - "$file" "$OLD_GO_MODULE" "$GO_MODULE" "$OLD_APPLICATION_ID" "$APPLICATION_ID" \
           "$OLD_DART_PACKAGE" "$DART_PACKAGE" "$OLD_APP_NAME" "$APP_NAME" <<'PY'
import sys
path = sys.argv[1]
pairs = list(zip(sys.argv[2::2], sys.argv[3::2]))
# longest old token first
pairs.sort(key=lambda p: -len(p[0]))
text = open(path, encoding="utf-8").read()
new = text
for old, newv in pairs:
    if old and old != newv:
        new = new.replace(old, newv)
if new != text:
    open(path, "w", encoding="utf-8").write(new)
    print("  updated", path)
PY
}

echo "Renaming:"
echo "  $OLD_APP_NAME          -> $APP_NAME"
echo "  $OLD_DART_PACKAGE      -> $DART_PACKAGE"
echo "  $OLD_APPLICATION_ID    -> $APPLICATION_ID"
echo "  $OLD_GO_MODULE         -> $GO_MODULE"

# Files that mention the identity. Keep this list in sync when adding platforms.
files=(
  app/lib/app_identity.dart
  app/pubspec.yaml
  app/android/app/build.gradle.kts
  app/android/app/src/main/AndroidManifest.xml
  app/android/app/src/main/kotlin/com/assassins377/selfbox/MainActivity.kt
  app/linux/CMakeLists.txt
  app/linux/runner/my_application.cc
  app/windows/CMakeLists.txt
  app/windows/runner/main.cpp
  app/windows/runner/flutter_window.cpp
  app/windows/runner/win32_window.h
  app/windows/runner/Runner.rc
  server/go.mod
  README.md
  AGENTS.md
  CLAUDE.md
  docs/protocol.md
  docs/RUNBOOK.md
  docs/PLAN.md
  deploy/docker-compose.yml
  deploy/nginx-relay.conf
)
# Also every .go / .dart / test that imports the Go module or Dart package.
while IFS= read -r f; do files+=("$f"); done < <(
  find server -name '*.go' -o -name 'go.mod' -o -name 'Dockerfile'
  find app -name '*.dart' -o -name '*.kt' -o -name '*.xml' -o -name '*.yaml' -o -name '*.arb'
)

# Unique
mapfile -t files < <(printf '%s\n' "${files[@]}" | awk 'NF && !seen[$0]++')

for f in "${files[@]}"; do
  replace "$f"
done

# If the Android/Kotlin directory was named after the old applicationId, move it.
old_kt_dir="app/android/app/src/main/kotlin/$(echo "$OLD_APPLICATION_ID" | tr . /)"
new_kt_dir="app/android/app/src/main/kotlin/$(echo "$APPLICATION_ID" | tr . /)"
if [[ -d "$old_kt_dir" && "$old_kt_dir" != "$new_kt_dir" ]]; then
  mkdir -p "$(dirname "$new_kt_dir")"
  git mv "$old_kt_dir" "$new_kt_dir" 2>/dev/null || mv "$old_kt_dir" "$new_kt_dir"
  # prune empty parents
  find "app/android/app/src/main/kotlin" -type d -empty -delete || true
  echo "  moved $old_kt_dir -> $new_kt_dir"
fi

cat > "$PREV" <<EOP
OLD_APP_NAME=$APP_NAME
OLD_DART_PACKAGE=$DART_PACKAGE
OLD_APPLICATION_ID=$APPLICATION_ID
OLD_GO_MODULE=$GO_MODULE
EOP

echo "Done. Run:  (cd app && flutter pub get) && (cd server && go mod tidy)"
echo "Then search the tree for leftover old names."

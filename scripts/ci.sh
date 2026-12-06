#!/usr/bin/env bash
# Local / CI gate: go test/vet, flutter analyze/test (incl. relay integration
# test when server/bin/relayd exists), optional E2E=1 big-file e2e.
# Usage:  scripts/ci.sh   |   E2E=1 SIZE_MB=220 scripts/ci.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export GOPROXY="${GOPROXY:-https://proxy.golang.org,direct}"

echo "== go fmt / vet / test =="
cd "$ROOT/server"
unformatted="$(gofmt -l .)"
if [[ -n "$unformatted" ]]; then
  echo "gofmt needed:" >&2
  echo "$unformatted" >&2
  exit 1
fi
go vet ./...
go test ./...

echo "== build relayd for the Dart integration test =="
CGO_ENABLED=0 go build -o "$ROOT/server/bin/relayd" ./cmd/relayd

echo "== flutter analyze / test =="
cd "$ROOT/app"
dart format --output=none --set-exit-if-changed lib test integration_test
flutter analyze --no-fatal-infos
flutter test

if [[ "${E2E:-0}" == "1" ]]; then
  echo "== e2e relay (SIZE_MB=${SIZE_MB:-220}) =="
  "$ROOT/scripts/e2e_relay.sh"
fi

echo "ci.sh: all green"

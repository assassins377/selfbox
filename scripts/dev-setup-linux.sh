#!/usr/bin/env bash
# Check (and optionally install hints for) the selfbox Linux dev toolchain.
# Does not auto-install Flutter: put the official tarball or FVM in PATH first.
# Typical layout used on the build box: /home/box/sdk/{flutter,go,jdk17,android}
set -euo pipefail

ok=0
fail=0
warn() { printf '  WARN  %s\n' "$*"; }
pass() { printf '  OK    %s\n' "$*"; ok=$((ok+1)); }
need() { printf '  NEED  %s\n' "$*"; fail=$((fail+1)); }

echo "== selfbox dev-setup (Linux) =="
echo "PATH tools:"

if command -v flutter >/dev/null; then
  pass "flutter $(flutter --version 2>/dev/null | head -1)"
else
  need "flutter not in PATH. Install Flutter 3.50.2 stable (Dart 3.14.2):"
  echo "         https://docs.flutter.dev/install/linux"
fi
if command -v go >/dev/null; then
  pass "go $(go version | awk '{print $3}')"
else
  need "go not in PATH. Install Go 1.27.x from https://go.dev/dl/"
fi
if command -v java >/dev/null; then
  pass "java $(java -version 2>&1 | head -1)"
else
  need "JDK 17 not in PATH (JAVA_HOME). Temurin 17 is fine."
fi
if [[ -n "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}" ]]; then
  pass "ANDROID_HOME=${ANDROID_HOME:-$ANDROID_SDK_ROOT}"
else
  need "ANDROID_HOME / ANDROID_SDK_ROOT unset"
fi

echo "apt packages (clang cmake ninja pkg-config libgtk-3-dev libsecret-1-dev sqlite3 docker):"
for p in clang cmake ninja pkg-config; do
  if command -v "$p" >/dev/null || command -v "$p-config" >/dev/null; then
    pass "$p"
  else
    need "$p — sudo apt install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev libsecret-1-dev sqlite3"
    break
  fi
done
pkg-config --exists gtk+-3.0 2>/dev/null && pass "gtk+-3.0" || need "libgtk-3-dev"
command -v sqlite3 >/dev/null && pass "sqlite3" || warn "sqlite3 (optional, useful to inspect relay.sqlite)"
command -v docker >/dev/null && pass "docker $(docker --version 2>/dev/null | head -1)" || warn "docker (needed to run deploy/docker-compose.yml)"

echo
if [[ "$fail" -eq 0 ]]; then
  echo "All required tools look present ($ok ok)."
  command -v flutter >/dev/null && flutter doctor || true
  exit 0
fi
echo "$fail required check(s) failed, $ok ok. Fix the NEED lines and re-run."
exit 1

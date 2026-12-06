#!/usr/bin/env bash
# End-to-end P2 acceptance: two CLI devices exchange text and a big file via a
# local relayd, with an interrupted upload AND download resumed, SHA-256
# verified, and a grep proving the relay's storage holds no plaintext.
#
#   scripts/e2e_relay.sh            # SIZE_MB=220 by default
#   SIZE_MB=1024 scripts/e2e_relay.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SIZE_MB="${SIZE_MB:-220}"
PORT="${PORT:-18090}"
WORK="${WORK:-$(mktemp -d /tmp/mbx-e2e.XXXXXX)}"
URL="http://127.0.0.1:$PORT/mbx/v1"
mkdir -p "$WORK/bin" "$WORK/src"
say() { printf '\n== %s\n' "$*"; }
fail() { printf '\nE2E FAIL: %s\n' "$*" >&2; exit 1; }

say "build relayd + mbx CLI (work dir $WORK)"
RELAYD="${RELAYD:-$WORK/bin/relayd}"
MBX="${MBX:-$WORK/bin/mbx}"
[[ -x "$RELAYD" ]] || (cd "$ROOT/server" && CGO_ENABLED=0 go build -o "$RELAYD" ./cmd/relayd)
[[ -x "$MBX" ]] || (cd "$ROOT/app" && dart compile exe tool/mbx_cli.dart -o "$MBX" >/dev/null)

say "start relayd on 127.0.0.1:$PORT"
export RELAY_DATA_DIR="$WORK/relay"
RATE_AUTH_PER_IP_PER_MIN="${RATE_AUTH_PER_IP_PER_MIN:-20}" RELAY_LISTEN="127.0.0.1:$PORT" "$RELAYD" serve 2>"$WORK/relayd.log" &
RELAY_PID=$!
trap 'kill $RELAY_PID 2>/dev/null || true' EXIT
for _ in $(seq 50); do curl -fs "http://127.0.0.1:$PORT/healthz" >/dev/null && break; sleep 0.1; done
curl -fs "http://127.0.0.1:$PORT/healthz" >/dev/null || fail "relayd did not start"

A=(--home "$WORK/devA"); B=(--home "$WORK/devB")
BOOT="$("$RELAYD" bootstrap-token 2>/dev/null)"

say "pair: A init, A invite, B join"
"$MBX" "${A[@]}" init --relay "$URL" --bootstrap "$BOOT" --alias devA
LINK="$("$MBX" "${A[@]}" invite)"
"$MBX" "${B[@]}" join "$LINK" --alias devB
"$MBX" "${B[@]}" devices

say "text both ways"
SECRET_TEXT="sekret-e2e-text-$RANDOM-привет мир"
"$MBX" "${A[@]}" send-text "$SECRET_TEXT"
"$MBX" "${B[@]}" sync | tee "$WORK/b-sync1.txt"
grep -qF "TEXT seq=1" "$WORK/b-sync1.txt" && grep -qF "$SECRET_TEXT" "$WORK/b-sync1.txt" || fail "B did not get text"
"$MBX" "${B[@]}" send-text "pong from B"
"$MBX" "${A[@]}" sync | tee "$WORK/a-sync1.txt"
grep -qF "pong from B" "$WORK/a-sync1.txt" || fail "A did not get reply"

FNAME="секретный отчёт e2e-$RANDOM.bin"
SRC="$WORK/src/$FNAME"
say "create ${SIZE_MB} MiB random file '$FNAME'"
head -c "${SIZE_MB}M" /dev/urandom > "$SRC"
SRC_SHA="$(sha256sum "$SRC" | cut -d' ' -f1)"

say "upload #1: simulated crash after 40 chunks"
set +e; "$MBX" "${A[@]}" send-file "$SRC" --stop-after-chunks 40; rc=$?; set -e
[[ $rc -eq 3 ]] || fail "expected simulated crash (exit 3), got $rc"

say "upload #2: SIGKILL mid-way"
"$MBX" "${A[@]}" send-file "$SRC" 2>"$WORK/up2.log" &
UP=$!
for _ in $(seq 600); do grep -q 'upload [5-9]0%' "$WORK/up2.log" 2>/dev/null && break; sleep 0.1; done
kill -9 $UP 2>/dev/null || true; wait $UP 2>/dev/null || true
cat "$WORK/up2.log"
grep -q 'resume:' "$WORK/up2.log" || fail "upload #2 did not resume"

say "upload #3: finish"
"$MBX" "${A[@]}" send-file "$SRC" 2>&1 | tee "$WORK/up3.log"
grep -q 'resume:' "$WORK/up3.log" || fail "upload #3 did not resume"
grep -q 'sent file item' "$WORK/up3.log" || fail "upload did not complete"

say "no-plaintext check on relay storage ($RELAY_DATA_DIR)"
du -sh "$RELAY_DATA_DIR"
for needle in "$FNAME" "секретный отчёт" "$SECRET_TEXT" "sekret-e2e-text" "pong from B" "devA" "devB"; do
  if grep -r -a -q -F -- "$needle" "$RELAY_DATA_DIR"; then fail "relay storage contains plaintext: $needle"; fi
  echo "  not found: '$needle'"
done
python3 - "$SRC" "$RELAY_DATA_DIR" <<'PY'
import os, sys
src, root = sys.argv[1], sys.argv[2]
size = os.path.getsize(src)
samples = []
with open(src, 'rb') as f:
    for off in (0, size // 3, size // 2, size - 4096):
        f.seek(off); samples.append(f.read(48))
hits = 0
for dp, _, fs in os.walk(root):
    for fn in fs:
        data = open(os.path.join(dp, fn), 'rb').read()
        hits += sum(1 for s in samples if s in data)
print(f"  plaintext 48-byte samples found in relay storage: {hits}")
sys.exit(1 if hits else 0)
PY

say "download #1: simulated crash after 30 chunks"
set +e; "$MBX" "${B[@]}" sync --out "$WORK/inboxB" --stop-after-chunks 30; rc=$?; set -e
[[ $rc -eq 3 ]] || fail "expected simulated crash on download (exit 3), got $rc"

say "download #2: resume and finish"
"$MBX" "${B[@]}" sync --out "$WORK/inboxB" 2>&1 | tee "$WORK/down2.log"
grep -q 'resume:' "$WORK/down2.log" || fail "download did not resume"
DST="$WORK/inboxB/$FNAME"
[[ -f "$DST" ]] || fail "received file missing: $DST"
DST_SHA="$(sha256sum "$DST" | cut -d' ' -f1)"
echo "  src sha256 $SRC_SHA"
echo "  dst sha256 $DST_SHA"
[[ "$SRC_SHA" == "$DST_SHA" ]] || fail "sha256 mismatch"

say "relay log has no tokens"
if grep -qi 'bearer' "$WORK/relayd.log"; then fail "relay log mentions bearer"; fi
"$RELAYD" stats 2>/dev/null

say "E2E OK: text both ways, ${SIZE_MB} MiB file, interrupted upload+download resumed, sha256 equal, no plaintext on relay"

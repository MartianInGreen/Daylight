#!/usr/bin/env bash
# Runs one wl-mirror instance for the Workspace Mirror Noctalia plugin.
#
# Usage: mirror.sh <source-output> <target-output> <data-dir> [snapshot-dir]
#
# wl-mirror is started in stream mode (-S) with stdin connected to a FIFO owned
# by this script. The service writes --freeze / --unfreeze straight into that
# FIFO for minimum latency, so a workspace switch freezes the previous stable
# frame instead of catching a transition animation. The service stops the
# mirror by deleting <data-dir>/mirror.run.

set -u

SRC="${1:?source output required}"
DST="${2:?target output required}"
DATA="${3:?data directory required}"
SNAP_DIR="${4:-/tmp/noctalia-workspace-mirror}"
mkdir -p "$SNAP_DIR"
TITLE="Noctalia Workspace Mirror"

RUN="$DATA/mirror.run"
ERR="$DATA/mirror.stderr"
CTL="$DATA/mirror.ctl"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

SNAP_PID=""
cleanup() {
  if [ -n "$SNAP_PID" ]; then
    kill -TERM "$SNAP_PID" 2>/dev/null || true
  fi
  rm -f "$CTL"
}

trap cleanup EXIT

rm -f "$CTL"
if ! mkfifo "$CTL"; then
  printf 'failed:fifo\n'
  exit 0
fi

# Keep both ends of the FIFO open in this shell so wl-mirror's stdin never sees
# EOF and commands can be written to fd 3 at any time.
exec 3<>"$CTL"

wl-mirror -S \
  --no-show-cursor \
  --fullscreen-output "$DST" \
  --fullscreen \
  --title "$TITLE" \
  "$SRC" <&3 >"$ERR" 2>&1 &
PID=$!

trap 'kill -TERM "$PID" 2>/dev/null || true; cleanup' HUP INT TERM EXIT

python3 -u "$SCRIPT_DIR/snapshot.py" "$SRC" "$SNAP_DIR" >/dev/null 2>>"$ERR" &
SNAP_PID=$!

sleep 0.15
if ! kill -0 "$PID" 2>/dev/null; then
  wait "$PID"
  CODE=$?
  printf 'failed:%s\n' "$CODE"
  exit 0
fi

printf 'started\n'

while kill -0 "$PID" 2>/dev/null; do
  if [ ! -f "$RUN" ]; then
    break
  fi
  sleep 0.05
done

kill -TERM "$PID" 2>/dev/null || true
ATTEMPT=0
while kill -0 "$PID" 2>/dev/null && [ "$ATTEMPT" -lt 40 ]; do
  sleep 0.025
  ATTEMPT=$((ATTEMPT + 1))
done
kill -KILL "$PID" 2>/dev/null || true
wait "$PID" 2>/dev/null || true
if [ -n "$SNAP_PID" ]; then
  kill -TERM "$SNAP_PID" 2>/dev/null || true
  wait "$SNAP_PID" 2>/dev/null || true
fi
printf 'stopped\n'

#!/usr/bin/env bash
# Landscape screenshots of the 13-inch iPad from XCUITest screenshot classes, in the size the simulator shows
# (2752x2064). `XCUIApplication.screenshot()` of a landscape iPad comes out rotated and cut on the iOS 27 simulator,
# so the test asks the Mac side for each screenshot (`RAROG_SCREENSHOT_SYNC=1`, a `<file>.request` in the screenshot
# directory) and `scripts/ios-shots.sh` answers it from the simulator of this run.
#
# Usage:
#   bash scripts/zrzut-ipad.sh <worktree> <output directory> <RarogUITests/Class[/test]> [...]
#
# The script runs `<worktree>/scripts/ios-test.sh` with the selectors on its own clone of `iPad Pro 13-inch (M5)`,
# reads the clone's identifier from the `== own simulator:` line and starts `ios-shots.sh` on that clone only (never
# `booted`: other simulators may be running). The output directory must hold no PNG yet, so every screenshot it
# lists at the end comes from this run.
# Exit code: the code of `ios-test.sh` when it is red; 1 when no PNG came out or a PNG has another size; 0 otherwise.
# Variables: RAROG_IOS_TEST_LIMIT is passed to `ios-test.sh`; ZRZUT_IPAD_WAIT (seconds to wait for the simulator
# line, default 900) starts after the wait for a simulator slot (the queue of `ios-test.sh`).
set -euo pipefail

SIMULATOR="iPad Pro 13-inch (M5)"
EXPECTED_SIZE="2752x2064"
WAIT_SIMULATOR="${ZRZUT_IPAD_WAIT:-900}"
SHOTS_LIMIT=2400

zrzut_die() {
  echo "zrzut-ipad: $*" >&2
  exit 2
}

(($# >= 3)) || zrzut_die "usage: zrzut-ipad.sh <worktree> <output directory> <RarogUITests/Class[/test]> [...]"
wt="$1"
out="$2"
shift 2
[[ "$wt" == /* && -f "$wt/scripts/ios-test.sh" && -f "$wt/scripts/ios-shots.sh" ]] \
  || zrzut_die "$wt: give the absolute path of a worktree with scripts/ios-test.sh"
[[ "$out" == /* ]] || zrzut_die "$out: give an absolute output directory"
[[ "$WAIT_SIMULATOR" =~ ^[1-9][0-9]*$ ]] || zrzut_die "ZRZUT_IPAD_WAIT: a number of seconds greater than zero"
for item in "$@"; do
  [[ "$item" == RarogUITests/* ]] || zrzut_die "$item: only RarogUITests/<Class>[/<test>] takes screenshots"
done
case "$out" in
  "$wt"|"$wt"/*) zrzut_die "$out: the output directory stays outside the worktree (guards read untracked files)" ;;
esac
mkdir -p "$out"
for old in "$out"/*.png; do
  [[ -e "$old" ]] && zrzut_die "$out already holds screenshots; give an empty or new output directory"
done
[[ ! -e "$out/stop" ]] || rm -f -- "$out/stop"

log="$out/ios-test.log"
shots_log="$out/ios-shots.log"
test_pid=""
shots_pid=""

cleanup() {
  touch "$out/stop" 2>/dev/null || true
  if [[ -n "$test_pid" ]] && kill -0 "$test_pid" 2>/dev/null; then
    # ios-test.sh cleans up its own simulator and demo server on TERM.
    kill -TERM "$test_pid" 2>/dev/null || true
    wait "$test_pid" 2>/dev/null || true
  fi
  if [[ -n "$shots_pid" ]] && kill -0 "$shots_pid" 2>/dev/null; then
    wait "$shots_pid" 2>/dev/null || true
  fi
}
trap cleanup EXIT
trap 'exit 130' INT TERM

echo "== zrzut-ipad: $SIMULATOR, output $out"
RAROG_IOS_SIMULATOR="$SIMULATOR" \
  TEST_RUNNER_RAROG_SCREENSHOT_DIR="$out" \
  TEST_RUNNER_RAROG_SCREENSHOT_SYNC=1 \
  bash "$wt/scripts/ios-test.sh" "$@" >"$log" 2>&1 &
test_pid=$!

# The clone's identifier: `== own simulator: <type> (<udid>), <kind>, deleted at the end`.
udid=""
start=$SECONDS
while [[ -z "$udid" ]]; do
  udid="$(sed -n 's/^== own simulator: .*(\([0-9A-Fa-f-]\{36\}\)).*/\1/p' "$log" | head -n 1)"
  [[ -z "$udid" ]] || break
  if ! kill -0 "$test_pid" 2>/dev/null; then
    cat "$log"
    echo "zrzut-ipad: ios-test.sh ended before it named its simulator" >&2
    wait "$test_pid" && exit 1
    exit $?
  fi
  # Still in the queue for a simulator slot (`ios-test.sh` has its own limit for that): the wait starts later.
  if tail -n 1 "$log" | grep -q '^ios-test: waiting for a simulator slot'; then start=$SECONDS; fi
  if ((SECONDS - start >= WAIT_SIMULATOR)); then
    cat "$log"
    zrzut_die "no simulator line after ${WAIT_SIMULATOR} s"
  fi
  sleep 1
done
echo "== zrzut-ipad: screenshots from simulator $udid"
bash "$wt/scripts/ios-shots.sh" "$out" "$udid" "$SHOTS_LIMIT" >"$shots_log" 2>&1 &
shots_pid=$!

status=0
wait "$test_pid" || status=$?
test_pid=""
touch "$out/stop"
wait "$shots_pid" 2>/dev/null || true
shots_pid=""
cat "$log"

found=0
wrong=0
for png in "$out"/*.png; do
  [[ -e "$png" ]] || continue
  found=$((found + 1))
  width="$(sips -g pixelWidth "$png" 2>/dev/null | awk '/pixelWidth/ {print $2}')"
  height="$(sips -g pixelHeight "$png" 2>/dev/null | awk '/pixelHeight/ {print $2}')"
  size="${width:-?}x${height:-?}"
  if [[ "$size" == "$EXPECTED_SIZE" ]]; then
    echo "screenshot: $png $size"
  else
    echo "screenshot: $png $size (expected $EXPECTED_SIZE: rotated and cut, no answer from ios-shots.sh)" >&2
    wrong=$((wrong + 1))
  fi
done

if ((status != 0)); then
  echo "zrzut-ipad: ios-test.sh red (code $status)" >&2
  exit "$status"
fi
if ((found == 0)); then
  echo "zrzut-ipad: no screenshot in $out" >&2
  exit 1
fi
if ((wrong > 0)); then
  echo "zrzut-ipad: $wrong of $found screenshots in another size" >&2
  exit 1
fi
echo "zrzut-ipad: green, $found screenshots $EXPECTED_SIZE"

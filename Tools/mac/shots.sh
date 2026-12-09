#!/bin/bash
# Launch the Mac (Mac Catalyst) build on each screen in Tools/mac/screens.txt, in Night and Light, with the window
# held at 1280 by 800 points, and save a picture of the window. Needs the Debug build in build-mac.
set -euo pipefail

APP="build-mac/Build/Products/Debug-maccatalyst/KairosAgents.app"
OUT="shots-mac"
TOOL="${RUNNER_TEMP:-/tmp}/mac-window-id"
mkdir -p "$OUT"
swiftc -O -o "$TOOL" Tools/mac/window-id.swift
"$TOOL" --display

launch() {
  "$APP/Contents/MacOS/KairosAgents" -onboarded YES "$@" >/dev/null 2>&1 &
  PID=$!
}

stop() {
  kill "$PID" 2>/dev/null || true
  wait "$PID" 2>/dev/null || true
}

# Warm up: the first launch after a build is slow.
launch -kMacWindow 1280x800
sleep 15
stop

MISSING=0
while read -r name args; do
  case "$name" in ""|\#*) continue ;; esac
  for look in night light; do
    # shellcheck disable=SC2086
    launch -kAppearance "$look" -kMacWindow 1280x800 $args
    sleep "${WAIT:-9}"
    if FOUND=$("$TOOL" "$PID"); then
      read -r ID WIDTH HEIGHT <<< "$FOUND"
      if screencapture -x -o -l "$ID" "$OUT/$name-$look.png"; then
        echo "saved $name-$look (window $WIDTH x $HEIGHT points, picture $(sips -g pixelWidth -g pixelHeight "$OUT/$name-$look.png" | awk '/pixel/ {printf "%s ", $2}'))"
      else
        echo "could not capture $name-$look"
        MISSING=1
      fi
    else
      echo "no window for $name-$look"
      MISSING=1
    fi
    stop
  done
done < Tools/mac/screens.txt

ls -la "$OUT"
exit "$MISSING"

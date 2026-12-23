#!/bin/bash
# MEASURING ONLY, never to be merged: this branch against area/night-48 on the same Mac and simulator, turn about.
set -uo pipefail
UDID="$1"; OUT="$2"; TURNS="${TURNS:-6}"
BUNDLE="app.kairos-agents.mobile"
BASE=ff1e13b0b2eec669572215eff60f144d2f1c0ae4
HERE="$PWD"
build() {
  sed -i '' 's/for round in 1\.\.\.3/for round in 1...2/' KairosAgents/Shell/SpeedBench.swift
  sed -i '' 's/sleep(for: .seconds(4))/sleep(for: .seconds(max(4, UserDefaults.standard.double(forKey: "kLead"))))/' KairosAgents/Shell/SpeedBench.swift
  "$RUNNER_TEMP/fontenv/bin/python" Tools/build_fonts.py >/dev/null
  xcodegen generate >/dev/null
  xcodebuild -project KairosAgents.xcodeproj -scheme KairosAgents -configuration Debug -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO build > build.log 2>&1 || { grep error: build.log | head; exit 1; }
}
echo "Before is $BASE"
git fetch --depth 1 origin "$BASE"
git worktree add "$RUNNER_TEMP/base" "$BASE"
(cd "$RUNNER_TEMP/base" && build) || exit 1
build || exit 1
A="$RUNNER_TEMP/base/build/Build/Products/Debug-iphonesimulator/KairosAgents.app"
B="$HERE/build/Build/Products/Debug-iphonesimulator/KairosAgents.app"
docs() { echo "$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data)/Documents"; }
begin() {
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1
  xcrun simctl install "$UDID" "$1"
  rm -f "$(docs)"/speed*.log
  sleep 3
  PID=$(xcrun simctl launch "$UDID" "$BUNDLE" -onboarded YES -kAppearance night "${@:2}" | awk '{print $2}')
}
one() { # app, name, more launch arguments
  begin "$1" -kScreen speed "${@:3}"
  for _ in $(seq 1 100); do sleep 2; grep -q DONE "$(docs)/speed.log" 2>/dev/null && break; done
  cp "$(docs)/speed.log" "$OUT/$2.log" 2>/dev/null || cp "$(docs)/speed-trail.log" "$OUT/$2.stuck.log"
  echo "== $2"; cat "$OUT/$2.log" 2>/dev/null
}
profile() { # app, name: what the main thread does while a chat opens, and while a reply streams
  begin "$1" -kScreen speed -kLead 25
  sleep 4; sudo sample "$PID" 32 1 -file "$OUT/$2-open.sample.txt" >/dev/null 2>&1
  begin "$1" -kScreen openlong -kStream 4
  sleep 10; sudo sample "$PID" 15 1 -file "$OUT/$2-stream.sample.txt" >/dev/null 2>&1
  sudo chmod a+r "$OUT"/*.sample.txt
}
profile "$B" warm; profile "$B" after
one "$A" warm-up >/dev/null
for turn in $(seq 1 "$TURNS"); do one "$A" "before-$turn"; one "$B" "after-$turn"; one "$B" "page20-$turn" -kChatPage 20; done

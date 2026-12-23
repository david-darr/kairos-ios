#!/bin/bash
# MEASURING ONLY, never to be merged: this branch against area/night-48 on the same Mac and simulator, turn about.
set -uo pipefail
UDID="$1"; OUT="$2"; TURNS="${TURNS:-10}"
BUNDLE="app.kairos-agents.mobile"
BASE=faffdb9162233461b026286e631aee5fc7a31439
AFTER=27b1f214876036dac8af43ef7da3fb1c79e173d8
build() {
  sed -i '' 's/for round in 1\.\.\.3/for round in 1...2/' KairosAgents/Shell/SpeedBench.swift
  sed -i '' 's/sleep(for: .seconds(4))/sleep(for: .seconds(max(4, UserDefaults.standard.double(forKey: "kLead"))))/' KairosAgents/Shell/SpeedBench.swift
  "$RUNNER_TEMP/fontenv/bin/python" Tools/build_fonts.py >/dev/null
  xcodegen generate >/dev/null
  xcodebuild -project KairosAgents.xcodeproj -scheme KairosAgents -configuration Debug -sdk iphonesimulator \
    -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    CODE_SIGNING_ALLOWED=NO build > build.log 2>&1 || { grep error: build.log | head; exit 1; }
}
make() { # name, commit: its app
  git fetch --depth 1 origin "$2" && git worktree add "$RUNNER_TEMP/$1" "$2" && (cd "$RUNNER_TEMP/$1" && build) || exit 1
  APP="$RUNNER_TEMP/$1/build/Build/Products/Debug-iphonesimulator/KairosAgents.app"
}
make before "$BASE"; A="$APP"
make after "$AFTER"; B="$APP"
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
one "$A" warm-up >/dev/null
for turn in $(seq 1 "$TURNS"); do one "$A" "before-$turn"; one "$B" "after-$turn"; done

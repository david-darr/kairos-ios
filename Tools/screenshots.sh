#!/bin/bash
# Launch the simulator build on each screen and save a picture of it.
# The app reads "-kScreen <name>" in Debug builds only (see DebugScreens.swift).
set -euo pipefail

APP="build/Build/Products/Debug-iphonesimulator/KairosAgents.app"
BUNDLE="app.kairos-agents.mobile"
OUT="shots"
DEVICE="${DEVICE:-iphone}"

case "$DEVICE" in
  iphone|ipad) ;;
  *) echo "Unknown DEVICE '$DEVICE'. Use iphone or ipad." >&2; exit 2 ;;
esac

if [ "$DEVICE" = "iphone" ] && [ "${AREA:-}" = "ipad" ]; then
  echo "Use DEVICE=ipad for Tools/screens/ipad.txt." >&2
  exit 2
fi

mkdir -p "$OUT"

# The Mac may know a phone it has no simulator of (the SE): make the first one asked for.
if [ "$DEVICE" != "ipad" ] && [ -n "${IPHONE:-}" ]; then
  FIRST="${IPHONE%%|*}"
  if ! xcrun simctl list devices available | grep -qF "    $FIRST ("; then
    TYPE=$(xcrun simctl list devicetypes | grep -F "$FIRST (com.apple" | sed -E 's/.*\((com\.apple[^)]*)\).*/\1/' | head -1 || true)
    NEWEST=$(xcrun simctl list runtimes available | grep -oE 'com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9-]+' | sort -V | tail -1 || true)
    if [ -n "$TYPE" ] && [ -n "$NEWEST" ]; then
      xcrun simctl create "$FIRST" "$TYPE" "$NEWEST" >/dev/null && echo "Made a simulator: $FIRST, $NEWEST" || echo "Could not make $FIRST"
    fi
  fi
fi

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
devices = json.load(sys.stdin)["devices"]
family = sys.argv[1]
# IPHONE="name|name": the first of these simulators that is available, by exact name (any iOS runtime).
wanted = [name for name in sys.argv[2].split("|") if name] if len(sys.argv) > 2 else []
if family == "iphone" and wanted:
    for name in wanted:
        for runtime in sorted((r for r in devices if ".iOS-" in r), reverse=True):
            for device in devices[runtime]:
                if device["name"] == name:
                    print(device["udid"])
                    print("Simulator:", name, runtime, file=sys.stderr)
                    sys.exit(0)
    names = sorted({d["name"] for r in devices if ".iOS-" in r for d in devices[r] if d["name"].startswith("iPhone")})
    sys.exit("None of " + ", ".join(wanted) + " is available. iPhones: " + ", ".join(names))
best = None
runtimes = [runtime for runtime in devices if ".iOS-" in runtime]
if family == "ipad":
    runtimes.sort(key=lambda runtime: tuple(map(int, runtime.split(".iOS-")[1].split("-"))), reverse=True)
else:
    runtimes.sort(reverse=True)
for runtime in runtimes:
    for device in devices[runtime]:
        name = device["name"]
        if family == "ipad":
            if name != "iPad Pro 13-inch (M5)":
                continue
            score = 0
        else:
            if not name.startswith("iPhone"):
                continue
            score = ("Pro" in name and "Max" not in name) * 2 + ("17" in name)
        if best is None or score > best[0]:
            best = (score, device["udid"], name, runtime)
    if best:
        break
if best is None:
    required = "iPad Pro 13-inch (M5)" if family == "ipad" else "iPhone"
    sys.exit(f"No available iOS simulator matching {required}.")
print(best[1])
print("Simulator:", best[2], best[3], file=sys.stderr)
' "$DEVICE" "${IPHONE:-}")

if [ "$DEVICE" = "ipad" ]; then
  # XCTest supplies the device rotation and checks the window before each capture.
  RUN=$(mktemp -d "${TMPDIR:-/tmp}/kairos-ipad.XXXXXX")
  trap 'xcrun simctl shutdown "$UDID" || true; rm -rf "$RUN"' EXIT
  xcrun simctl boot "$UDID" || true
  xcrun simctl bootstatus "$UDID" -b
  xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --wifiBars 3 || true
  # A new simulator is busy with itself at first, and now and then it does not start or end an
  # app in time then: 12 of 38 rounds red without this wait, 0 of 16 with it. What exactly it
  # is busy with is not known. The check itself is the same, and nothing is repeated.
  sleep 600
  TEST_STATUS=0
  xcodebuild test \
    -project KairosAgents.xcodeproj \
    -scheme KairosIPadScreenshots \
    -only-testing:KairosIPadScreenshots/IPadScreenshots \
    -destination "platform=iOS Simulator,id=$UDID" \
    -derivedDataPath build \
    -parallel-testing-enabled NO \
    -resultBundlePath "$RUN/screenshots.xcresult" \
    CODE_SIGNING_ALLOWED=NO || TEST_STATUS=$?
  xcrun xcresulttool export attachments --path "$RUN/screenshots.xcresult" --output-path "$RUN/attachments"
  python3 - "$RUN/attachments" "$OUT/ipad" <<'PY'
import json
from pathlib import Path
import re
import shutil
import sys

attachments, output = map(Path, sys.argv[1:])
expected = {
    f"{orientation}-{screen}-{look}"
    for row in Path("Tools/screens/ipad.txt").read_text(encoding="utf-8").splitlines()
    if row.strip() and not row.lstrip().startswith("#")
    for orientation, screen, *_ in [row.split()]
    for look in ("night", "light")
}
output.mkdir(parents=True, exist_ok=True)
saved = set()
for test in json.loads((attachments / "manifest.json").read_text(encoding="utf-8")):
    for attachment in test["attachments"]:
        match = re.match(r"^kairos-(.+?)--", attachment["suggestedHumanReadableName"])
        source = attachments / attachment["exportedFileName"]
        if match and match[1] in expected and source.suffix.lower() == ".png":
            name = match[1]
            shutil.copyfile(source, output / f"{name}.png")
            saved.add(name)
            print(f"saved ipad/{name}")
if expected - saved:
    sys.exit("Missing iPad screenshots: " + ", ".join(sorted(expected - saved)))
PY
  exit "$TEST_STATUS"
fi

# AREA=pickers taps real controls instead of taking pictures (Tools/screens/PickerChecks.swift).
if [ "${AREA:-}" = "pickers" ]; then
  xcodebuild test -project KairosAgents.xcodeproj -scheme KairosIPadScreenshots \
    -only-testing:KairosIPadScreenshots/PickerChecks -destination "platform=iOS Simulator,id=$UDID" \
    -derivedDataPath build -parallel-testing-enabled NO CODE_SIGNING_ALLOWED=NO
  exit 0
fi

# While a tap check runs, write down how much the app works, and what it is doing (its call stacks) when the check has said
# nothing for 24 seconds: the app may then be stuck, in a loop or without working at all.
ROUND=0
hangwatch() {
  local busy=0 taken=0 stalls=0 still=0 size=0 last=0 pid cpu
  while sleep 2; do
    pid=$(pgrep -f "/KairosAgents.app/KairosAgents" | head -1 || true)
    size=$(wc -c < "$OUT/$1.log" 2>/dev/null | tr -d ' ' || true)
    if [ "${size:-0}" = "$last" ]; then still=$((still + 1)); else still=0; last=${size:-0}; fi
    [ -n "$pid" ] || { busy=0; still=0; continue; }
    cpu=$(ps -o %cpu= -p "$pid" 2>/dev/null | tr -d ' ' | cut -d. -f1 || true)
    # The processor time it has really used: a loop uses all of it, an app that is only paused (or starved) none.
    echo "$(date -u +%T) ${cpu:-?}% used $(ps -o time= -p "$pid" 2>/dev/null | tr -d ' ' || true) load $(sysctl -n vm.loadavg)" >> "$OUT/$1-cpu.txt"
    if [ "${cpu:-0}" -ge 85 ]; then busy=$((busy + 1)); else busy=0; fi
    # A sample pauses the app, for long on a crowded Mac: only once the test itself has got nowhere for 24 s (its longest
    # wait is 18 s), never because a reply being written keeps the app busy.
    if [ "$busy" -ge 7 ] && [ "$still" -ge 12 ] && [ "$taken" -lt 2 ]; then
      taken=$((taken + 1)); busy=0; still=0
      echo "BUSY $1: $cpu% (sampled)"
      sample "$pid" 3 -file "$OUT/$1-busy-$taken.txt" >/dev/null 2>&1 || true
    elif [ "$still" -ge 12 ] && [ "$stalls" -lt 3 ]; then
      stalls=$((stalls + 1)); still=0
      echo "STILL $1: the app uses ${cpu:-?}%, the machine $(sysctl -n vm.loadavg) (sampled)"
      sample "$pid" 3 -file "$OUT/$1-still-$stalls.txt" >/dev/null 2>&1 || true
    fi
  done
}

# AREA=chat-taps taps real controls in a chat (Tools/screens/ChatTapChecks.swift), one test at a time, each recorded.
# TESTS="testA testB" runs only those. AREA=live-activity does the same with the real Live Activity (LiveActivityChecks.swift).
if [ "${AREA:-}" = "chat-taps" ] || [ "${AREA:-}" = "live-activity" ]; then
  CHECKS=ChatTapChecks
  SIGNING="CODE_SIGNING_ALLOWED=NO"
  # iOS starts a Live Activity only for an app that carries its entitlements: signed for this Mac, no account needed.
  if [ "$AREA" = "live-activity" ]; then CHECKS=LiveActivityChecks; SIGNING="CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual"; fi
  xcrun simctl boot "$UDID" || true
  xcrun simctl bootstatus "$UDID" -b
  xcodebuild build-for-testing -project KairosAgents.xcodeproj -scheme KairosIPadScreenshots \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath build $SIGNING > tap-build.log 2>&1 \
    || { grep -E "error:" tap-build.log | sort -u | head -40; exit 1; }
  # The stand-in desktop of testDesk* is plain http on this Mac; the shipped app allows that nowhere, so only this built copy does.
  for plist in build/Build/Products/*-iphonesimulator/KairosAgents.app/Info.plist; do
    /usr/libexec/PlistBuddy -c "Add :NSAppTransportSecurity dict" -c "Add :NSAppTransportSecurity:NSAllowsLocalNetworking bool true" "$plist" || true
  done
  python3 Tools/desk/stand_in.py "$OUT/desk-log.txt" & DESK=$!
  trap 'kill "$DESK" 2>/dev/null || true' EXIT
  BAD=0 LOST=0
  # The result of every test, on the run's own page.
  SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"
  if [ "${EXPERIMENT:-}" = "true" ]; then echo "**An experiment: green means it ran to its end, not that the tests passed.**" >> "$SUMMARY"; fi
  printf '\n| Test | Result | |\n|---|---|---|\n' >> "$SUMMARY"
  for name in ${TESTS:-$(grep -oE 'func test[A-Za-z0-9]+' "Tools/screens/$CHECKS.swift" | cut -d' ' -f2)}; do
    case "$name" in *ReduceMotion) STILL=true ;; *) STILL=false ;; esac
    xcrun simctl spawn "$UDID" defaults write com.apple.Accessibility ReduceMotionEnabled -bool "$STILL"
    # The same test named again keeps its own files.
    ROUND=$((ROUND + 1)); FILE="$name"; [ -e "$OUT/$name.log" ] && FILE="$name-$ROUND"
    # A check of what something costs is counted, not filmed: the film costs more than what it shows.
    case "$name" in
      testCost*) python3 Tools/cost.py watch "$UDID" "$OUT/$FILE-cost.txt" & ;;
      *) xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$OUT/$FILE.mp4" >/dev/null 2>&1 & ;;
    esac
    RECORDER=$!
    hangwatch "$FILE" &
    WATCH=$!
    if xcodebuild test-without-building -project KairosAgents.xcodeproj -scheme KairosIPadScreenshots \
      -only-testing:"KairosIPadScreenshots/$CHECKS/$name" -destination "platform=iOS Simulator,id=$UDID" \
      -derivedDataPath build -parallel-testing-enabled NO $SIGNING > "$OUT/$FILE.log" 2>&1; then
      echo "PASS $name"; echo "| $FILE | passed | |" >> "$SUMMARY"
    else
      echo "FAIL $name"; grep -E "error:|failed" "$OUT/$FILE.log" | sort -u | head -8 || true; BAD=$((BAD + 1))
      grep -q "Executed 1 test" "$OUT/$FILE.log" || LOST=$((LOST + 1))
      echo "| $FILE | **failed** | $(grep -m1 'error: -\[' "$OUT/$FILE.log" | sed 's/.*\] : //' | tr '|' '/' | cut -c1-200 || true) |" >> "$SUMMARY"
    fi
    # It paired with the stand-in desktop: the next check starts with a new app.
    case "$name" in testDesk*) xcrun simctl uninstall "$UDID" app.kairos-agents.mobile || true ;; esac
    # The numbers a check took down, such as memory.
    grep -h '^MEASURED' "$OUT/$FILE.log" || true
    kill "$WATCH" 2>/dev/null || true
    case "$name" in testCost*) python3 Tools/cost.py report "$OUT/$FILE-cost.txt" "$OUT/$FILE.log" || true ;; esac
    # What moved the conversation during this check (Chat/Chats/ChatFollow.swift).
    xcrun simctl spawn "$UDID" log show --last 12m --style compact --predicate 'subsystem == "app.kairos-agents.follow"' 2>/dev/null \
      | tail -400 > "$OUT/$FILE-follow.txt" || true
    # A process started with & ignores INT in a script, unless it asks for it as simctl does.
    case "$name" in testCost*) kill "$RECORDER" || true ;; *) kill -INT "$RECORDER" || true ;; esac
    wait "$RECORDER" 2>/dev/null || true
    # The film must show it hop: at two steps and when it needs the person. With Reduce Motion never, nor without news.
    case "$name" in
      testIslandKipDone|testCall) HOPS="3" ;;
      # testIslandQuiet looks for itself whether the head goes down and up.
      testIslandReduceMotion|testIslandQuietReduceMotion|testIslandQuietOff|testIslandStill) HOPS="0 0" ;;
      *) HOPS="" ;;
    esac
    if [ -n "$HOPS" ]; then
      if python3 -c "import cv2" 2>/dev/null || [ -n "${FILMS:-}" ]; then :; else
        python3 -m venv films && films/bin/pip install -q opencv-python-headless==4.12.0.88 numpy || true; FILMS=films/bin/python3
      fi
      if ${FILMS:-python3} Tools/figure_moves.py "$OUT/$FILE.mp4" $HOPS; then echo "| $FILE, the film | passed | |" >> "$SUMMARY"
      else echo "FAIL $name, the film"; echo "| $FILE, the film | **failed** | hops |" >> "$SUMMARY"; BAD=$((BAD + 1)); fi
    fi
  done
  printf '\n%s failed.\n' "$BAD" >> "$SUMMARY"
  # An experiment is only red when a test never ran: then it says nothing.
  if [ "${EXPERIMENT:-}" = "true" ]; then echo "EXPERIMENT: $BAD failed, $LOST never ran"; BAD=$LOST; fi
  [ "$BAD" = 0 ] || exit 1
  exit 0
fi

xcrun simctl boot "$UDID" || true
xcrun simctl bootstatus "$UDID" -b
xcrun simctl status_bar "$UDID" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl install "$UDID" "$APP"
# The call screen asks for the microphone; answer it here so the question is not in every later picture.
xcrun simctl privacy "$UDID" grant microphone "$BUNDLE" || true
# Warm up: the first launch after a boot is slow.
xcrun simctl launch "$UDID" "$BUNDLE" -onboarded YES >/dev/null 2>&1 || true
sleep 12

shot() {
  local name="$1"; shift
  xcrun simctl terminate "$UDID" "$BUNDLE" >/dev/null 2>&1 || true
  # "-kRecord YES" records the launch as a video (chat openings are checked frame by frame).
  if [[ " $* " == *" -kRecord YES "* ]]; then
    xcrun simctl io "$UDID" recordVideo --codec=h264 --force "$OUT/$name.mp4" >/dev/null 2>&1 &
    local recorder=$!
    sleep 1
    xcrun simctl launch "$UDID" "$BUNDLE" "$@" >/dev/null
    sleep 10
    kill -INT "$recorder"
    wait "$recorder" || true
    echo "recorded $name"
    return
  fi
  xcrun simctl launch "$UDID" "$BUNDLE" "$@" >/dev/null
  sleep "${WAIT:-5}"
  xcrun simctl io "$UDID" screenshot "$OUT/$name.png" >/dev/null 2>&1
  echo "saved $name"
}

# AREA=<name> shoots only Tools/screens/<name>.txt (quick, for one area's work); AREA=<name>,<name> shoots several.
# Without it: the base set below, then every area's list.
if [ -z "${AREA:-}" ] || [ "${AREA:-}" = "base" ] || [ "${AREA:-}" = "all" ]; then
  WAIT=14 shot 01-onboarding -onboarded NO
  shot 02-onboarding-bots -onboarded NO -kScreen onboarding2
  shot 03-connect -onboarded NO -kScreen connect
  shot 04-home -onboarded YES -kScreen home
  shot 05-home-bar-small -onboarded YES -kScreen collapsed
  shot 06-jump -onboarded YES -kScreen jump
  shot 07-bot -onboarded YES -kScreen bot
  shot 08-bot-inbox -onboarded YES -kScreen botpanel
  shot 09-bot-settings -onboarded YES -kScreen botsettings
  shot 10-call -onboarded YES -kScreen call
  shot 11-chat -onboarded YES -kScreen chat
  shot 12-chat-live -onboarded YES -kScreen chatlive
  shot 13-model-sheet -onboarded YES -kScreen modelsheet
  shot 14-tools -onboarded YES -kScreen tools
  shot 15-doc-viewer -onboarded YES -kScreen docviewer
  shot 16-make -onboarded YES -kScreen make
  shot 17-library -onboarded YES -kScreen library
  shot 18-desktop -onboarded YES -kScreen desktop
  shot 19-you -onboarded YES -kScreen you
  shot 20-search -onboarded YES -kScreen search
  shot 27-bots -onboarded YES -kScreen bots
  shot 28-all-bots -onboarded YES -kScreen allbots
  shot 29-project -onboarded YES -kScreen project
  shot 30-bot-model -onboarded YES -kScreen botmodel
  shot 31-all-bots-light -onboarded YES -kScreen allbots -kAppearance light
  shot 21-home-light -onboarded YES -kScreen home -kAppearance light
  shot 22-bot-light -onboarded YES -kScreen bot -kAppearance light
  shot 23-chat-live-light -onboarded YES -kScreen chatlive -kAppearance light
  shot 24-jump-light -onboarded YES -kScreen jump -kAppearance light
  shot 25-you-light -onboarded YES -kScreen you -kAppearance light
  shot 26-onboarding-light -onboarded NO -kAppearance light
fi

for list in Tools/screens/*.txt; do
  [ -f "$list" ] || continue
  area=$(basename "$list" .txt)
  if [ "$area" = "ipad" ]; then continue; fi
  if [ "${AREA:-}" = "base" ]; then continue; fi
  if [ -n "${AREA:-}" ] && [ "$AREA" != "all" ] && [[ ",$AREA," != *",$area,"* ]]; then continue; fi
  while read -r name args; do
    case "$name" in ""|\#*) continue ;; esac
    # "-kSlow YES" in a line gives that screen 30 seconds before its picture (a screen that builds a lot first).
    if [[ " $args " =~ \ -kWait\ ([0-9]+)\  ]]; then
      # shellcheck disable=SC2086
      WAIT="${BASH_REMATCH[1]}" shot "$area-$name" -onboarded YES $args
    elif [[ " $args " == *" -kSlow YES "* ]]; then
      # shellcheck disable=SC2086
      WAIT=30 shot "$area-$name" -onboarded YES $args
      # The app's own log lines for the last two minutes, and any fault, to see why such a screen ended.
      xcrun simctl spawn "$UDID" log show --last 2m --style compact         --predicate 'process == "KairosAgents" OR (eventMessage CONTAINS[c] "KairosAgents" AND (messageType == fault OR messageType == error))'         > "$OUT/$area-$name.syslog.txt" 2>&1 || true
    else
      # shellcheck disable=SC2086
      shot "$area-$name" -onboarded YES $args
    fi
  done < "$list"
done

# Notes a debug screen left in the app's Documents folder (a memory check's log, say) go with the pictures.
CONTAINER=$(xcrun simctl get_app_container "$UDID" "$BUNDLE" data 2>/dev/null || true)
if [ -n "$CONTAINER" ]; then cp "$CONTAINER"/Documents/*.log "$OUT"/ 2>/dev/null || true; fi

xcrun simctl shutdown "$UDID" || true
ls -la "$OUT"

# The recorded openings are also measured: a chat's messages must be in place when the chat is.
if [ "${AREA:-}" = "chat-open" ]; then
  python3 -m venv "${TMPDIR:-/tmp}/kairos-video"
  "${TMPDIR:-/tmp}/kairos-video/bin/pip" install --quiet opencv-python-headless numpy
  "${TMPDIR:-/tmp}/kairos-video/bin/python" Tools/check_chat_open.py "$OUT"
fi

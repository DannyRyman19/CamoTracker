#!/bin/bash
# make.sh - build App Store screenshots end to end.
#
#   Tools/screenshots/make.sh [out-dir]              English only (default)
#   Tools/screenshots/make.sh --all-languages        every shipped locale
#   Tools/screenshots/make.sh --lang de [out-dir]    one language
#   Tools/screenshots/make.sh --ipad --all-languages the iPad Pro 12.9" set
#   Tools/screenshots/make.sh --duo --all-languages  the iPhone Duo, opened flat
#   Tools/screenshots/make.sh --duo-outer ...        the iPhone Duo, folded
#
# Builds the app for the simulator, boots an iPhone 17 Pro Max, seeds a
# realistic save, drives the DEBUG screenshot harness (SS_SCREEN launch env,
# see ContentView.swift) to four screens, captures each, and composites them
# into 1284x2778 marketing shots via frame.swift.
#
# The app is launched with `-AppleLanguages (<code>)`, the same lever Xcode's
# "Application Language" scheme option pulls, so the UI comes out in that
# language (the camo/weapon data is localised through Localizable.strings).
#
# --all-languages writes straight into fastlane/screenshots/<locale>/, numbered
# so `fastlane metadata` uploads them in the order the shots are listed rather
# than alphabetically. Anything else keeps <out>/raw and <out>/framed.
set -euo pipefail
cd "$(dirname "$0")/../.."

LANGS=(en)
ALL=0
OUT=""
DEVICE=iphone
while [[ $# -gt 0 ]]; do
  case "$1" in
    --all-languages) LANGS=(en de es fr it nl); ALL=1; shift ;;
    --lang) LANGS=("$2"); shift 2 ;;
    --ipad) DEVICE=ipad; shift ;;
    --duo) DEVICE=duo; shift ;;
    --duo-outer) DEVICE=duoouter; shift ;;
    *) OUT="$1"; shift ;;
  esac
done

# A universal app needs an iPad Pro 12.9" set as well as the 6.7" iPhone one,
# or App Store Connect refuses the submission. Only 13-inch iPad simulators
# exist now (2064x2752), but these are composites, so frame.swift fits the
# capture onto the 2048x2732 canvas Apple asks for.
if [[ $DEVICE == ipad ]]; then
  SIM_NAME_OVERRIDE="iPad Pro 13-inch (M4)"
  # The 12.9" 2nd-gen and 3rd-gen App Store slots are BOTH 2048x2732, so
  # deliver cannot tell them apart by size and resolves the tie on the
  # filename (see Deliver::AppScreenshot.resolve_ipadpro_conflict_if_needed).
  # Without this marker the shots land in APP_IPAD_PRO_129 and the submission
  # is still refused for a missing APP_IPAD_PRO_3GEN_129.
  SHOT_PREFIX="IPAD_PRO_3GEN_129_"
else
  SIM_NAME_OVERRIDE=""
  SHOT_PREFIX=""
fi

# The iPhone Duo's two screens, at the sizes its simulator captures them
# (2007x2853 opened flat, 1398x2034 folded), into fastlane/screenshots-duo/.
# App Store Connect has no Duo slot yet and deliver rejects the sizes, so
# these are kept apart from the set `fastlane metadata` uploads, ready to be
# added by hand once there is one.
#
# simctl cannot fold or turn the simulator: open it flat and upright for
# --duo, folded and upright for --duo-outer, before running. The script uses
# the booted Duo as it finds it and never restarts it, which could fold it.
DISPLAY_ID=""; EXPECT=""; SHOT_SUFFIX=""; SHOTS_DIR="fastlane/screenshots"
if [[ $DEVICE == duo ]]; then
  SIM_NAME_OVERRIDE="iPhone Duo"; DISPLAY_ID=3; EXPECT="2007x2853"; SHOT_SUFFIX="_DUO_INNER"
  SHOTS_DIR="fastlane/screenshots-duo"
elif [[ $DEVICE == duoouter ]]; then
  SIM_NAME_OVERRIDE="iPhone Duo"; DISPLAY_ID=1; EXPECT="1398x2034"; SHOT_SUFFIX="_DUO_OUTER"
  SHOTS_DIR="fastlane/screenshots-duo"
fi
OUT="${OUT:-$HOME/Desktop/MW4CamoTracker-screenshots}"

asc_locale () { # <lang> -> App Store Connect locale directory
  case "$1" in
    en) echo "en-US" ;; de) echo "de-DE" ;; es) echo "es-ES" ;;
    # App Store Connect calls Italian just "it", not "it-IT"
    fr) echo "fr-FR" ;; it) echo "it" ;; nl) echo "nl-NL" ;; *) echo "$1" ;;
  esac
}
posix_locale () { # <lang> -> the AppleLocale the region formats follow
  case "$1" in
    en) echo "en_US" ;; de) echo "de_DE" ;; es) echo "es_ES" ;;
    fr) echo "fr_FR" ;; it) echo "it_IT" ;; nl) echo "nl_NL" ;; *) echo "$1" ;;
  esac
}

SIM_NAME="${SIM_NAME_OVERRIDE:-iPhone 17 Pro Max}"
BID="com.DannyRyman.MW4CamoTracker"
DD="build/ss"

echo "==> build"
xcodebuild -project MW4CamoTracker.xcodeproj -scheme MW4CamoTracker \
  -sdk iphonesimulator -configuration Debug \
  -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$DD" build >/dev/null
APP="$DD/Build/Products/Debug-iphonesimulator/MW4CamoTracker.app"
# The UI test that locks the simulator for the Lock Screen shot
if [[ $DEVICE == iphone ]]; then
  xcodebuild -project MW4CamoTracker.xcodeproj -scheme MW4CamoTracker \
    -destination "generic/platform=iOS Simulator" \
    -derivedDataPath "$DD-ui" build-for-testing >/dev/null
fi

# Parse the JSON rather than the human-readable list: the plain-text format
# puts the udid and the state in parentheses and is easy to mis-slice.
UDID=$(xcrun simctl list devices available -j | /usr/bin/python3 -c "
import json, sys
name = sys.argv[1]
for runtime, devices in json.load(sys.stdin)['devices'].items():
    for d in devices:
        if d['name'] == name and d.get('isAvailable'):
            print(d['udid']); raise SystemExit
sys.exit('no available simulator named ' + name)
" "$SIM_NAME")

# An unlit screen captures as an all-black PNG, which compresses to a couple
# of bytes per hundred pixels; anything drawn is many times that.
screen_is_lit () { # <png>
  local px bytes
  px=$(sips -g pixelWidth -g pixelHeight "$1" | awk '/pixel/ {n = (n ? n : 1) * $2} END {print n}')
  bytes=$(stat -f %z "$1")
  [[ $((bytes * 100 / px)) -ge 5 ]]
}
if [[ -n "$DISPLAY_ID" ]]; then
  # More than one Duo may be booted, in different states. Use the one whose
  # wanted screen is lit, and say so now rather than after the captures.
  PROBE=$(mktemp -d); LIT=""
  for CANDIDATE in $(xcrun simctl list devices available -j | /usr/bin/python3 -c "
import json, sys
print(' '.join(d['udid'] for devs in json.load(sys.stdin)['devices'].values() for d in devs
               if d['name'] == sys.argv[1] and d['state'] == 'Booted'))" "$SIM_NAME"); do
    xcrun simctl io "$CANDIDATE" screenshot --display=$DISPLAY_ID "$PROBE/p.png" >/dev/null 2>&1 || continue
    if screen_is_lit "$PROBE/p.png"; then UDID="$CANDIDATE"; LIT=1; break; fi
  done
  rm -rf "$PROBE"
  if [[ -z "$LIT" ]]; then
    if [[ $DEVICE == duo ]]; then
      echo "error: no booted iPhone Duo simulator has its inner screen on. Boot one, open it flat (unfold it), and run again." >&2
    else
      echo "error: no booted iPhone Duo simulator has its outer screen on. Boot one, fold it, hold it upright, and run again." >&2
    fi
    exit 1
  fi
fi
echo "==> sim $UDID"
if [[ -n "$DISPLAY_ID" ]]; then
  # Not for the Duo: an erase or a restart could fold it again. Install over
  # what is there and load the seed through cfprefsd, which is what holds
  # the save while the simulator is booted.
  xcrun simctl install "$UDID" "$APP"
  xcrun simctl status_bar "$UDID" override --time "9:41" --operatorName "" \
    --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
  xcrun simctl launch "$UDID" "$BID" >/dev/null; sleep 5
  xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
  SEED_TMP=$(mktemp -d)
  xcrun simctl spawn "$UDID" defaults export "$BID" "$SEED_TMP/seed.plist"
  /usr/bin/python3 Tools/screenshots/seed.py "$SEED_TMP/seed.plist"
  xcrun simctl spawn "$UDID" defaults import "$BID" "$SEED_TMP/seed.plist"
  rm -rf "$SEED_TMP"
else
  # Erase first: a signed-in Apple account on the device throws an "Apple Account
  # Verification" alert over the app a few seconds after launch, right into the
  # capture window, and leftover state from previous runs shows up too.
  xcrun simctl shutdown "$UDID" 2>/dev/null || true
  xcrun simctl erase "$UDID"
  xcrun simctl boot "$UDID" 2>/dev/null || true
  sleep 8
  xcrun simctl install "$UDID" "$APP"
  xcrun simctl status_bar "$UDID" override --time "9:41" --operatorName "" \
    --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100

  # One launch so the data container exists, then seed it and drop the prefs
  # cache so the app re-reads what we wrote rather than its own last snapshot.
  xcrun simctl launch "$UDID" "$BID" >/dev/null; sleep 5
  xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
  DATA=$(xcrun simctl get_app_container "$UDID" "$BID" data)
  # cfprefsd goes down BEFORE the write, not after: it holds the domain in memory
  # from that first launch and flushes its own copy over the file on the way out,
  # which silently discards everything seed.py just wrote.
  xcrun simctl spawn "$UDID" launchctl stop com.apple.cfprefsd.xpc.daemon 2>/dev/null || true
  sleep 2
  /usr/bin/python3 Tools/screenshots/seed.py "$DATA/Library/Preferences/$BID.plist"
fi

# Sets the simulator's own language and region (for the Lock Screen shot,
# whose date is the system's), rebooting it only when they change.
# SYS_LANG/SYS_LOCALE keep what it had, given back at the end.
SYS_LANG=""; SYS_LOCALE=""
system_language () { # <language tag> <posix locale>
  local cur
  cur=$(xcrun simctl spawn "$UDID" defaults read -g AppleLanguages 2>/dev/null | sed -n '2p' | tr -d ' ",')
  [[ -z "$SYS_LANG" ]] && { SYS_LANG="${cur:-en-GB}"; SYS_LOCALE=$(xcrun simctl spawn "$UDID" defaults read -g AppleLocale 2>/dev/null || echo en_GB); }
  [[ "$cur" == "$1" && "$(xcrun simctl spawn "$UDID" defaults read -g AppleLocale 2>/dev/null)" == "$2" ]] && return
  xcrun simctl spawn "$UDID" defaults write -g AppleLanguages -array "$1"
  xcrun simctl spawn "$UDID" defaults write -g AppleLocale "$2"
  xcrun simctl shutdown "$UDID"; xcrun simctl boot "$UDID"
  xcrun simctl bootstatus "$UDID" -b >/dev/null
  xcrun simctl status_bar "$UDID" override --time "9:41" --operatorName "" \
    --dataNetwork wifi --wifiMode active --wifiBars 3 \
    --cellularMode active --cellularBars 4 --batteryState discharging --batteryLevel 100
  sleep 5
}

for LANG_CODE in "${LANGS[@]}"; do
  if [[ $ALL -eq 1 ]]; then
    RAW="build/screenshots-raw/$DEVICE/$LANG_CODE"
    FRAMED="$SHOTS_DIR/$(asc_locale "$LANG_CODE")"
  else
    RAW="$OUT/raw"; FRAMED="$OUT/framed"
  fi
  mkdir -p "$RAW" "$FRAMED"

  shot () { # <screen> <name> [category-id] [weapon-id] [KEY=value launch env...]
    # SS_ONLY="multiplayer games": retake just those shots (the rest keep
    # the pictures already there). SS_NOW=2026-12-03: the day the app thinks
    # it is, so an event that ends today doesn't date the shot.
    if [[ -n "${SS_ONLY:-}" && " $SS_ONLY " != *" $2 "* ]]; then return 0; fi
    local extra=()
    for kv in "${@:5}"; do extra+=("SIMCTL_CHILD_$kv"); done
    if [[ -n "${SS_NOW:-}" ]]; then extra+=("SIMCTL_CHILD_SS_NOW=$SS_NOW"); fi
    xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true; sleep 1
    # MW4_PREMIUM=1: no banner and no upsell cards in a store shot
    env SIMCTL_CHILD_MW4_PREMIUM=1 SIMCTL_CHILD_SS_SCREEN="$1" SIMCTL_CHILD_SS_CAT="${3:-}" SIMCTL_CHILD_SS_WEAPON="${4:-}" \
      ${extra[@]+"${extra[@]}"} \
      xcrun simctl launch "$UDID" "$BID" \
        -AppleLanguages "($LANG_CODE)" -AppleLocale "$(posix_locale "$LANG_CODE")" >/dev/null
    # Long enough for the weapon art to come down off the CDN; a half-loaded
    # list of placeholder scopes is the one thing that ruins these shots.
    sleep 12
    xcrun simctl io "$UDID" screenshot ${DISPLAY_ID:+--display=$DISPLAY_ID} "$RAW/$2.png" >/dev/null
    if [[ -n "$EXPECT" ]]; then
      # The Duo screen being captured has to be the lit one, held upright:
      # anything else gives a black image or a sideways one.
      local size
      size="$(sips -g pixelWidth -g pixelHeight "$RAW/$2.png" | awk '/pixel/ {print $2}' | paste -sd x -)"
      if [[ "$size" != "$EXPECT" ]]; then
        echo "error: the Duo's screen is ${size}, expected ${EXPECT}. Hold the simulator upright (portrait) and run again." >&2
        exit 1
      fi
      if ! screen_is_lit "$RAW/$2.png"; then
        echo "error: that Duo screen is off. Open the simulator flat for --duo, fold it for --duo-outer, and run again." >&2
        exit 1
      fi
    fi
    echo "    $2"
  }
  # Lock Screen challenges: the UI test LockScreenShotUITests opens the FINN
  # LMG (partway into its last Special camo, with the seed's Lock Screen card on, so its
  # Live Activity starts), locks the simulator, wakes it on the Lock Screen,
  # clears the system's prompt and notifications, and drops `locked` in a
  # folder here: then the capture, and `done` lets the test finish. simctl
  # can't lock a device; a UI test can. The iPhone set only: no Live
  # Activities on iPad.
  lockshot () { # <name>
    if [[ $DEVICE != iphone ]]; then return 0; fi
    if [[ -n "${SS_ONLY:-}" && " $SS_ONLY " != *" $1 "* ]]; then return 0; fi
    # The Lock Screen's date and the system's prompt are the simulator's own,
    # so it's switched to this language
    system_language "$(asc_locale "$LANG_CODE" | sed 's/^it$/it-IT/')" "$(posix_locale "$LANG_CODE")"
    local sig; sig=$(mktemp -d)
    xcrun simctl terminate "$UDID" "$BID" 2>/dev/null || true
    TEST_RUNNER_SS_LOCK=shot TEST_RUNNER_SS_LANG="$LANG_CODE" TEST_RUNNER_SS_LOCALE="$(posix_locale "$LANG_CODE")" \
    TEST_RUNNER_SS_SIGNAL="$sig" xcodebuild test-without-building -project MW4CamoTracker.xcodeproj \
      -scheme MW4CamoTracker -destination "id=$UDID" -derivedDataPath "$DD-ui" \
      -only-testing:MW4CamoTrackerUITests/LockScreenShotUITests >"$sig/test.log" 2>&1 &
    local test=$! i
    for i in $(seq 1 240); do [[ -f "$sig/locked" ]] && break; sleep 1; done
    if [[ ! -f "$sig/locked" ]]; then
      kill $test 2>/dev/null || true
      echo "error: the Lock Screen test never locked the simulator (log: $sig/test.log)" >&2; exit 1
    fi
    xcrun simctl io "$UDID" screenshot "$RAW/$1.png" >/dev/null 2>&1
    touch "$sig/done"
    wait $test || { echo "error: the Lock Screen test failed (log: $sig/test.log)" >&2; exit 1; }
    rm -rf "$sig"
    echo "    $1"
  }
  # Where the Tac Map shot is framed: zoom (times the whole-map fit), then
# the centre, so the city fills it rather than the out-of-bounds edge
if [[ $DEVICE == ipad ]]; then MAP_VIEW="1.8,0.52,0.56"; else MAP_VIEW="3.0,0.52,0.62"; fi
  echo "==> capture [$LANG_CODE]"
  shot multiplayer multiplayer
  shot games       games             # the game picker, every game
  lockshot lockscreen                # the Live Activity on the Lock Screen
  shot hajin       dmzmap  "" "" SS_HAJIN=map "SS_MAP_VIEW=$MAP_VIEW"  # the Tac Map, on the city
  shot hajin       scan    "" "" SS_GRID_INTRO=1                  # Read your stash
  shot stats       stats
  shot multiplayer weapon   "" 3    # Kastov 762 detail
  shot multiplayer icons   "" "" SS_CUSTOMISE=1 SS_APP_ICONS=1  # camo app icons
  shot widgets     widgets           # the widgets, as on a Home Screen
  shot multiplayer category 0 ""    # Assault Rifles list

  echo "==> frame [$LANG_CODE, $DEVICE] -> $FRAMED"
  if [[ -n "${SS_ONLY:-}" ]]; then
    # Frame only the retaken shots, into a side folder, then move them in
    ONLY_RAW="$RAW-only"; ONLY_OUT="$RAW-only-framed"
    rm -rf "$ONLY_RAW" "$ONLY_OUT"; mkdir -p "$ONLY_RAW" "$ONLY_OUT"
    for n in $SS_ONLY; do cp "$RAW/$n.png" "$ONLY_RAW/"; done
    SS_DEVICE="$DEVICE" swift Tools/screenshots/frame.swift "$ONLY_RAW" "$ONLY_OUT" "$LANG_CODE"
    i=1
    for n in multiplayer games lockscreen dmzmap scan stats weapon icons widgets category; do
      if [[ $n == lockscreen && $DEVICE != iphone ]]; then continue; fi
      if [[ -f "$ONLY_OUT/$n.png" ]]; then
        if [[ $ALL -eq 1 ]]; then mv "$ONLY_OUT/$n.png" "$FRAMED/${SHOT_PREFIX}$(printf %02d $i)_$n${SHOT_SUFFIX}.png"; else mv "$ONLY_OUT/$n.png" "$FRAMED/$n.png"; fi
      fi
      i=$((i + 1))
    done
    continue
  fi
  SS_DEVICE="$DEVICE" swift Tools/screenshots/frame.swift "$RAW" "$FRAMED" "$LANG_CODE"

  if [[ $ALL -eq 1 ]]; then
    # Numbered 01, 02 ... so ten or more still sort in order (fastlane
    # uploads them by name); the iPad set has no Lock Screen shot, so its
    # numbers close up behind it
    i=1
    for n in multiplayer games lockscreen dmzmap scan stats weapon icons widgets category; do
      if [[ -f "$FRAMED/$n.png" ]]; then
        mv "$FRAMED/$n.png" "$FRAMED/${SHOT_PREFIX}$(printf %02d $i)_$n${SHOT_SUFFIX}.png"
        i=$((i + 1))
      fi
    done
  fi
done

# Give the simulator back the language it had before the Lock Screen shots
if [[ -n "$SYS_LANG" ]]; then system_language "$SYS_LANG" "$SYS_LOCALE"; fi

echo "==> done"

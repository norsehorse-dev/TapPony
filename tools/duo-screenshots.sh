#!/usr/bin/env bash
# iPhone Duo App Store screenshots, straight into fastlane/screenshots/<locale>/. Taken from
# RelayPony's tools/appstore-screenshots.sh.
#
# Usage: tools/duo-screenshots.sh outer|inner [lang ...]     (default: all seven languages)
#
#   outer  1398 x 2034. Restarts the Duo simulator first: a restarted Duo is folded, and nothing
#          else can fold it.
#   inner  2853 x 2007. Runs on a Duo that is already booted and open, and restarts nothing: open
#          it by hand in Device Hub first and leave it on its side.
#
# Run `fastlane screenshots` before this, not after: it clears the whole screenshots folder.
# SIM_DUO names the simulator. DUO_DISPLAY=<id> overrides the display picked (simctl --display).
set -euo pipefail

KIND="${1:-}"
case "$KIND" in
  outer|inner) shift ;;
  *) echo "usage: tools/duo-screenshots.sh outer|inner [lang ...]" >&2; exit 2 ;;
esac

cd "$(dirname "$0")/.."
BUNDLE=com.tappony.app
DERIVED=build/DerivedData
APP="$DERIVED/Build/Products/Debug-iphonesimulator/TapPony.app"
SIM_DUO="${SIM_DUO:-iPhone Duo}"
SCREENS="scan profile rules tags history"
LANGS="${*:-en de es fr pt-BR ru zh-Hans}"

store_locale() {
  case "$1" in
    en) echo en-US ;; de) echo de-DE ;; es) echo es-ES ;; fr) echo fr-FR ;;
    pt-BR) echo pt-BR ;; ru) echo ru ;; zh-Hans) echo zh-Hans ;;
    *) echo "unknown language: $1" >&2; exit 1 ;;
  esac
}

region_locale() {
  case "$1" in
    en) echo en_US ;; de) echo de_DE ;; es) echo es_ES ;; fr) echo fr_FR ;;
    pt-BR) echo pt_BR ;; ru) echo ru_RU ;; zh-Hans) echo zh_CN ;;
  esac
}

for lang in $LANGS; do store_locale "$lang" >/dev/null; done

UDID=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
want = sys.argv[1]
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for d in devices:
        if "iOS" in runtime and d["name"] == want:
            print(d["udid"]); sys.exit(0)
sys.exit("no available simulator named %r (xcrun simctl list devices)" % want)
' "$SIM_DUO")

if [ "$KIND" = inner ] && ! xcrun simctl list devices | grep -F "$UDID" | grep -q Booted; then
  echo "$SIM_DUO is not booted. Open it in Device Hub, unfold it, turn it on its side, then run this again." >&2
  exit 1
fi

echo "building TapPony for the simulator"
xcodebuild -project TapPony.xcodeproj -scheme TapPony -configuration Debug \
  -destination "generic/platform=iOS Simulator" -derivedDataPath "$DERIVED" build -quiet

if [ "$KIND" = outer ]; then
  xcrun simctl shutdown "$UDID" 2>/dev/null || true
  xcrun simctl boot "$UDID"
  xcrun simctl bootstatus "$UDID" -b >/dev/null
fi

pixels() {
  sips -g pixelWidth -g pixelHeight "$1" | awk '/pixelWidth/ {w=$2} /pixelHeight/ {h=$2} END {print w, h}'
}

# The Duo has two displays and simctl won't pick one. Asked without --display, it lists them as
# "--display=<id>  <name> <width>x<height>".
pick_display() {
  local listing sizes
  listing=$(xcrun simctl io "$UDID" screenshot --type png "$(mktemp).png" 2>&1 >/dev/null || true)
  if [ "$KIND" = outer ]; then sizes=' 1398x2034'; else sizes=' (2007x2853|2853x2007|2006x2852|2852x2006)'; fi
  printf '%s\n' "$listing" | grep -E "$sizes" | sed -n 's/.*--display=\([^ ]*\) .*/\1/p' | head -n 1
}

DISPLAY_ID="${DUO_DISPLAY:-$(pick_display || true)}"
DISPLAY_ARGS=()
if [ -n "$DISPLAY_ID" ]; then
  DISPLAY_ARGS=(--display="$DISPLAY_ID")
  echo "$KIND: capturing display $DISPLAY_ID"
fi

# The inner capture comes back on its side and a pixel short each way, so it is turned upright and
# brought to the exact size App Store Connect wants.
fix_shot() {
  local file="$1" w h
  read -r w h < <(pixels "$file")
  if [ "$KIND" = outer ]; then
    if [ "$w" != 1398 ] || [ "$h" != 2034 ]; then
      echo "$file is ${w}x${h}, not 1398x2034. The Duo has to be folded for the outer set." >&2
      rm -f "$file"; exit 1
    fi
    return
  fi
  if [ "$h" -gt "$w" ]; then
    sips -r 90 "$file" >/dev/null
    read -r w h < <(pixels "$file")
  fi
  if [ "$w" -lt 2850 ] || [ "$h" -lt 2005 ]; then
    echo "$file is ${w}x${h}, not the inner display (about 2853x2007)." >&2
    echo "Open the Duo in Device Hub and leave it on its side. If it is open, try DUO_DISPLAY=<id>." >&2
    rm -f "$file"; exit 1
  fi
  sips -z 2007 2853 "$file" >/dev/null
}

xcrun simctl ui "$UDID" appearance dark
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 \
  --wifiMode active --wifiBars 3 --cellularMode active --cellularBars 4 --operatorName ""
xcrun simctl install "$UDID" "$APP"
LAUNCH_ERR="$(mktemp)"

for lang in $LANGS; do
  dir="fastlane/screenshots/$(store_locale "$lang")"
  mkdir -p "$dir"
  n=1
  for screen in $SCREENS; do
    xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
    launched=0
    for _ in 1 2 3 4 5; do
      # The first launch after a boot can fail.
      if xcrun simctl launch "$UDID" "$BUNDLE" -AppleLanguages "($lang)" -AppleLocale "$(region_locale "$lang")" \
        -demoScreen "$screen" -seedDemo >/dev/null 2>"$LAUNCH_ERR"; then
        launched=1; break
      fi
      sleep 5
    done
    if [ "$launched" != 1 ]; then cat "$LAUNCH_ERR" >&2; exit 3; fi
    sleep 4
    file="$dir/duo-$KIND-0${n}_$screen.png"
    xcrun simctl io "$UDID" screenshot --type png ${DISPLAY_ARGS[@]+"${DISPLAY_ARGS[@]}"} "$file" >/dev/null
    fix_shot "$file"
    echo "$file"
    n=$((n + 1))
  done
done

xcrun simctl terminate "$UDID" "$BUNDLE" 2>/dev/null || true
xcrun simctl status_bar "$UDID" clear

#!/bin/sh
# Takes the README screenshots in the simulator and frames them into docs/screenshots.
#
# Needs a Debug build for the simulator (launch arguments only work in Debug builds):
#   xcodegen generate
#   DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project FlykType.xcodeproj \
#     -scheme FlykType -destination 'platform=iOS Simulator,name=flykUI iPhone 16 Pro' \
#     -derivedDataPath build/DerivedData build
#
# Uses two simulators named "flykUI iPhone 16 Pro" and "flykUI iPhone 18 Pro Max" (booted if
# needed). Launch arguments set the theme, key style and language for each shot without saving
# them. Raw captures go to build/screenshots/raw; framed images to docs/screenshots, made by
# Tools/frame_screenshots.swift.
#
# Usage: Tools/make_screenshots.sh [--frame-only]
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
APP="$ROOT/build/DerivedData/Build/Products/Debug-iphonesimulator/FlykType.app"
RAW="$ROOT/build/screenshots/raw"
BUNDLE=app.flyktype.ios

udid_for() {
    xcrun simctl list devices available | grep -F "$1 (" | head -1 | sed -E 's/.*\(([0-9A-F-]{36})\).*/\1/'
}

prepare() {
    udid=$1
    xcrun simctl boot "$udid" 2>/dev/null || true
    xcrun simctl bootstatus "$udid" -b >/dev/null
    xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
    xcrun simctl install "$udid" "$APP"
}

# shot <name> <udid> <light|dark> <launch arguments...>
shot() {
    name=$1 udid=$2 appearance=$3
    shift 3
    xcrun simctl terminate "$udid" "$BUNDLE" 2>/dev/null || true
    xcrun simctl ui "$udid" appearance "$appearance"
    xcrun simctl launch "$udid" "$BUNDLE" "$@" >/dev/null
    sleep 5
    xcrun simctl io "$udid" screenshot --type=png "$RAW/$name.png" >/dev/null 2>&1
    echo "captured $name"
}

if [ "${1:-}" != "--frame-only" ]; then
    [ -d "$APP" ] || { echo "No Debug build at $APP; build it first (see the top of this script)." >&2; exit 1; }
    mkdir -p "$RAW"
    PRO=$(udid_for "flykUI iPhone 16 Pro")
    MAX=$(udid_for "flykUI iPhone 18 Pro Max")
    [ -n "$PRO" ] && [ -n "$MAX" ] || { echo "Missing the flykUI simulators." >&2; exit 1; }
    prepare "$PRO"
    prepare "$MAX"

    shot joined-dark "$PRO" dark -flykPlayground YES -flykTheme kowhai -flykKeyStyle joined \
        -flykPlaygroundText "Kia ora, see you at the " -flykPlaygroundTaps "bwacj "
    shot outline-free "$PRO" dark -flykPlayground YES -flykTheme pounamu -flykKeyStyle outlineFree \
        -flykPlaygroundText "Ka pai! The hui starts at " -flykPlaygroundTaps "nkon "
    shot russian-light "$PRO" light -flykPlayground YES -flykTheme kowhai -flykKeyStyle separate -flykLanguage ru-RU \
        -flykPlaygroundText "Привет! Встретимся завтра на " -flykPlaygroundTaps "пляде "
    # Start the emoji panel without the simulator's recent emoji (this only touches the flykUI
    # simulator's copy of the app's shared folder).
    group=$(xcrun simctl get_app_container "$PRO" "$BUNDLE" groups | awk 'NR == 1 {print $2}') || group=
    if [ -n "$group" ]; then
        rm -f "$group/RecentEmoji.json"
    else
        echo "warning: couldn't find the app's shared folder; the emoji shot keeps any recent emoji" >&2
    fi
    shot emoji "$PRO" dark -flykPlayground YES -flykTheme kowhai -flykKeyStyle joined -flykEmojiPanel YES \
        -flykPlaygroundText "Kia ora! Fish and chips at the beach tonight "
    shot quick-inserts "$PRO" light -flykPlayground YES -flykTheme kowhai -flykKeyStyle joined -flykSampleQuickInserts YES \
        -flykQuickInsertStrip YES -flykPlaygroundText "Sure, you can reach me on "
    shot look "$PRO" dark -flykTab look -flykTheme kowhai -flykKeyStyle joined
    shot pro-max "$MAX" dark -flykPlayground YES -flykTheme kowhai -flykKeyStyle joined \
        -flykPlaygroundText "Kia ora! The weather looks good for a swim at the " -flykPlaygroundTaps "bwacj "
fi

swift "$ROOT/Tools/frame_screenshots.swift" "$RAW" "$ROOT/docs/screenshots" "$ROOT/Assets/Fonts"

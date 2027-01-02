#!/usr/bin/env bash
# bash Support/ci/whale-screenshots.sh <build-for-testing device UDID>
set -euo pipefail
reference=${1:?Missing simulator UDID}
out=build/screenshots
mkdir -p "$out"

# Reuse the exact Debug product. Do not install into, erase or shut down the source device.
app=$(python3 - <<'PY'
import pathlib
base = pathlib.Path.home() / "Library/Developer/Xcode/DerivedData"
apps = base.glob("GameMate-*/Build/Products/Debug-iphonesimulator/GameMate.app")
print(max((p for p in apps if (p / "GameMate").is_file()), key=lambda p:(p / "GameMate").stat().st_mtime))
PY
)
bundle=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$app/Info.plist")
spec=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for device in devices:
        if device["udid"].lower() == sys.argv[1].lower():
            print(device["deviceTypeIdentifier"], runtime)
            sys.exit(0)
sys.exit("Source simulator unavailable")' "$reference")
read -r model runtime <<< "$spec"
device=$(xcrun simctl create "Whale-Preview-$$" "$model" "$runtime")
[[ "$device" =~ ^[0-9a-fA-F-]{36}$ && "$device" != "$reference" ]]
cleanup() {
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device" >/dev/null 2>&1 || true
}
trap cleanup EXIT
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 || true
container=$(xcrun simctl get_app_container "$device" "$bundle" data)
export SIMCTL_CHILD_WHALE_PREVIEW_DEVICE="$device"

capture() {
    local index="$1" page="$2" tab="$3"
    shift 3
    local appearance=light
    if [[ "$page" == *-dark ]]; then appearance=dark; fi
    echo "Whale preview $index $page ($appearance) $(date +%T)"
    SIMCTL_CHILD_WHALE_PAGE="$page" xcrun simctl launch --terminate-running-process "$device" "$bundle" \
        -whalePreview -startTab "$tab" -appearance "$appearance" -seedDiscoverDemo -mockWeather \
        -AppleLanguages '(zh-Hans)' -AppleLocale zh_CN "$@"
    for ((waited=0; waited<100; ++waited)); do
        if [[ -s "$container/tmp/whale-$page.error" ]]; then
            cat "$container/tmp/whale-$page.error" >&2
            return 0
        fi
        if [[ -s "$container/tmp/whale-$page.ready" ]]; then
            sleep 2
            xcrun simctl io "$device" screenshot --type=png "$out/$index-$page.png"
            test -s "$out/$index-$page.png"
            return 0
        fi
        sleep 1
    done
    echo "No native preview readiness marker for $page" >&2
    return 0
}
capture 01 home home
capture 02 discover discover
capture 03 chat whale
capture 04 actions actions
capture 05 notes notes -seedFootprintDemo
capture 09 voice home
capture 10 confirm whale
capture 12 chat-dark whale
capture 07 library home
capture 16 work actions
capture 08 settings notes -startSegment review -openSettings
capture 14 journal-list notes -startSegment diary
capture 15 library-tab notes -startSegment knowledge
capture 06 diary notes
capture 11 report home
capture 13 home-dark home
files=("$out"/*.png)
echo "Screenshots saved: ${#files[@]}/16"
[[ ${#files[@]} -eq 16 ]]

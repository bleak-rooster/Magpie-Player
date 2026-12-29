#!/usr/bin/env bash
# C-I1 (G0): tests only ever run on a simulator of their own, "Magpie Tests" (iPhone 18 Pro, iOS 27.0).
# Prints its UDID, creating it first if it is missing and booting it (round 47 R1). Never touches, erases or boots any
# other simulator: the owner's simulators may be signed in to real servers, and hosted tests launch the real app.
# Round 32 I2 (D453): `--ipad` does the same for "Magpie Tests iPad" (iPad Pro 11-inch (M5), iOS 27.0).
# Round 32 T5 (D490): `--tv` does the same for "Magpie TV Tests" (Apple TV 4K (3rd generation) (at 1080p), tvOS 27.0),
# the only destination scripts/test-tv.sh uses.
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

name="Magpie Tests"
devtype="com.apple.CoreSimulator.SimDeviceType.iPhone-18-Pro"
runtime="com.apple.CoreSimulator.SimRuntime.iOS-27-0"
case "${1:-}" in
  "") ;;
  --ipad)
    name="Magpie Tests iPad"
    devtype="com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB" ;;
  --tv)
    name="Magpie TV Tests"
    devtype="com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-1080p"
    runtime="com.apple.CoreSimulator.SimRuntime.tvOS-27-0" ;;
  *) echo "usage: $0 [--ipad | --tv]" >&2; exit 2 ;;
esac

udid="$(xcrun simctl list devices -j | /usr/bin/python3 -c '
import json, sys
name, runtime = sys.argv[1], sys.argv[2]
devices = json.load(sys.stdin)["devices"].get(runtime, [])
match = [d["udid"] for d in devices if d["name"] == name and d.get("isAvailable", True)]
print(match[0] if match else "")
' "$name" "$runtime")"

if [ -z "$udid" ]; then
  udid="$(xcrun simctl create "$name" "$devtype" "$runtime")"
  echo "created simulator \"$name\" ($udid)" >&2
fi
# Round 47 R1: boot it (if it isn't) and wait until it has finished booting before handing it over. xcodebuild boots a
# shut-down simulator itself, but can start the tests while the system is still settling (AppWindowsTests failed 2 of
# 5 on a freshly booted simulator and passed on a warm one). Its chatter stays off stdout, which
# carries only the UDID.
xcrun simctl bootstatus "$udid" -b >/dev/null
echo "$udid"

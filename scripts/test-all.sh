#!/usr/bin/env bash
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
here="$(dirname "$0")"
"$here/check-writes.sh"   # G1: no write verbs outside LidarrWriteGate
"$here/check-writes-selftest.sh"   # round 12 L1: planted spellings are caught
"$here/test-app-selftest.sh"   # round 32 I2: test-app.sh passes only test filters (G0)
"$here/test-tv-selftest.sh"   # round 32 T5: test-tv.sh too, on "Magpie TV Tests" only (G0)
"$here/test-packages.sh"
"$here/test-app.sh"
"$here/test-packages.sh" --tvos-build   # round 32 T0/T5: the modules the TV links build for tvOS
"$here/test-tv.sh"   # round 32 T5 (D490): the Apple TV app's tests
# B1 (D120): the optimised builds too; a Release-only miscompile shipped in build 14.
"$here/test-packages.sh" --release
"$here/test-app.sh" --release
"$here/test-tv.sh" --release

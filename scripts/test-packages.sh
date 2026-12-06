#!/usr/bin/env bash
set -euo pipefail
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
cd "$(dirname "$0")/../Packages/MagpieKit"
# B1 (D120): `--release` runs the package suite optimised (`-c release`, testability on), as TestFlight builds it.
if [ "${1:-}" = "--release" ]; then
  exec swift test -c release -Xswiftc -enable-testing --skip 'IT$|IT/'
fi
# Round 32 T0 (D454): `--tvos-build` builds the modules the Apple TV app links for the tvOS Simulator (no tests run
# there: the package suites run on macOS). Never the write-capable modules (PD10).
if [ "${1:-}" = "--tvos-build" ]; then
  dd="${MAGPIE_TVOS_DD:-$(pwd)/.build/tvos-build}"
  for scheme in MagpieCore NavidromeKit Playback DesignSystem Browse TVCore MagpieTransfer; do
    echo "tvOS build: $scheme"
    xcodebuild build -scheme "$scheme" -destination 'generic/platform=tvOS Simulator' -derivedDataPath "$dd" -quiet
  done
  echo "tvOS build: all modules built"
  exit 0
fi
if [ "${MAGPIE_IT:-}" = "1" ]; then
  # Dev-stack integration suites share test artists on the one dev Lidarr: run them one at a time,
  # after the rest of the package tests (which may run in parallel).
  swift test --skip 'IT$|IT/'
  swift test --filter 'IT$|IT/' --no-parallel
else
  swift test
fi

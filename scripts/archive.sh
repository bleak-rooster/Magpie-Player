#!/usr/bin/env bash
# Archive Magpie for TestFlight (docs/TESTFLIGHT.md).
#
#   scripts/archive.sh --team TEAMID [--build N] [--no-carplay] [--upload [--skip-release-tests]] [--out DIR]
#   scripts/archive.sh --unsigned [--build N] [--no-carplay] [--out DIR]
#   scripts/archive.sh --platform tvos (--team TEAMID | --unsigned) [--build N] [--upload [--skip-release-tests]] [--out DIR]
#
#   --platform P   ios (the default: the iPhone and iPad app, scheme Magpie) or tvos (the Apple TV app, scheme MagpieTV,
#                  generic/platform=tvOS; same bundle id, so it lands in the same app record: docs/TESTFLIGHT.md).
#                  Round 32 T5 (D489): the TV build is signed while archiving, automatically, so its iCloud key-value
#                  entitlement is carried; --carplay and --no-carplay don't apply. Default --out build/testflight-tvos.
#   --sign-at-export  tvOS only, a fallback: archive unsigned and let the export sign it for App Store Connect (as the
#                  phone's --no-carplay build), for when Xcode can't make the archive-time profile (it wants an Apple
#                  TV registered to the team). That build carries no key-value entitlement: the TV can't offer the
#                  iPhone's settings until a build signed the normal way.
#   --team TEAMID  Apple Developer team id (10 characters; Xcode › Settings › Accounts). Or set MAGPIE_TEAM_ID.
#   --build N      CFBundleVersion, must go up with every upload. Or set MAGPIE_BUILD_NUMBER. Default 1, except
#                  with --upload, which needs it given (a repeated build number is rejected after the upload).
#   --no-carplay   Sign without the CarPlay audio entitlement (the app isn't offered in the car). CarPlay is the
#                  default since Apple granted it to the team (2026-11-05). --carplay is still accepted.
#   --upload       Send the build to App Store Connect with the account signed in to Xcode.
#                  Without it, an .ipa is exported to DIR/export for Xcode Organizer or Transporter.
#                  B1 (D120): an upload first runs the package and hosted suites in the optimised Release
#                  configuration (scripts/test-packages.sh --release, scripts/test-app.sh --release) and stops if
#                  either fails: build 14's Home bug showed only in Release.
#   --skip-release-tests  Upload without those Release runs (only when they passed on this commit already).
#   --unsigned     Archive with signing off (no team, no export). For checking the build only.
#   --out DIR      Where the archive and export go. Default build/testflight.
#
# Signing is automatic (Xcode makes or fetches the profiles: -allowProvisioningUpdates). No credentials
# are read, stored or passed here: uploads use the Apple ID signed in to Xcode.
set -euo pipefail
cd "$(dirname "$0")/.."

die() { echo "archive.sh: $*" >&2; exit 1; }

team="${MAGPIE_TEAM_ID:-}"
build="${MAGPIE_BUILD_NUMBER:-}"
carplay=yes
upload=no
skip_release_tests=no
unsigned=no
out=""
platform=ios
carplay_given=no
sign_at_export=no
while [ $# -gt 0 ]; do
  case "$1" in
    --team) [ $# -ge 2 ] || die "--team needs a team id"; team="$2"; shift 2 ;;
    --build) [ $# -ge 2 ] || die "--build needs a number"; build="$2"; shift 2 ;;
    --carplay) carplay=yes; carplay_given=yes; shift ;;
    --no-carplay) carplay=no; carplay_given=yes; shift ;;
    --platform) [ $# -ge 2 ] || die "--platform needs ios or tvos"; platform="$2"; shift 2 ;;
    --sign-at-export) sign_at_export=yes; shift ;;
    --upload) upload=yes; shift ;;
    --skip-release-tests) skip_release_tests=yes; shift ;;
    --unsigned) unsigned=yes; shift ;;
    --out) [ $# -ge 2 ] || die "--out needs a directory"; out="$2"; shift 2 ;;
    -h|--help) sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "unknown option $1 (see --help)" ;;
  esac
done

case "$platform" in
  ios)
    [ "$sign_at_export" = no ] || die "--sign-at-export is for --platform tvos"
    [ -n "$out" ] || out="build/testflight" ;;
  tvos)
    [ "$carplay_given" = no ] || die "--carplay and --no-carplay are for the iPhone app; the TV app has no car"
    [ -n "$out" ] || out="build/testflight-tvos" ;;
  *) die "--platform must be ios or tvos (got '$platform')" ;;
esac

if [ -z "$build" ]; then
  [ "$upload" = no ] || die "--upload needs --build N (higher than the last upload; e.g. --build $(git rev-list --count HEAD 2>/dev/null || echo 2))"
  build=1
fi
[[ "$build" =~ ^[1-9][0-9]{0,8}(\.[0-9]{1,4}){0,2}$ ]] || die "--build must be a number such as 1, 2 or 1.0.3 (got '$build')"
if [ "$unsigned" = yes ]; then
  [ "$upload" = no ] || die "--upload needs a signed build; drop --unsigned"
else
  [ -n "$team" ] || die "no team id. Pass --team TEAMID (Xcode › Settings › Accounts › your team, or developer.apple.com › Membership details), or set MAGPIE_TEAM_ID"
  [[ "$team" =~ ^[A-Z0-9]{10}$ ]] || die "team id should be 10 capital letters or digits (got '$team')"
fi

# B1 (D120): what goes to TestFlight is the Release build, so its tests run in Release before an upload.
if [ "$upload" = yes ] && [ "$skip_release_tests" = no ]; then
  echo "archive.sh: running the Release test legs before the upload (--skip-release-tests to skip)"
  scripts/test-packages.sh --release || die "the package suite failed in Release; not uploading"
  if [ "$platform" = tvos ]; then
    scripts/test-tv.sh --release || die "the TV suite failed in Release; not uploading"
  else
    scripts/test-app.sh --release || die "the hosted suite failed in Release; not uploading"
  fi
fi

# Full Xcode, not the Command Line Tools: DEVELOPER_DIR if set, else /Applications/Xcode.app, else xcode-select.
if [ -z "${DEVELOPER_DIR:-}" ]; then
  if [ -d /Applications/Xcode.app/Contents/Developer ]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  else
    DEVELOPER_DIR="$(xcode-select -p 2>/dev/null || true)"
    export DEVELOPER_DIR
  fi
fi
case "$DEVELOPER_DIR" in
  ""|*CommandLineTools*) die "full Xcode not found (DEVELOPER_DIR='$DEVELOPER_DIR'). Install Xcode, then export DEVELOPER_DIR=/path/to/Xcode.app/Contents/Developer or run: sudo xcode-select -s /Applications/Xcode.app" ;;
esac
[ -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ] || die "no xcodebuild in DEVELOPER_DIR=$DEVELOPER_DIR"
command -v xcodegen >/dev/null || die "xcodegen not found (brew install xcodegen)"

# testflight (--no-carplay): App/MagpieNoCarPlay.entitlements (MAGPIE_CARPLAY=NO).
# testflight-carplay (default): App/Magpie.entitlements (MAGPIE_CARPLAY=YES, the project default).
settings=(CURRENT_PROJECT_VERSION="$build")
if [ "$carplay" = yes ]; then settings+=(MAGPIE_CARPLAY=YES); else settings+=(MAGPIE_CARPLAY=NO); fi
# Signed builds: the default variant is archived unsigned and signed once, for App Store Connect, by the export
# (automatic signing makes the App Store profile; no registered device needed; its entitlements file is empty).
# The CarPlay variant is signed while archiving so its entitlement is carried, which needs a development profile,
# so at least one device registered to the team (docs/TESTFLIGHT.md step 3).
if [ "$unsigned" = yes ]; then
  settings+=(CODE_SIGNING_ALLOWED=NO)
elif [ "$carplay" = yes ]; then
  settings+=(DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic)
else
  settings+=(DEVELOPMENT_TEAM="$team" CODE_SIGNING_ALLOWED=NO)
fi

archive="$out/Magpie.xcarchive"
rm -rf "$archive"
mkdir -p "$out"

xcodegen generate --quiet

# Round 32 T5 (D489): the Apple TV app. Signed while archiving (automatic, -allowProvisioningUpdates) so the
# key-value entitlement (TV/MagpieTV.entitlements) is carried; then exported or uploaded as the phone's is.
if [ "$platform" = tvos ]; then
  settings=(CURRENT_PROJECT_VERSION="$build")
  if [ "$unsigned" = yes ]; then
    settings+=(CODE_SIGNING_ALLOWED=NO)
  elif [ "$sign_at_export" = yes ]; then
    echo "archive.sh: --sign-at-export: this TV build carries no iCloud key-value entitlement" >&2
    settings+=(DEVELOPMENT_TEAM="$team" CODE_SIGNING_ALLOWED=NO)
  else
    settings+=(DEVELOPMENT_TEAM="$team" CODE_SIGN_STYLE=Automatic)
  fi
  xcodebuild -project Magpie.xcodeproj -target MagpieTV -configuration Release -sdk appletvos -showBuildSettings \
    "${settings[@]}" 2>/dev/null | awk -F' = ' '$1 ~ /^ *CODE_SIGN_ENTITLEMENTS$/ {print $2}' > "$out/entitlements-path"
  echo "archive.sh: tvOS, Release, build $build, entitlements $(cat "$out/entitlements-path")"
  provisioning=()
  [ "$unsigned" = yes ] || [ "$sign_at_export" = yes ] || provisioning=(-allowProvisioningUpdates)
  xcodebuild archive -project Magpie.xcodeproj -scheme MagpieTV -configuration Release \
    -destination 'generic/platform=tvOS' -archivePath "$archive" ${provisioning[@]+"${provisioning[@]}"} \
    "${settings[@]}" -quiet || {
    [ "$unsigned" = yes ] || echo "archive.sh: TV archive failed. If it says \"Your team has no devices\" or names a missing profile, see docs/TESTFLIGHT.md (Apple TV): register the Apple TV, or use --sign-at-export." >&2
    exit 1
  }
fi
if [ "$platform" = ios ]; then
xcodebuild -project Magpie.xcodeproj -target Magpie -configuration Release -sdk iphoneos -showBuildSettings \
  "${settings[@]}" 2>/dev/null | awk -F' = ' '$1 ~ /^ *CODE_SIGN_ENTITLEMENTS$/ {print $2}' > "$out/entitlements-path"
echo "archive.sh: Release, build $build, CarPlay $carplay, entitlements $(cat "$out/entitlements-path")"

provisioning=()
[ "$unsigned" = yes ] || [ "$carplay" = no ] || provisioning=(-allowProvisioningUpdates)
xcodebuild archive -project Magpie.xcodeproj -scheme Magpie -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$archive" ${provisioning[@]+"${provisioning[@]}"} \
  "${settings[@]}" -quiet || {
  [ "$carplay" = no ] || echo "archive.sh: archive failed. If it says \"Your team has no devices\", register your iPhone first (docs/TESTFLIGHT.md step 3)." >&2
  exit 1
}
fi
echo "archive.sh: archived to $archive"
[ "$unsigned" = no ] || exit 0

destination=export
[ "$upload" = no ] || destination=upload
options="$out/ExportOptions.plist"
cat > "$options" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>app-store-connect</string>
	<key>destination</key>
	<string>$destination</string>
	<key>teamID</key>
	<string>$team</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>uploadSymbols</key>
	<true/>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
</dict>
</plist>
PLIST

xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" -exportOptionsPlist "$options" \
  -allowProvisioningUpdates
if [ "$upload" = yes ]; then
  echo "archive.sh: uploaded build $build. App Store Connect › TestFlight shows it after processing (often 5–30 min)."
else
  echo "archive.sh: exported $(ls "$out"/export/*.ipa 2>/dev/null | head -1). Upload it with Transporter, or use --upload."
fi

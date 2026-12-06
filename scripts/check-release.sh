#!/usr/bin/env bash
# T1: what a TestFlight build must look like, checked without an Apple account. Archives Release twice
# with signing off (scripts/archive.sh --unsigned): "testflight" (--no-carplay) and the default
# "testflight-carplay". Then checks the built Info.plist (versions, ATS, export compliance, background
# audio, icon), the privacy manifest, and which entitlements each variant would be signed with.
set -euo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")/.."

out="build/check-release"
rm -rf "$out"
fails=0
fail() { echo "FAIL: $*" >&2; fails=$((fails + 1)); }
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2>/dev/null; }
# Round 30 C (D410): $1, an entitlements file, gains no App Group or keychain access group.
d410_groups() {
  local key
  for key in com.apple.security.application-groups keychain-access-groups; do
    pb "$key" "$1" >/dev/null && fail "$1 gains $key (D410: the data and sign-in would not carry over)"
  done
  return 0
}

# Round 32 C1 (owner, 2026-12-06, Q1; D429): $2, an entitlements file, keeps the settings snapshot in iCloud's
# key-value store under the app's own identifier, and names no iCloud container or service beyond it (settings only).
kvs_want='$(TeamIdentifierPrefix)$(CFBundleIdentifier)'
kvs_ok() {
  [ "$(pb com.apple.developer.ubiquity-kvstore-identifier "$2")" = "$kvs_want" ] \
    || fail "$1 lacks com.apple.developer.ubiquity-kvstore-identifier = $kvs_want (D429)"
  local key
  for key in com.apple.developer.icloud-container-identifiers com.apple.developer.icloud-services \
             com.apple.developer.ubiquity-container-identifiers; do
    pb "$key" "$2" >/dev/null && fail "$1 gains $key (D429: iCloud holds the settings snapshot only)"
  done
  return 0
}

# The one place the version literal lives is project.yml; the archive must carry exactly that.
want_version="$(awk -F'"' '/^ *MARKETING_VERSION:/ {print $2; exit}' project.yml)"
[ -n "$want_version" ] || fail "MARKETING_VERSION not found in project.yml"

check_variant() {
  local variant="$1" carplay="$2"
  local archive="$out/$variant/Magpie.xcarchive"
  local app="$archive/Products/Applications/Magpie.app"
  local plist="$app/Info.plist"
  echo "== $variant"
  [ -f "$plist" ] || { fail "$variant: no Info.plist in $app"; return; }

  plutil -lint "$plist" >/dev/null || fail "$variant: Info.plist does not lint"
  [ "$(pb CFBundleShortVersionString "$plist")" = "$want_version" ] || fail "$variant: CFBundleShortVersionString is not $want_version"
  [ "$(pb CFBundleVersion "$plist")" = "7" ] || fail "$variant: CFBundleVersion is not the --build number (7)"
  [ "$(pb CFBundleIdentifier "$plist")" = "com.bleak-rooster.magpie" ] || fail "$variant: bundle id"
  # R21 (D166): installs on iOS 26.0 and newer.
  [ "$(pb MinimumOSVersion "$plist")" = "26.0" ] || fail "$variant: MinimumOSVersion is not 26.0"
  [ "$(pb NSAppTransportSecurity:NSAllowsArbitraryLoads "$plist")" = "true" ] || fail "$variant: Release lacks NSAllowsArbitraryLoads"
  for k in NSAllowsLocalNetworking NSAllowsArbitraryLoadsInWebContent NSAllowsArbitraryLoadsForMedia; do
    pb "NSAppTransportSecurity:$k" "$plist" >/dev/null && fail "$variant: $k present (iOS would ignore arbitrary loads)"
  done
  [ "$(pb ITSAppUsesNonExemptEncryption "$plist")" = "false" ] || fail "$variant: ITSAppUsesNonExemptEncryption is not NO"
  [ "$(pb UIBackgroundModes:0 "$plist")" = "audio" ] || fail "$variant: UIBackgroundModes audio missing"
  pb NSLocalNetworkUsageDescription "$plist" >/dev/null || fail "$variant: NSLocalNetworkUsageDescription missing"
  [ "$(pb NSBonjourServices:0 "$plist")" = "_http._tcp" ] || fail "$variant: NSBonjourServices missing"
  [ "$(pb NSBonjourServices:1 "$plist")" = "_magpie._tcp" ] || fail "$variant: NSBonjourServices lacks _magpie._tcp (the Local Network ask)"
  pb UILaunchScreen "$plist" >/dev/null || fail "$variant: UILaunchScreen missing"
  # iPad apps that allow multitasking must list all four orientations, or the upload is rejected.
  pb UISupportedInterfaceOrientations~ipad:3 "$plist" >/dev/null || fail "$variant: iPad orientations incomplete"
  [ "$(pb UISupportedInterfaceOrientations:0 "$plist")" = "UIInterfaceOrientationPortrait" ] \
    && ! pb UISupportedInterfaceOrientations:1 "$plist" >/dev/null || fail "$variant: iPhone is not portrait-only"
  pb CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName "$plist" | grep -qx AppIcon || fail "$variant: no AppIcon in Info.plist"
  [ -f "$app/Assets.car" ] || fail "$variant: Assets.car missing"
  # R14: the 12 alternate icons (Settings › Appearance › App icon) must be declared in the built bundle; round 13 adds
  # the green cover's Ink and Sunset colourways.
  local alt
  for alt in DefaultInk DefaultSunset RecordForest RecordInk RecordSunset MagpieForest MagpieInk MagpieSunset WaveForest WaveInk WaveSunset NestForest NestInk NestSunset; do
    pb "CFBundleIcons:CFBundleAlternateIcons:$alt:CFBundleIconName" "$plist" | grep -qx "$alt" || fail "$variant: alternate icon $alt missing"
  done

  local manifest="$app/PrivacyInfo.xcprivacy"
  if [ -f "$manifest" ]; then
    plutil -lint "$manifest" >/dev/null || fail "$variant: PrivacyInfo.xcprivacy does not lint"
    [ "$(pb NSPrivacyTracking "$manifest")" = "false" ] || fail "$variant: NSPrivacyTracking is not false"
  else
    fail "$variant: PrivacyInfo.xcprivacy not in the app bundle"
  fi

  local scene=no
  pb UIApplicationSceneManifest:UISceneConfigurations:CPTemplateApplicationSceneSessionRoleApplication "$plist" >/dev/null && scene=yes

  local ent
  ent="$(cat "$out/$variant/entitlements-path")"
  [ -f "$ent" ] || { fail "$variant: entitlements file $ent missing"; return; }
  plutil -lint "$ent" >/dev/null || fail "$variant: $ent does not lint"
  d410_groups "$ent"   # Round 30 C fix round 1 (CL2): the entitlements the archive is signed with
  local has=no
  pb com.apple.developer.carplay-audio "$ent" >/dev/null && has=yes
  if [ "$carplay" = yes ]; then
    [ "$has" = yes ] || fail "$variant: entitlements lack carplay-audio"
    [ "$scene" = yes ] || fail "$variant: CarPlay scene missing from Info.plist"
  else
    [ "$has" = no ] || fail "$variant: entitlements carry carplay-audio"
    [ "$scene" = no ] || fail "$variant: CarPlay scene still declared without the entitlement"
  fi
  # Round 32 C1 (D429): both variants keep the settings snapshot in iCloud's key-value store, under the app's own id.
  kvs_ok "$variant: $ent" "$ent"
  echo "   entitlements: $ent (carplay-audio: $has), CarPlay scene: $scene, iCloud key-value store: yes"
}

scripts/archive.sh --unsigned --build 7 --no-carplay --out "$out/testflight"
check_variant testflight no
scripts/archive.sh --unsigned --build 7 --out "$out/testflight-carplay"
check_variant testflight-carplay yes

# The checked-in sources too: the manifest lints, and the simulator keeps CarPlay in every configuration.
plutil -lint App/PrivacyInfo.xcprivacy >/dev/null || fail "App/PrivacyInfo.xcprivacy does not lint"
for config in Debug Release; do
  sim_ent="$(xcodebuild -project Magpie.xcodeproj -target Magpie -configuration "$config" -sdk iphonesimulator \
    -showBuildSettings 2>/dev/null | awk -F' = ' '$1 ~ /^ *CODE_SIGN_ENTITLEMENTS$/ {print $2}')"
  pb com.apple.developer.carplay-audio "$sim_ent" >/dev/null || fail "simulator $config entitlements ($sim_ent) lack carplay-audio"
done

# Round 30 C (D410): an update (TestFlight to App Store too) keeps downloads, cached songs, artwork and the sign-in
# only while the app stays the same app: bundle id com.bleak-rooster.magpie (checked above), no App Group and no
# keychain access group (either would move where the data or the Keychain items live), and the same Keychain service
# and background download session names. A change to any of these must be a conscious one with a migration.
for ent in App/Magpie.entitlements App/MagpieNoCarPlay.entitlements; do d410_groups "$ent"; kvs_ok "$ent" "$ent"; done
if grep -nE 'application-groups|keychain-access-groups' project.yml >/dev/null; then
  fail "project.yml names an App Group or keychain access group (D410)"
fi
# Fix round 1 (security CL2): the entitlements are only ever the two pinned files.
ent_values="$(grep -E '^[[:space:]]*"?(CODE_SIGN_ENTITLEMENTS|MAGPIE_ENTITLEMENTS_[A-Z]+)[^:]*"?:' project.yml \
  | sed -E 's/^[^:]*:[[:space:]]*//; s/[[:space:]]+$//' | sort -u)"
want_values="$(printf '%s\n' 'App/Magpie.entitlements' 'App/MagpieNoCarPlay.entitlements' \
  '$(MAGPIE_ENTITLEMENTS_$(MAGPIE_CARPLAY))' | sort -u)"
[ "$ent_values" = "$want_values" ] \
  || fail "project.yml's CODE_SIGN_ENTITLEMENTS are not exactly the two pinned files (D410): $(echo $ent_values)"
grep -qE '^[[:space:]]*MAGPIE_ENTITLEMENTS_YES:[[:space:]]*App/Magpie\.entitlements[[:space:]]*$' project.yml \
  && grep -qE '^[[:space:]]*MAGPIE_ENTITLEMENTS_NO:[[:space:]]*App/MagpieNoCarPlay\.entitlements[[:space:]]*$' project.yml \
  || fail "MAGPIE_ENTITLEMENTS_YES/NO are not the pinned files (D410)"
# Fix round 1 (security CL3): every Keychain store is the pinned one, and no Keychain query names an access group.
keychain_calls="$(grep -rhoE 'KeychainStore\([^)]*\)' App Packages/*/Sources | sort | uniq -c | sed -E 's/^ +//')"
[ "$keychain_calls" = '1 KeychainStore(service: "com.bleak-rooster.magpie.session")' ] \
  || fail "KeychainStore( calls are not exactly the one pinned service (D410): $keychain_calls"
if grep -rn 'kSecAttrAccessGroup' App Packages/*/Sources >/dev/null; then
  fail "a Keychain query names kSecAttrAccessGroup (D410: the sign-in would move)"
fi
grep -q 'static let identifier = "com.bleak-rooster.magpie.downloads"' App/Downloads/BackgroundAudioFetcher.swift \
  || fail "the background download session's name changed (D410)"

# B1 (D120): the optimised build loses a value paired with an awaited Result inside do/catch, as in
# `do { return (index, .success(try await f())) } catch { … }` (every Home shelf showed another section's tiles in
# build 14). Await into a constant first, then build the pair.
if grep -rnE '\(\s*[A-Za-z_][A-Za-z0-9_]*\s*,\s*\.success\(\s*try\s+await' App Packages/MagpieKit/Sources >/dev/null; then
  grep -rnE '\(\s*[A-Za-z_][A-Za-z0-9_]*\s*,\s*\.success\(\s*try\s+await' App Packages/MagpieKit/Sources >&2
  fail "a task answer pairs a value with .success(try await …) (B1: lost in Release)"
fi

if [ "$fails" -gt 0 ]; then echo "check-release: $fails failure(s)" >&2; exit 1; fi
echo "check-release: OK"

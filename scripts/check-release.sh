#!/usr/bin/env bash
# T1: what a TestFlight build must look like, checked without an Apple account. Archives Release twice
# with signing off (scripts/archive.sh --unsigned): "testflight" (--no-carplay) and the default
# "testflight-carplay". Then checks the built Info.plist (versions, ATS, export compliance, background
# audio, icon), the privacy manifest, and which entitlements each variant would be signed with.
# Round 32 T5 (D492): and a third, the Apple TV app (scripts/archive.sh --platform tvos --unsigned), checked by
# check_tv below; its icon and top shelf are re-rendered and must match the checked-in, hash-pinned files (D491).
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

# Round 32 T5 (D492): the Apple TV app. Same bundle id as the phone (one app record, universal purchase), tvOS 26.0,
# the TV family only, background audio, the Local Network line and the phone's ATS; signed with the iCloud key-value
# entitlement and never the car's; the layered icon and both top shelf images compiled in; and none of the
# write-capable or request modules linked (PD10: the TV links no writer).
# Round 33 A1 (owner, 2026-12-08, R4; D519): PD10 amended for Aurral alone: AurralKit is linked now (the TV's Aurral
# sign-in and Discover), read only. What the TV calls of it is pinned in the sources (scripts/check-writes.sh: one file
# makes and calls an AurralClient, reads on an allow-list only); a linked module's symbols can't tell a read from a
# write, so it leaves this list rather than be checked here.
tv_forbidden_modules=(LidarrKit SlskdKit Requests MatchIndex Search ListenBrainzKit)
# Round 33 A1 fix round 1 (S-M2; D519): what of AurralKit's senders the TV's binary may keep (exact member names).
# The reads and session (check-writes' `a1_reads`), the session's private login, and the client's plumbing.
tv_aurral_client_kept='signIn|logIn|logout|health|me|bootstrap|status|ok|send|init|base|session|transport|log|defaultLog|maxResponseBytes|debugDescription|customMirror|contract|noteContract'
tv_aurral_proxy_kept='pictureLinks|isLink'
check_tv() {
  local archive="$out/testflight-tvos/Magpie.xcarchive"
  local app="$archive/Products/Applications/Magpie.app"
  local plist="$app/Info.plist"
  echo "== testflight-tvos"
  [ -f "$plist" ] || { fail "tvos: no Info.plist in $app"; return; }
  plutil -lint "$plist" >/dev/null || fail "tvos: Info.plist does not lint"
  # Round 32 T5 review I1 (controller): the TV app carries its own privacy manifest (UserDefaults, boot time), as the phone.
  if [ -f "$app/PrivacyInfo.xcprivacy" ]; then
    plutil -lint "$app/PrivacyInfo.xcprivacy" >/dev/null || fail "tvos: PrivacyInfo.xcprivacy does not lint"
    [ "$(pb NSPrivacyTracking "$app/PrivacyInfo.xcprivacy")" = "false" ] || fail "tvos: NSPrivacyTracking is not false"
  else
    fail "tvos: PrivacyInfo.xcprivacy not in the app bundle"
  fi
  [ "$(pb CFBundleShortVersionString "$plist")" = "$want_version" ] || fail "tvos: CFBundleShortVersionString is not $want_version"
  [ "$(pb CFBundleVersion "$plist")" = "7" ] || fail "tvos: CFBundleVersion is not the --build number (7)"
  [ "$(pb CFBundleIdentifier "$plist")" = "com.bleak-rooster.magpie" ] || fail "tvos: bundle id is not the phone's"
  [ "$(pb CFBundleIdentifier "$plist")" = "$(pb CFBundleIdentifier "$out/testflight/Magpie.xcarchive/Products/Applications/Magpie.app/Info.plist")" ] \
    || fail "tvos: bundle id differs from the iOS archive's"
  [ "$(pb CFBundleSupportedPlatforms:0 "$plist")" = "AppleTVOS" ] || fail "tvos: not built for AppleTVOS"
  [ "$(pb MinimumOSVersion "$plist")" = "26.0" ] || fail "tvos: MinimumOSVersion is not 26.0"
  [ "$(pb UIDeviceFamily:0 "$plist")" = "3" ] && ! pb UIDeviceFamily:1 "$plist" >/dev/null || fail "tvos: UIDeviceFamily is not exactly [3]"
  [ "$(pb NSAppTransportSecurity:NSAllowsArbitraryLoads "$plist")" = "true" ] || fail "tvos: lacks NSAllowsArbitraryLoads (as the phone)"
  for k in NSAllowsLocalNetworking NSAllowsArbitraryLoadsInWebContent NSAllowsArbitraryLoadsForMedia; do
    pb "NSAppTransportSecurity:$k" "$plist" >/dev/null && fail "tvos: $k present (tvOS would ignore arbitrary loads)"
  done
  [ "$(pb ITSAppUsesNonExemptEncryption "$plist")" = "false" ] || fail "tvos: ITSAppUsesNonExemptEncryption is not NO"
  [ "$(pb UIBackgroundModes:0 "$plist")" = "audio" ] || fail "tvos: UIBackgroundModes audio missing"
  pb NSLocalNetworkUsageDescription "$plist" >/dev/null || fail "tvos: NSLocalNetworkUsageDescription missing"
  pb UIApplicationSceneManifest:UISceneConfigurations:CPTemplateApplicationSceneSessionRoleApplication "$plist" >/dev/null \
    && fail "tvos: declares a CarPlay scene"
  # The App Store rejects a tvOS build without the large app icon and the top shelf image.
  [ "$(pb CFBundleIcons:CFBundlePrimaryIcon "$plist")" = "App Icon" ] || fail "tvos: no primary App Icon in Info.plist"
  [ "$(pb TVTopShelfImage:TVTopShelfPrimaryImage "$plist")" = "Top Shelf Image" ] || fail "tvos: no top shelf image"
  [ "$(pb TVTopShelfImage:TVTopShelfPrimaryImageWide "$plist")" = "Top Shelf Image Wide" ] || fail "tvos: no wide top shelf image"
  [ -f "$app/Assets.car" ] || fail "tvos: Assets.car missing"
  local names want
  names="$(xcrun assetutil --info "$app/Assets.car" 2>/dev/null | /usr/bin/python3 -c '
import json, sys
print("\n".join(sorted({a.get("Name", "") for a in json.load(sys.stdin) if a.get("Name")})))' 2>/dev/null || true)"
  for want in "App Icon" "App Icon/Back/Content" "App Icon/Middle/Content" "App Icon/Front/Content" \
    "App Icon - App Store/Back/Content" "App Icon - App Store/Middle/Content" "App Icon - App Store/Front/Content" \
    "Top Shelf Image" "Top Shelf Image Wide" MagpieMark; do
    grep -qxF "$want" <<< "$names" || fail "tvos: Assets.car lacks \"$want\""
  done

  local ent
  ent="$(cat "$out/testflight-tvos/entitlements-path")"
  case "$ent" in
    TV/MagpieTV.entitlements|"$(pwd)/TV/MagpieTV.entitlements") ;;
    *) fail "tvos: signed with '$ent', not TV/MagpieTV.entitlements" ;;
  esac
  if [ -f "$ent" ]; then
    plutil -lint "$ent" >/dev/null || fail "tvos: $ent does not lint"
    d410_groups "$ent"
    pb com.apple.developer.ubiquity-kvstore-identifier "$ent" >/dev/null || fail "tvos: $ent lacks the iCloud key-value entitlement"
    pb com.apple.developer.carplay-audio "$ent" >/dev/null && fail "tvos: $ent carries carplay-audio"
  else
    fail "tvos: entitlements file '$ent' missing"
  fi

  # PD10: no write-capable or request module, as a framework or as a Swift symbol (the dSYM keeps the symbols the
  # stripped binary lost; a module's mangled name is its length then its name). MagpieCore and TVCore must show, so
  # an empty symbol table can't pass.
  local dsym m count syms
  dsym="$(find "$archive/dSYMs" -type f -path '*/DWARF/Magpie' 2>/dev/null | head -1)"
  if [ -z "$dsym" ]; then
    fail "tvos: no dSYM in the archive to check the linked modules"
  else
    syms="$(nm -a "$dsym" 2>/dev/null || true)"
    for m in MagpieCore TVCore; do
      grep -q "${#m}$m" <<< "$syms" || fail "tvos: $m symbols missing from the dSYM (the module check would be vacuous)"
    done
    for m in "${tv_forbidden_modules[@]}"; do
      count="$(grep -c "${#m}$m" <<< "$syms" || true)"
      [ "$count" = 0 ] || fail "tvos: links $m ($count symbols; PD10: the TV links no writer)"
      [ ! -e "$app/Frameworks/$m.framework" ] || fail "tvos: embeds $m.framework"
    done
    # Round 33 A1 fix round 1 (security S-M2; D519): AurralKit is linked, read only, and the binary shows it. Its
    # symbols must be there (so this can't pass vacuously); of AurralClient's members only the TV's reads and the
    # client's own plumbing survive dead-stripping (`tv_aurral_client_kept`); of the other senders only
    # `AurralImageProxy`'s picture-link parsing, which every read calls (`tv_aurral_proxy_kept`), and nothing of
    # `PreviewResolver` or `AurralOpenTransport`. A member off these lists (a write such as downloadFlow, startFlow or
    # retrySong reached by some path the source pin missed) fails. If a Release build is found to keep an unreferenced
    # symbol, add exactly that name here, never drop the check.
    grep -q "9AurralKit" <<< "$syms" || fail "tvos: AurralKit symbols missing from the dSYM (the Aurral check would be vacuous)"
    local demangled members member
    demangled="$(awk '{print $NF}' <<< "$syms" | xcrun swift-demangle --simplified 2>/dev/null || true)"
    if ! grep -q 'AurralClient' <<< "$demangled"; then
      fail "tvos: no AurralClient symbol demangled from the dSYM (the Aurral check would be vacuous)"
    else
      members="$(grep -oE 'AurralClient\.[A-Za-z_][A-Za-z0-9_]*' <<< "$demangled" | sed 's/^AurralClient\.//' | sort -u)"
      for member in $members; do
        grep -qxE "$tv_aurral_client_kept" <<< "$member" \
          || fail "tvos: the binary keeps AurralClient.$member, off the TV's reads (D519)"
      done
      members="$(grep -oE 'AurralImageProxy\.[A-Za-z_][A-Za-z0-9_]*' <<< "$demangled" | sed 's/^AurralImageProxy\.//' | sort -u)"
      for member in $members; do
        grep -qxE "$tv_aurral_proxy_kept" <<< "$member" \
          || fail "tvos: the binary keeps AurralImageProxy.$member, beyond the picture-link parsing a read needs (D519)"
      done
      count="$(grep -cE '\b(PreviewResolver|AurralOpenTransport)\b' <<< "$demangled" || true)"
      [ "$count" = 0 ] || fail "tvos: the binary keeps PreviewResolver or AurralOpenTransport ($count symbols; D519)"
    fi
  fi
  # Round 32 TV security fix round (L3; D454): the UI tests' launch switch (`-MagpieTVUITest`: its own settings and
  # Keychain, a seeded queue) is DEBUG-only; a Release binary that still carries the string fails.
  local bin="$app/Magpie"
  if [ ! -f "$bin" ]; then
    fail "tvos: no binary at $bin to check for the UI tests' launch switch"
  elif strings -a "$bin" 2>/dev/null | grep -q 'MagpieTVUITest'; then
    fail "tvos: the Release binary carries the UI tests' launch switch (MagpieTVUITest)"
  fi
  echo "   bundle id $(pb CFBundleIdentifier "$plist"), entitlements $ent, linked: none of ${tv_forbidden_modules[*]}"
}

# D491: the TV's icon and top shelf are what scripts/render-tv-icons.swift draws from the green cover (D44), byte for
# byte, and the drawing itself is pinned: a change to it must update this hash on purpose.
tv_icons_hash() {
  (cd "$1" && find "App Icon & Top Shelf Image.brandassets" MagpieMark.imageset -type f | LC_ALL=C sort \
    | while IFS= read -r f; do shasum -a 256 "$f"; done) | shasum -a 256 | cut -d' ' -f1
}
tv_icons_pinned=653609a778c61c0a38cbfc44aeb07d75cf002dd2a7007b79308ac7ed42aeffa0
mkdir -p "$out/tv-icons"
if xcrun swift scripts/render-tv-icons.swift "$out/tv-icons" >/dev/null; then
  [ "$(tv_icons_hash "$out/tv-icons")" = "$(tv_icons_hash TV/Resources/Assets.xcassets)" ] \
    || fail "TV/Resources/Assets.xcassets differs from a fresh scripts/render-tv-icons.swift render"
  [ "$(tv_icons_hash TV/Resources/Assets.xcassets)" = "$tv_icons_pinned" ] \
    || fail "the TV icons' hash is not the pinned one (D491); if the drawing changed on purpose, update tv_icons_pinned"
else
  fail "scripts/render-tv-icons.swift failed"
fi

scripts/archive.sh --platform tvos --unsigned --build 7 --out "$out/testflight-tvos"
check_tv

# The checked-in sources too: the manifest lints, and the simulator keeps CarPlay in every configuration.
plutil -lint App/PrivacyInfo.xcprivacy >/dev/null || fail "App/PrivacyInfo.xcprivacy does not lint"
plutil -lint TV/PrivacyInfo.xcprivacy >/dev/null || fail "TV/PrivacyInfo.xcprivacy does not lint"
for config in Debug Release; do
  sim_ent="$(xcodebuild -project Magpie.xcodeproj -target Magpie -configuration "$config" -sdk iphonesimulator \
    -showBuildSettings 2>/dev/null | awk -F' = ' '$1 ~ /^ *CODE_SIGN_ENTITLEMENTS$/ {print $2}')"
  pb com.apple.developer.carplay-audio "$sim_ent" >/dev/null || fail "simulator $config entitlements ($sim_ent) lack carplay-audio"
done

# Round 30 C (D410): an update (TestFlight to App Store too) keeps downloads, cached songs, artwork and the sign-in
# only while the app stays the same app: bundle id com.bleak-rooster.magpie (checked above), no App Group and no
# keychain access group (either would move where the data or the Keychain items live), and the same Keychain service
# and background download session names. A change to any of these must be a conscious one with a migration.
for ent in App/Magpie.entitlements App/MagpieNoCarPlay.entitlements TV/MagpieTV.entitlements; do d410_groups "$ent"; kvs_ok "$ent" "$ent"; done
if grep -nE 'application-groups|keychain-access-groups' project.yml >/dev/null; then
  fail "project.yml names an App Group or keychain access group (D410)"
fi
# Fix round 1 (security CL2): the entitlements are only ever the two pinned files. Round 32 T5 (D492): and the Apple
# TV app's own, TV/MagpieTV.entitlements (the key-value store; no groups, checked above and in check_tv).
ent_values="$(grep -E '^[[:space:]]*"?(CODE_SIGN_ENTITLEMENTS|MAGPIE_ENTITLEMENTS_[A-Z]+)[^:]*"?:' project.yml \
  | sed -E 's/^[^:]*:[[:space:]]*//; s/[[:space:]]+$//' | sort -u)"
want_values="$(printf '%s\n' 'App/Magpie.entitlements' 'App/MagpieNoCarPlay.entitlements' \
  '$(MAGPIE_ENTITLEMENTS_$(MAGPIE_CARPLAY))' 'TV/MagpieTV.entitlements' | sort -u)"
[ "$ent_values" = "$want_values" ] \
  || fail "project.yml's CODE_SIGN_ENTITLEMENTS are not exactly the pinned files (D410, D492): $(echo $ent_values)"
grep -qE '^[[:space:]]*MAGPIE_ENTITLEMENTS_YES:[[:space:]]*App/Magpie\.entitlements[[:space:]]*$' project.yml \
  && grep -qE '^[[:space:]]*MAGPIE_ENTITLEMENTS_NO:[[:space:]]*App/MagpieNoCarPlay\.entitlements[[:space:]]*$' project.yml \
  || fail "MAGPIE_ENTITLEMENTS_YES/NO are not the pinned files (D410)"
# Fix round 1 (security CL3): every Keychain store is the pinned one, and no Keychain query names an access group.
# Round 32 K1 (D436, controller at merge): the phone's sign-in stores are made through `SignInSharing.keychain(service:)`
# (its mode follows this device's sharing choice), whose own three `KeychainStore(service: service, …)` lines and
# MagpieCore's `pinned(to:)` are the only other calls; the one service named is still the pinned one. The Apple TV's
# own store (D459) is pinned the same way, with its own service, never the phone's.
keychain_calls="$(grep -rhoE 'KeychainStore\([^)]*\)' App Packages/*/Sources | sort | uniq -c | sed -E 's/^ +//')"
want_calls="$(printf '%s\n' '1 KeychainStore(service: service, backend: backend)' \
  '1 KeychainStore(service: service, mode: .local, backend: backend)' \
  '1 KeychainStore(service: service, mode: mode, backend: backend)')"
[ "$keychain_calls" = "$want_calls" ] \
  || fail "KeychainStore( calls are not exactly the pinned factory's (D410, D436): $keychain_calls"
keychain_services="$(grep -rhoE 'keychain\(service: "[^"]*"' App Packages/*/Sources | sort | uniq -c | sed -E 's/^ +//')"
[ "$keychain_services" = '1 keychain(service: "com.bleak-rooster.magpie.session"' ] \
  || fail "the sign-in store's service is not exactly the one pinned service (D410): $keychain_services"
tv_keychain="$(grep -rhoE 'KeychainStore\([^)]*\)' TV | sort | uniq -c | sed -E 's/^ +//')"
[ "$tv_keychain" = '1 KeychainStore(service: "com.bleak-rooster.magpie.tv.session")' ] \
  || fail "the Apple TV's Keychain store is not exactly its pinned service (D459): $tv_keychain"
if grep -rn 'kSecAttrAccessGroup' App TV Packages/*/Sources >/dev/null; then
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

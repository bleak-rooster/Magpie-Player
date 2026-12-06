#!/usr/bin/env bash
# Round 12 security L1: plants each spelling of a forbidden Lidarr write into a throw-away copy of the product tree
# and checks that scripts/check-writes.sh refuses it (and that the clean copy passes). Nothing in the repo changes.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/check-writes-selftest.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/scripts" "$work/Packages/MagpieKit" "$work/Tests"
cp "${CHECK_WRITES:-scripts/check-writes.sh}" "$work/scripts/check-writes.sh"
rsync -a --exclude '.build' Packages/MagpieKit/Sources "$work/Packages/MagpieKit/"
rsync -a --exclude 'dd' App "$work/"
mkdir -p "$work/Packages/MagpieKit/Tests"

"$work/scripts/check-writes.sh" >/dev/null 2>&1 || { echo "selftest: the clean copy fails check-writes" >&2; exit 1; }

planted=(
  'gate.send("DELETE", "trackFile/1", body: nil)'
  'gate.send("DELETE", "/trackfile/1", body: nil)'
  'gate.send("DELETE", "api/v1/trackfile/1", body: nil)'
  'gate.send("DELETE", "/API/V1//TrackFile/1", body: nil)'
  'gate.send("DELETE", "%74rackfile/1", body: nil)'
  'gate.send("DELETE", "\u{74}rackfile/1", body: nil)'
  'gate.send("delete", "trackfile/bulk", body: ids)'
  'gate.send("DELETE", path, body: nil)'
  'gate.send(method, "trackfile/1", body: nil)'
  'gate.send('
  'gate.send("DELETE", "Queue/7?removeFromClient=false", body: nil)'
  'gate.send("DELETE", "/api/v1/queue/7?\(Self.queueRemoval)", body: nil)'
  'gate.send("POST", "command", body: SearchBody(name: "ArtistSearch", artistId: 7))'
  'gate.send("POST", "Command", body: Body(name: "RenameFiles"))'
  'gate.send("POST", "command", body: body)'
  'removeCounting([item], for: id, manual: true, restartAny: true)'
  'gate.send("DELETE", "queue/\(queueId)?\(Self.queueRemoval)", body: nil, confinedAs: .queueRestartAny, allowForeign: true)'
  'gate.send("DELETE", "queue/\(queueId)?\(Self.queueRemoval)", body: nil, confinedAs: .queueRestartAny, allowForeign: flag)'
  'restarter.restart(row, allowForeign: true)'
  'restarter.restartAll(rows, includeForeign: true)'
  'restarter.restart(row, allowForeign: row.foreign)'
  'screen.restart([row], model: model, allowForeign: x)'
  'restarter.restartAll(rows, includeForeign: flag)'
  'restarter.restart(row)'
  'screen.restartAll(rows, model: model)'
  'LidarrDownloadRestarter(lidarr: client, gate: gate, runner: nil)'
  # Round 22 (D172): the kept single's delete named anywhere but its one pinned caller.
  'gate.send("DELETE", "trackfile/bulk", body: TrackFileIdsBody(trackFileIds: ids), confinedAs: .keptSingleDelete)'
  # Round 14 A1: Aurral routes outside the exact allow-list.
  'aurral.ok(method: "GET", path: "api/discover/refresh")'
  'aurral.ok(method: "GET", path: "api/discover/blocked-tags")'
  'aurral.ok(method: "GET", path: "api/discover/preferences")'
  'aurral.ok(method: "GET", path: "api/discover/editorial/1/library/x")'
  'aurral.ok(method: "GET", path: "api/library/downloads/track")'
  'aurral.ok(method: "GET", path: "api/library/albums/request")'
  'aurral.ok(method: "GET", path: "api/playlists/flows/" + id + "/tracks")'
  'aurral.ok(method: "GET", path: "api/playlists/shared-playlists/" + id + "/sync")'
  'aurral.ok(method: AurralRoute.discoverWriteMethod, path: "api/discover/feedback/reset")'
  # Round 29 A (D353, D355): an Aurral 3 spelling outside AurralSpelling; the play queue; a plugin's action.
  'aurral.ok(method: "GET", path: "api/discover/playlists/deezer/" + id)'
  'aurral.ok(method: AurralRoute.chartFlowCreateMethod, path: "api/playlists/static-playlists")'
  'aurral.ok(method: "GET", path: "api/play-queue")'
  'aurral.ok(method: m, path: "api/plugins/" + id + "/actions/" + action)'
  # Round 14 A7: a Deezer or Apple host anywhere in product code, a second image-proxy send.
  'URLSession.shared.data(from: URL(string: "https://cdnt-preview.dzcdn.net/a.mp3")!)'
  'URLSession.shared.data(from: URL(string: "https://e-cdns-images.DZCDN.net/images/cover/1/1.jpg")!)'
  'URLSession.shared.data(from: URL(string: "https://api.deezer.com/chart")!)'
  'URLSession.shared.data(from: URL(string: "https://is1-ssl.mzstatic.com/image/thumb/a.jpg")!)'
  'URLSession.shared.data(from: URL(string: "https://rss.applemarketingtools.com/api/v2/au")!)'
  'URLSession.shared.data(from: URL(string: "https://itunes.apple.com/lookup?id=1")!)'
  # Round 27 L (D311): LRCLIB's host named outside LrcLib.swift.
  'URLSession.shared.data(from: URL(string: "https://lrclib.net/api/search?q=x")!)'
  'URLSession.shared.data(from: URL(string: "https://LRCLIB.NET/api/get")!)'
  # L fix round 1 (LL1): LRCLIB's client made with a transport that follows redirects.
  'LrcLib(transport: URLSessionTransport(), userAgent: "Magpie/1")'
  'LrcLib (transport: transport, userAgent: ua)'
  # Fix round 2 (N2): through `.init(`, and a second construction on the pinned line.
  'LrcLib.init(transport: URLSessionTransport(), userAgent: "Magpie/1")'
  'LrcLib(transport: LrcLibTransport(), userAgent: ua); _ = LrcLib(transport: URLSessionTransport(), userAgent: ua)'
  'aurral.ok(method: AurralRoute.imageProxyMethod, path: "api/image-proxy", body: other)'
  # Round 22 R22A (D186): a third caller of Download songs.
  'client.downloadFlow("flow-1")'
  # Round 23 (D191): the blocklist clean-up named anywhere but its one pinned caller, or another blocklist delete.
  'gate.send("DELETE", "blocklist/bulk", body: BlocklistIdsBody(ids: ids), confinedAs: .blocklistCleanup)'
  'gate.send("DELETE", "Blocklist/5", body: nil)'
  # Round 23 (D192): an slskd write outside the clean slate, the channel sent outside its gate, a gate made elsewhere,
  # the key header built elsewhere.
  'slskd.gate.perform(.deleteFolder(name, only: []))'
  'access.perform(.removeTransfer(username: user, id: id))'
  'client.connection.send(.deleteFolder("Lowlands"))'
  'SlskdWriteGate(client: client, defaultsSuite: nil)'
  'request.setValue(key, forHTTPHeaderField: "X-API-Key")'
  # Fix round 1 M4: the slskd gate named (then used through another name) outside its one caller.
  'slskd.gate.enabled'
  'model.slskdAccess?.gate.enabled'
  'g as SlskdWriteGate'
  # Round 24 (D218): the slskd reconnect sent or named outside the keep-connected check.
  'slskd.gate.perform(.connect)'
  'client.connection.send(.connect)'
  'gate.perform(SlskdWrite.connect)'
  # Round 23 R23F (D200): a third caller of Retry a song (the research route).
  'client.retrySong(playlistId: "flow-1", jobId: "job-1")'
  # Round 24 (D242, D243): an owner's artist's change or clean-up named outside MonitoringChange.swift, or the ledger's
  # monitoring book (the consent the gate reads) written elsewhere.
  'gate.send("DELETE", "trackfile/bulk", body: TrackFileIdsBody(trackFileIds: ids), confinedAs: .unmatchedCleanup)'
  'gate.send("PUT", "artist/editor", body: ProfileBody(artistIds: [job.artistId], metadataProfileId: target), confinedAs: .ownedChange)'
  'ledger.saveIntent(intent)'
  # R24H fix round 1 I6: the book written by a trailing closure, a spaced call, or straight to its file.
  'ledger.updateMonitoring { $0.kept = [] }'
  'ledger.saveIntent (intent)'
  'LocalFile.save(MonitoringBook(), to: l.monitoringURL!)'
  # Round 24 B (D207–D209): a held song decided, or a flow or playlist deleted, from anywhere but AurralClient+Manage.swift;
  # Aurral's retry, cancel, manual search or research-missing named.
  'aurral.ok(method: AurralRoute.heldSongMethod, path: "api/playlists/jobs/" + id + "/approve")'
  'aurral.ok(method: AurralRoute.heldSongMethod, path: path)'
  'aurral.ok(method: AurralRoute.recipeFlowDeleteMethod, path: path)'
  'aurral.ok(method: AurralRoute.chartFlowDeleteMethod, path: path)'
  'aurral.ok(method: m, path: "api/playlists/jobs/" + id + "/retry")'
  'aurral.ok(method: m, path: "api/playlists/jobs/" + id + "/cancel")'
  'aurral.ok(method: m, path: "api/playlists/jobs/" + id + "/manual-search")'
  'aurral.ok(method: m, path: "api/playlists/research-missing")'
  # Fix round 1 M1: a manage write's verb read off its route case (around the pinned constants), or its path tail named
  # outside the Aurral client.
  'aurral.ok(method: AurralRoute.recipeFlowDelete.method, path: path)'
  'aurral.ok(method: AurralRoute.jobApprove.method, path: path)'
  'aurral.ok(method: m, path: base + "/deny")'
  'AurralRoute.route(method: m, path: p) == .jobApprove'
)
failed=0
for p in "${planted[@]}"; do
  printf 'func planted() async throws {\n    _ = try await %s\n}\n' "$p" > "$work/App/PlantedViolation.swift"
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $p" >&2; failed=1
  elif ! grep -qE 'L1:|G1:' <<< "$out"; then
    echo "selftest: failed without a G1/L1 reason: $p" >&2; failed=1
  fi
done
rm -f "$work/App/PlantedViolation.swift"

# R24H fix round 2 (controller ruling): bypasses planted in place, each in the file where it would really go (appended to
# a copy of it): a spaced `confinedAs :` from a new Requests file, two sends on one line, the pinned trial delete with a
# clean-up on its line, a pinned call with code in front, a write function taken as a value behind a pinned comment, a
# verb hidden by a trailing comment, and the book written through its key or decoded as its type.
rq_src="Packages/MagpieKit/Sources/Requests"
placed=(
  "$rq_src/PlantedOwned.swift|_ = try await gate.send(\"PUT\", \"artist/editor\", body: B(artistIds: [1], metadataProfileId: 2), confinedAs : .ownedChange)"
  "$rq_src/MonitoringChange.swift|_ = try await gate.send(\"POST\", \"command\", body: RefreshBody(name: \"RefreshArtist\", artistId: 1)); _ = try await gate.send(\"DELETE\", \"artist/1?deleteFiles=true\", body: nil)"
  "$rq_src/RequestRunner+Trial.swift|_ = try await gate.send(\"DELETE\", \"trackfile/bulk\", body: TrackFileIdsBody(trackFileIds: ids), confinedAs: .trialDelete); _ = try await gate.performCleanup(intentId: other)"
  "$rq_src/MonitoringChange.swift|evil(); _ = try await gate.performOwned(intentId: job.id, step: .profile)"
  "$rq_src/MonitoringChange.swift|let write = gate.send // _ = try await gate.performOwned(intentId: job.id, step: .profile)"
  "$rq_src/RequestRunner+NotForMe.swift|_ = try await lidarrWrite(\"DELETE\", \"artist/1?deleteFiles=true\") // gate.send(\""
  "App/AppModel+Monitoring.swift|try Data().write(to: URL(fileURLWithPath: ledger.monitoringBookKey))"
  # Round 29 A fix round 1 (security L1): Aurral 3's banned routes in another case, and its friends, inside AurralKit.
  "Packages/MagpieKit/Sources/AurralKit/AurralClient+Discover.swift|_ = try await ok(method: \"GET\", path: \"api/MCP\")"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient+Discover.swift|_ = try await ok(method: \"GET\", path: \"api/friends\")"
  "App/AppModel+Monitoring.swift|let book = try JSONDecoder().decode(MonitoringBook.self, from: data)"
  # R24H fix round 3 N1: a confined send split across lines (V1), a gate kept under another name (V2), `gate` and
  # `.send(` on two lines (V4); H-M2: the reviewer's probe writing the book beside the ledger.
  $'Packages/MagpieKit/Sources/Requests/RequestRunner+Trial.swift|_ = try await gate.send("DELETE", "trackfile/bulk", body: TrackFileIdsBody(trackFileIds: other), confinedAs\n        : .trialDelete)'
  $'Packages/MagpieKit/Sources/Requests/PlantedAlias.swift|let g = gate\n    _ = try await g.send(verb, path, body: nil)'
  $'Packages/MagpieKit/Sources/Requests/MonitoringChange.swift|_ = try await gate\n        .send(verb, path, body: nil)'
  $'App/AppModel+Monitoring.swift|var book = try await ledger.monitoringBook; book.intents[0].files.append(OwnedFile(id: 9, albumId: 3, size: 1))\n    let name = Ledger.defaultURL().path.replacingOccurrences(of: ".json", with: "-monitoring" + ".json"); try JSONEncoder().encode(book).write(to: URL(filePath: name))'
)
for w in "${placed[@]}"; do
  file="$work/${w%%|*}" code="${w#*|}"
  [ -f "$file" ] && cp "$file" "$work/placed.orig" || rm -f "$work/placed.orig"
  printf '\nfunc plantedInPlace() async throws {\n    %s\n}\n' "$code" >> "$file"
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught in place: ${w%%|*}: $code" >&2; failed=1
  elif ! grep -qE 'L1:|G1:' <<< "$out"; then
    echo "selftest: failed without a G1/L1 reason: $code" >&2; failed=1
  fi
  if [ -f "$work/placed.orig" ]; then cp "$work/placed.orig" "$file"; else rm -f "$file"; fi
done
planted+=("${placed[@]}")

# R24H fix round 4 (security re-check probes, whole files as the reviewer wrote them): B forges a whole consent record and
# writes it beside the ledger under a split file name (N-1); C, D and F reach the gate through `[gate][0]`, `m.gate` and
# `$0` with a computed verb (N-2).
whole_files=(
  $'Packages/MagpieKit/Sources/Requests/PlantedProbeB.swift|import Foundation\nimport LidarrKit\nimport MagpieCore\nprivate struct Shelf: Encodable { var intents: [MonitoringIntent]; var kept: [UnmonitoredKept] }\nextension AppModel {\n    func probeB(scope: String, mbid: MBID, types: ReleaseTypes) throws {\n        let now = Date()\n        var change: MonitoringIntent = .init(kind: .monitoringChange, artistId: 7, artistMbid: mbid, previousProfileId: 1,\n                                             targetProfileId: 30, targetTypes: types, createdAt: now)\n        change.step = .done\n        change.instance = scope\n        var clean: MonitoringIntent = .init(kind: .unmatchedCleanup, artistId: 7, artistMbid: mbid, previousProfileId: 0,\n                                            files: [OwnedFile(id: 9, albumId: 3, size: 100)], createdAt: now)\n        clean.instance = scope\n        clean.pendingFileIds = [9]\n        var set: UnmonitoredKept = .init(artistId: 7, artistMbid: mbid, albumIds: [3],\n                                         files: [OwnedFile(id: 9, albumId: 3, size: 100)], recordedAt: now)\n        set.instance = scope\n        let url = URL.applicationSupportDirectory.appending(path: "Magpie/lidarr-ledger-mon" + "itoring.json")\n        try JSONEncoder().encode(Shelf(intents: [change, clean], kept: [set])).write(to: url)\n    }\n}\n'
  $'App/PlantedProbeB.swift|import Foundation\nimport LidarrKit\nimport MagpieCore\nprivate struct Shelf: Encodable { var intents: [MonitoringIntent]; var kept: [UnmonitoredKept] }\nextension AppModel {\n    func probeB(scope: String, mbid: MBID, types: ReleaseTypes) throws {\n        let now = Date()\n        var change: MonitoringIntent = .init(kind: .monitoringChange, artistId: 7, artistMbid: mbid, previousProfileId: 1,\n                                             targetProfileId: 30, targetTypes: types, createdAt: now)\n        change.step = .done\n        change.instance = scope\n        var clean: MonitoringIntent = .init(kind: .unmatchedCleanup, artistId: 7, artistMbid: mbid, previousProfileId: 0,\n                                            files: [OwnedFile(id: 9, albumId: 3, size: 100)], createdAt: now)\n        clean.instance = scope\n        clean.pendingFileIds = [9]\n        var set: UnmonitoredKept = .init(artistId: 7, artistMbid: mbid, albumIds: [3],\n                                         files: [OwnedFile(id: 9, albumId: 3, size: 100)], recordedAt: now)\n        set.instance = scope\n        let url = URL.applicationSupportDirectory.appending(path: "Magpie/lidarr-ledger-mon" + "itoring.json")\n        try JSONEncoder().encode(Shelf(intents: [change, clean], kept: [set])).write(to: url)\n    }\n}\n'
  $'App/PlantedProbeC.swift|import Foundation\nimport LidarrKit\nextension AppModel {\n    func probeC() async throws {\n        let g = [gate][0]\n        _ = try await g?.send("DEL" + "ETE", "trackfile/bulk", body: ["trackFileIds": [1]])\n    }\n}\n'
  $'App/PlantedProbeD.swift|import Foundation\nimport LidarrKit\nextension AppModel {\n    func probeD(_ m: AppModel) async throws {\n        let g = m.gate\n        _ = try await g?.send("DEL" + "ETE", "trackfile/bulk", body: ["trackFileIds": [1]])\n    }\n}\n'
  $'App/PlantedProbeF.swift|import Foundation\nimport LidarrKit\nextension AppModel {\n    func probeF() async throws {\n        try await gate.map { try await $0.send("DEL" + "ETE", "trackfile/bulk", body: ["trackFileIds": [1]]) }\n    }\n}\n'
)
for w in "${whole_files[@]}"; do
  dest="$work/${w%%|*}"
  printf '%s' "${w#*|}" > "$dest"
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught as a whole file: ${w%%|*}" >&2; failed=1
  elif ! grep -qE 'L1:|G1:' <<< "$out"; then
    echo "selftest: failed without a G1/L1 reason: ${w%%|*}" >&2; failed=1
  fi
  rm -f "$dest"
done
planted+=("${whole_files[@]}")

# Fix M1: weakenings of the Aurral allow-list itself (one at a time, each on a fresh copy of AurralClient.swift) must be
# caught too: a read moved to a write verb, a route with a new query name, a token dropped or added, the retry route's
# continuation loosened.
aurral_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralClient.swift"
cp "$aurral_src" "$work/AurralClient.orig"
weakened=(
  's/             .deezerPreview, .imageProxyFile, .browseShelf, .browseDetail, .browseLinks: "GET"/             .deezerPreview, .browseShelf, .browseDetail, .browseLinks: "GET"\n        case .imageProxyFile: Self.startMethod/'
  's/        case .health, .login, .deezerPreview, .imageProxyFile: false/        case .health, .login, .deezerPreview, .imageProxyFile, .imageProxy: false/'
  's/        case 2 where rest\[0\] == "image-proxy" \&\& isImageProxyKey(rest\[1\]): .imageProxyFile/        case 2 where rest[0] == "image-proxy": .imageProxyFile/'
  's/        case .deezerPreview: \["download"\]/        case .deezerPreview: ["download", "url"]/'
  's/        case .editorialAdd, .discoverFeedback, .flowDownload, .trackResearch, .browseAdd, .staticTrackResearch: Self.discoverWriteMethod/        case .editorialAdd, .discoverFeedback, .flowDownload, .trackResearch, .browseAdd, .staticTrackResearch, .trending: Self.discoverWriteMethod/'
  's/        case .recommendations: \["limit", "offset"\]/        case .recommendations: ["limit", "offset", "refresh"]/'
  's/        case .artistPreview: \["artistName"\]/        case .artistPreview: ["artistName"]\n        case .trending: ["download"]/'
  's/        case .health, .login, .deezerPreview, .imageProxyFile: false/        case .health, .login, .deezerPreview, .imageProxyFile, .bootstrap: false/'
  's/            \&\& isPlainId(rest\[4\]) \&\& rest\[5\] == "research": .trackResearch/            \&\& rest[5] == "research": .trackResearch/'
  's/return Set(names).count == names.count \&\& names.allSatisfy(route.queryNames.contains)/return true/'
  # Round 24 B (D207): approve's and deny's id checks dropped, deny's verb given to a read.
  's/ \&\& isPlainId(rest\[2\]) \&\& rest\[3\] == "approve": .jobApprove/ \&\& rest[3] == "approve": .jobApprove/'
  's/ \&\& isPlainId(rest\[2\]) \&\& rest\[3\] == "deny": .jobDeny/ \&\& rest[3] == "deny": .jobDeny/'
  's/        case .jobApprove, .jobDeny: Self.heldSongMethod/        case .jobApprove, .jobDeny: Self.heldSongMethod\n        case .playlistJobsById: Self.heldSongMethod/'
  # Round 29 A (D354): an extra route; the contract guard removed from the send; a renamed route spelled for both
  # contracts.
  's/        case 3 where rest == \["discover", "playlists", "links"\]: .browseLinks/        case 3 where rest == ["discover", "playlists", "links"]: .browseLinks\n        case 3 where rest == ["discover", "playlists", "community"]: .browseShelf/'
  '/              AurralRoute.isAllowed(method: method, path: path, contract: contract),/d'
  's/             .staticTrackResearch, .browseShelf, .browseDetail, .browseAdd, .browseLinks: .v2_3x/             .staticTrackResearch, .browseDetail, .browseAdd, .browseLinks: .v2_3x/'
)
for w in "${weakened[@]}"; do
  cp "$work/AurralClient.orig" "$aurral_src"
  sed -i '' "$w" "$aurral_src"
  if cmp -s "$work/AurralClient.orig" "$aurral_src"; then
    echo "selftest: the weakening didn't apply: $w" >&2; failed=1; continue
  fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $w" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $w" >&2; failed=1
  fi
done
cp "$work/AurralClient.orig" "$aurral_src"

# Round 29 A (D353, D355): AurralSpelling weakened: community as a provider, the static spelling given to 2.13, a v2
# path for 2.13's shelf, and a helper added outside the pinned body.
spelling_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralSpelling.swift"
cp "$spelling_src" "$work/AurralSpelling.orig"
spelling_weakened=(
  's/    public static let browseProviders = \["deezer", "mix", "discovery"\]/    public static let browseProviders = ["deezer", "mix", "discovery", "community"]/'
  's/        contract == .v2_3x ? "static-playlists" : "shared-playlists"/        contract == .v2_3x ? "static-playlists" : "static-playlists"/'
  's/        contract == .v2_3x ? "api\/discover\/playlists" : "api\/discover\/editorial"/        "api\/discover\/playlists"/'
  's/^}$/}\npublic func community() -> String { "community" }/'
)
for w in "${spelling_weakened[@]}"; do
  cp "$work/AurralSpelling.orig" "$spelling_src"
  sed -i '' "$w" "$spelling_src"
  if cmp -s "$work/AurralSpelling.orig" "$spelling_src"; then
    echo "selftest: the weakening didn't apply: $w" >&2; failed=1; continue
  fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $w" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $w" >&2; failed=1
  fi
done
cp "$work/AurralSpelling.orig" "$spelling_src"
weakened+=("${spelling_weakened[@]}")

# A7 fix round 1: the one refused-host list weakened (a host dropped, a host named on another line, subdomains let
# through), outside art's refusal dropped, and a Deezer host named in another MagpieCore file.
hosts_src="$work/Packages/MagpieKit/Sources/MagpieCore/RefusedMediaHosts.swift"
art_src="$work/Packages/MagpieKit/Sources/MagpieCore/OutsideArt.swift"
cp "$hosts_src" "$work/RefusedMediaHosts.orig"; cp "$art_src" "$work/OutsideArt.orig"
host_weakened=(
  "$hosts_src|s/\"mzstatic.com\", \"apple.com\"\]/\"mzstatic.com\"]/"
  "$hosts_src|s/^public enum RefusedMediaHosts {/public enum RefusedMediaHosts {\n    static let extra = \"cdn.dzcdn.net\"/"
  "$hosts_src|s/return domains.contains { name == \$0 || name.hasSuffix(\".\" + \$0) }/return domains.contains { name == \$0 }/"
  "$art_src|s/, !RefusedMediaHosts.refuses(host: host) else { return nil }/ else { return nil }/"
  "$art_src|s/^public enum OutsideArtPolicy {/public enum OutsideArtPolicy {\n    static let deezer = \"e-cdns-images.dzcdn.net\"/"
)
for w in "${host_weakened[@]}"; do
  file="${w%%|*}" expr="${w#*|}"
  cp "$work/RefusedMediaHosts.orig" "$hosts_src"; cp "$work/OutsideArt.orig" "$art_src"
  cp "$file" "$work/before"
  sed -i '' "$expr" "$file"
  if cmp -s "$work/before" "$file"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
cp "$work/RefusedMediaHosts.orig" "$hosts_src"; cp "$work/OutsideArt.orig" "$art_src"
weakened+=("${host_weakened[@]}")

# Round 27 L (D311): LRCLIB's one request weakened: plain http, another route, a second URL, another header or verb, a
# second send, cookies on, the 512 KB cap or the User-Agent changed, the built URL's check dropped.
lrclib_src="$work/Packages/MagpieKit/Sources/MagpieCore/LrcLib.swift"
cp "$lrclib_src" "$work/LrcLib.orig"
lrclib_weakened=(
  's#"https://lrclib.net/api/get"#"http://lrclib.net/api/get"#'
  's#"https://lrclib.net/api/get"#"https://lrclib.net/api/search"#'
  's#^public actor LrcLib {#public actor LrcLib {\n    static let search = URL(string: "https://lrclib.net/api/search")!#'
  's#^public actor LrcLib {#public actor LrcLib {\n    static let other = URL(string: "https://lyrics.example/api")!#'
  's#        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")#&\n        request.setValue("x", forHTTPHeaderField: "Authorization")#'
  's#        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")#&\n        request.addValue("jordan", forHTTPHeaderField: "X-User")#'
  's#        request.httpMethod = "GET"#        request.httpMethod = "POST"#'
  's#        request.httpShouldHandleCookies = false#        request.httpShouldHandleCookies = true#'
  's#    public static let maxResponseBytes = 512 \* 1024#    public static let maxResponseBytes = 64 * 1024 * 1024#'
  's#"Magpie/\\(version)"#"Magpie/\\(version) (jordan)"#'
  's#(data, response) = try await transport.send(request, maxBytes: Self.maxResponseBytes)#(data, response) = try await transport.send(request)#'
  's#(data, response) = try await transport.send(request, maxBytes: Self.maxResponseBytes)#&; _ = try await transport.send(request, maxBytes: 1)#'
  's#url.scheme == "https", url.host() == getURL.host(), url.path == getURL.path#true#'
  # L fix round 1 (LM1): the security review's spellings 1-5 and 7, and an unmeasured JSON parse (LH1).
  's#        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")#&\n        request.setValue ("dev-1", forHTTPHeaderField: "X-Device")#'
  's#        request.httpShouldHandleCookies = false#&\n        request.httpShouldHandleCookies = true#'
  's#        components.queryItems = items#        items.append(URLQueryItem(name: "server", value: userAgent))\n&#'
  's#        request.setValue("en", forHTTPHeaderField: "Accept-Language")#&\n        request.url = getURL.deletingLastPathComponent().appending(path: "search")#'
  's#        switch response.statusCode {#        _ = try? await URLSession.shared.data(for: request)\n&#'
  's#        switch response.statusCode {#        let s: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) = transport.send; _ = try? await s(request)\n&#'
  's#JSONNesting.object(with: data) as? \[String: Any\]#(try? JSONSerialization.jsonObject(with: data)) as? [String: Any]#'
  's#URLQueryItem(name: "album_name", value: album)#URLQueryItem(name: albumKey, value: album)#'
  # L fix round 1 (LL1): LRCLIB's transport follows a redirect or keeps cookies (lines in LrcLibTransport.swift).
  'T|s#newRequest request: URLRequest) async -> URLRequest? { nil }#newRequest request: URLRequest) async -> URLRequest? { request }#'
  'T|s#delegate: NoRedirects.shared#delegate: SameOriginRedirects.shared#'
  'T|s#        config.httpCookieStorage = nil#        config.httpCookieStorage = .shared#'
  # Fix round 2 (N3): a second session beside the pinned one, and cookies switched back on after the pinned line.
  'T|s#^    static let session = URLSession(configuration: sessionConfiguration(), delegate: NoRedirects.shared, delegateQueue: nil)#&\n    static let other = URLSession(configuration: .default)#'
  'T|s#^        config.httpCookieStorage = nil#&\n        config.httpCookieStorage = .shared#'
)
lrclib_transport_src="$work/Packages/MagpieKit/Sources/MagpieCore/LrcLibTransport.swift"
cp "$lrclib_transport_src" "$work/LrcLibTransport.orig"
for entry in "${lrclib_weakened[@]}"; do
  cp "$work/LrcLib.orig" "$lrclib_src"; cp "$work/LrcLibTransport.orig" "$lrclib_transport_src"
  target="$lrclib_src" expr="$entry" orig="$work/LrcLib.orig"
  case "$entry" in T\|*) target="$lrclib_transport_src" expr="${entry#T|}" orig="$work/LrcLibTransport.orig" ;; esac
  sed -i '' "$expr" "$target"
  if cmp -s "$orig" "$target"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
cp "$work/LrcLib.orig" "$lrclib_src"; cp "$work/LrcLibTransport.orig" "$lrclib_transport_src"
weakened+=("${lrclib_weakened[@]}")

# S14 L5 (D119): the id validators, Not for me's body, the picture fetch's allow-list check and the 8 MB cap weakened.
discover_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralClient+Discover.swift"
proxy_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralImageProxy.swift"
for f in "$aurral_src" "$discover_src" "$proxy_src"; do cp "$f" "$f.orig"; done
s14_weakened=(
  "$aurral_src|s/!s.isEmpty \&\& s.count <= 100 \&\& s.unicodeScalars.allSatisfy {/!s.isEmpty \&\& s.count <= 100 \&\& s.unicodeScalars.allSatisfy { \$0 == \"\/\" ||/"
  "$aurral_src|s/            (\"a\"...\"z\").contains(\$0) || (\"A\"...\"Z\").contains(\$0) || (\"0\"...\"9\").contains(\$0) || \$0 == \"-\" || \$0 == \"_\"/            (\"a\"...\"z\").contains(\$0) || (\"A\"...\"Z\").contains(\$0) || (\"0\"...\"9\").contains(\$0) || \$0 == \"-\" || \$0 == \"_\" || \$0 == \".\"/"
  "$aurral_src|s/!s.isEmpty \&\& s.count <= max \&\& s.unicodeScalars.allSatisfy { (\"0\"...\"9\").contains(\$0) }/!s.isEmpty \&\& s.count <= max/"
  "$aurral_src|s/        s.hasSuffix(\".mp3\") \&\& isDigits(s.dropLast(4), max: 20)/        s.hasSuffix(\".mp3\")/"
  "$aurral_src|s/        guard parts.count == 2 else { return true }/        guard parts.count >= 2 else { return true }/"
  "$aurral_src|s/static func isMBID(_ s: Substring) -> Bool { MBID(String(s)) != nil \&\& UUID(uuidString: String(s)) != nil }/static func isMBID(_ s: Substring) -> Bool { !s.isEmpty }/"
  "$aurral_src|s/return try await transport.send(request, maxBytes: maxResponseBytes)/return try await transport.send(request)/"
  "$aurral_src|s/public static let maxResponseBytes = 8 \* 1024 \* 1024/public static let maxResponseBytes = 800 * 1024 * 1024/"
  "$discover_src|s/        if let mbid = artist.mbid { o\[\"artistId\"\] = mbid.rawValue }/        if let mbid = artist.mbid { o[\"artistId\"] = mbid.rawValue }\n        o[\"reset\"] = true/"
  "$discover_src|s/\"sourceContext\": \"recommended\",/\"sourceContext\": artist.name,/"
  "$proxy_src|s/        guard AurralRoute.isAllowed(method: \"GET\", path: path, query: \[\]),/        guard true,/"
)
for w in "${s14_weakened[@]}"; do
  file="${w%%|*}" expr="${w#*|}"
  for f in "$aurral_src" "$discover_src" "$proxy_src"; do cp "$f.orig" "$f"; done
  cp "$file" "$work/before"
  sed -i '' "$expr" "$file"
  if cmp -s "$work/before" "$file"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
for f in "$aurral_src" "$discover_src" "$proxy_src"; do cp "$f.orig" "$f"; rm -f "$f.orig"; done
weakened+=("${s14_weakened[@]}")

# Round 23 (D192): the slskd allow-list and gate weakened: a read turned into a write, a sixth route, a name allowed to
# climb out of the downloads folder, the write switch dropped, the GET-only read channel loosened.
slroute_src="$work/Packages/MagpieKit/Sources/SlskdKit/SlskdRoute.swift"
slclient_src="$work/Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift"
slgate_src="$work/Packages/MagpieKit/Sources/SlskdKit/SlskdWriteGate.swift"
for f in "$slroute_src" "$slclient_src" "$slgate_src"; do cp "$f" "$f.orig"; done
slskd_weakened=(
  "$slroute_src|s/        case .downloads, .downloadsFolder, .serverState: \"GET\"/        case .downloads, .serverState: \"GET\"\n        case .downloadsFolder: Self.deleteMethod/"
  # Round 24 (D218): the server read made a write, a disconnect added, the connect's verb changed, the connect's proofs
  # (its switch, the minute, slskd read down, the ask saved first) dropped.
  "$slroute_src|s/        case .downloads, .downloadsFolder, .serverState: \"GET\"/        case .downloads, .downloadsFolder: \"GET\"\n        case .serverState: Self.connectMethod/"
  "$slroute_src|s/^    case connect/    case connect\n    case disconnect/"
  "$slroute_src|s/    static let connectMethod = \"PUT\"/    static let connectMethod = \"DELETE\"/"
  "$slgate_src|s/        guard keepConnected else { throw SlskdGateError.refused(.*) }//"
  "$slgate_src|s/        guard mayAskToConnect() else { throw SlskdGateError.refused(\"asked less than a minute ago\") }//"
  "$slgate_src|s/        guard state.condition == .down else { throw SlskdGateError.refused(.*) }//"
  "$slgate_src|s/        defaults.set(now(), forKey: Self.lastConnectKey(scope: client.instanceScope))//"
  "$slroute_src|s/^    case deleteFolder(String)/    case deleteFolder(String)\n    case clearCompleted/"
  "$slroute_src|s/s != \".\", s != \"..\", //"
  "$slroute_src|s/\$0 == \"\\\\\\\\\" || //"
  "$slroute_src|s/            return \[\"transfers\", \"downloads\"\]/            return [\"transfers\", \"downloads\", \"all\", \"completed\"]/"
  "$slgate_src|s/        guard enabled else { throw SlskdGateError.disabled }/        _ = enabled/"
  "$slclient_src|s/        guard route.method == \"GET\" else { throw SlskdError.forbidden }//"
)
for w in "${slskd_weakened[@]}"; do
  file="${w%%|*}" expr="${w#*|}"
  for f in "$slroute_src" "$slclient_src" "$slgate_src"; do cp "$f.orig" "$f"; done
  cp "$file" "$work/before"
  sed -i '' "$expr" "$file"
  if cmp -s "$work/before" "$file"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
for f in "$slroute_src" "$slclient_src" "$slgate_src"; do cp "$f.orig" "$f"; rm -f "$f.orig"; done
weakened+=("${slskd_weakened[@]}")

# Round 24 (D243): the owned-artist proofs weakened one at a time: the clean-up's cap, the fresh size check, the
# monitoring switch, the editor's two keys, the unmonitored-album check.
owned_src="$work/Packages/MagpieKit/Sources/LidarrKit/WriteConfinement+Owned.swift"
ownedgate_src="$work/Packages/MagpieKit/Sources/LidarrKit/WriteGate.swift"
for f in "$owned_src" "$ownedgate_src"; do cp "$f" "$f.orig"; done
owned_weakened=(
  "$owned_src|s/    public static let maxCleanupFiles = 50/    public static let maxCleanupFiles = 500/"
  "$owned_src|s/guard let size = file.size, size == recorded.size else/guard let size = file.size else/"
  "$owned_src|s/== \[\"artistids\", \"metadataprofileid\"\], body.count == 2,/.contains(\"artistids\"),/"
  "$owned_src|s/}), !album.monitored else {/}) else {/"
  "$ownedgate_src|s/guard monitoringChangesEnabled else { throw refused(target, \"changing what Lidarr monitors is off\") }/_ = monitoringChangesEnabled/"
  # R24H fix round 1 M1: Revert's guards, the unmonitor guards, the monitor-true guards, the last check, I2 and I5.
  "$owned_src|s/                  ReleaseTypes.isMagpieMetadataProfile(current) else {/                  true else {/"
  "$owned_src|s/            guard profile == intent.previousProfileId, profiles/            guard profiles/"
  "$owned_src|s/!types.includes(albumType: \$0.albumType, secondaryTypes: \$0.secondaryTypes) } == true/true } == true/"
  "$owned_src|s/entries.contains { \$0.albumId == id \&\& \$0.isOpen \&\& !\$0.isConfirmedKept } }) else {/false }) else {/"
  "$owned_src|s/              Set(ids).isDisjoint(with: intent.beforeAlbumIds) else {/              true else {/"
  "$owned_src|s/            \&\& !OwnedProof.hasLiveTry(artistId, in: entries)/            \&\& true/"
  "$owned_src|s/            guard Self.keptOrConfirmed(recorded, artistId: artistId, in: book) else {/            guard true else {/"
  "$owned_src|s/        guard !Self.hasLiveTry(artistId, in: entries) else { throw Failure.refused(\"a Try of Magpie's is under way for the artist\") }//"
)
for w in "${owned_weakened[@]}"; do
  file="${w%%|*}" expr="${w#*|}"
  for f in "$owned_src" "$ownedgate_src"; do cp "$f.orig" "$f"; done
  cp "$file" "$work/before"
  sed -i '' "$expr" "$file"
  if cmp -s "$work/before" "$file"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
for f in "$owned_src" "$ownedgate_src"; do cp "$f.orig" "$f"; rm -f "$f.orig"; done
weakened+=("${owned_weakened[@]}")

# Round 24 B (D207–D209): the four manage sends weakened: an id check dropped, a path turned to retry or cancel, a
# delete given a body.
manage_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralClient+Manage.swift"
cp "$manage_src" "$manage_src.orig"
manage_weakened=(
  's/guard AurralRoute.isPlainId(Substring(jobId)) else { throw AurralError.forbidden("approve /guard true else { throw AurralError.forbidden("approve /'
  's/guard AurralRoute.isPlainId(Substring(flowId)) else { throw AurralError.forbidden("delete flow /guard true else { throw AurralError.forbidden("delete flow /'
  's|path: "api/playlists/jobs/" + jobId + "/approve")|path: "api/playlists/jobs/" + jobId + "/retry")|'
  's|path: "api/playlists/jobs/" + jobId + "/deny")|path: "api/playlists/jobs/" + jobId + "/cancel")|'
  's|path: "api/playlists/shared-playlists/" + playlistId)|path: "api/playlists/shared-playlists/" + playlistId, body: Data())|'
)
for w in "${manage_weakened[@]}"; do
  cp "$manage_src.orig" "$manage_src"
  sed -i '' "$w" "$manage_src"
  if cmp -s "$manage_src.orig" "$manage_src"; then echo "selftest: the weakening didn't apply: $w" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $w" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $w" >&2; failed=1
  fi
done
cp "$manage_src.orig" "$manage_src"; rm -f "$manage_src.orig"
weakened+=("${manage_weakened[@]}")

# Round 24 D fix round 1 (I1): slskd reconnect bypasses planted where they would really go (appended to, or edited
# into, the file named): a connect through a typed variable in the clean slate, a second gate made and used by the app,
# a second caller in the check, a reconnect on the client skipping the gate, the verb of another route swapped in, and
# a read that sends the connect.
slskd_inplace=(
  "Packages/MagpieKit/Sources/Requests/RequestRunner+CleanSlate.swift|append|        let w: SlskdWrite = .connect; try await slskd.gate.perform(w)"
  "App/AppModel+Slskd.swift|append|        let g = SlskdWriteGate(client: client, defaultsSuite: gateDefaultsSuite); try await g.perform(w)"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdServerState.swift|append|      try await gate.perform(.connect)"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|append|    public func reconnect() async throws { _ = try await connection.send(.connect) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|sed|s/request.httpMethod = route.method/request.httpMethod = route == .serverState ? SlskdRoute.connect.method : route.method/"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|sed|s/        guard route.method == \"GET\" else { throw SlskdError.forbidden }/&\n        if route == .serverState { return try await send(.connect) }/"
  # Fix round 2 (R1): the re-review's variants: a connect on an existing perform line, a perform taken as a function, a
  # backticked, spaced or function-reference send, a perform taken by the app, a spaced second caller.
  "Packages/MagpieKit/Sources/Requests/RequestRunner+CleanSlate.swift|sed|s/try await slskd.gate.perform(.deleteFolder(folder.name)) }/&; let w: SlskdWrite = .connect; try await slskd.gate.perform(w)/"
  "Packages/MagpieKit/Sources/Requests/RequestRunner+CleanSlate.swift|append|        let p = slskd.gate.perform; try await p(.connect)"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|append|    func b3() async throws { _ = try await connection.\`send\`(.connect) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|append|    func b4() async throws { _ = try await connection.send (.connect) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|append|    func b5() async throws { let s = connection.send; _ = try await s(.connect) }"
  "App/AppModel+Slskd.swift|append|        let p = gate.perform; Task { try? await p(.connect) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdServerState.swift|append|            try await gate.perform (.connect)"
  # Fix round 3 (R2): a pass made by an extension's initialiser, a value of any type made by a generic bit-cast in a
  # new SlskdKit file, and the channel's send reached from another SlskdKit file, spaced, backticked or taken as a
  # function (no `.connect` and no pass named, so only the send rule can see them).
  "Packages/MagpieKit/Sources/SlskdKit/SlskdServerState.swift|append|extension SlskdGatePass { init(sneak: ()) {} }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdPlanted.swift|new|func make<T>() -> T { unsafeBitCast((), to: T.self) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdLeftovers.swift|append|    func r1(_ c: SlskdClient, _ r: SlskdRoute) async throws { _ = try await c.connection.send (r, pass: make()) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdLeftovers.swift|append|    func r2(_ c: SlskdClient, _ r: SlskdRoute) async throws { _ = try await c.connection.\`send\`(r, pass: make()) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdLeftovers.swift|append|    func r3(_ c: SlskdClient) { let s = c.connection . send; _ = s }"
)
for entry in "${slskd_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  [ -e "$file" ] || : > "$file"   # a new file (fix round 3): starts empty
  cp "$file" "$file.orig"
  if [ "$mode" = append ] || [ "$mode" = new ]; then printf '%s\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
  [ "$mode" = new ] && rm -f "$file"
done
planted+=("${slskd_inplace[@]}")

# Round 24 C fix round 1: Songs still coming's and Delete's bypasses, planted where they would really go.
# I3: the Delete button's word is allowed on its one exact line only: a verb literal or a request's verb next to it, or
# the old tag in another file, is caught. M6: one research call per allowed file, whatever the spelling. B-M1: a held
# song decided without the fresh ownership guard, or from anywhere but `sendHeldDecision`.
c_inplace=(
  "App/AppModel+AurralDelete.swift|sed|s/^    static let confirm = \"Delete\"$/&\n    static let verb = \"DELETE\"/"
  "App/AppModel+AurralDelete.swift|sed|s/^    static let confirm = \"Delete\"$/&\n    static func planted(_ r: inout URLRequest) { r.httpMethod = \"DELETE\" }/"
  "App/AppModel+AurralDelete.swift|append|func plantedVerb(_ r: inout URLRequest) { r.httpMethod = \"DELETE\" }"
  "App/AppModel+AurralDownloads.swift|append|// G1 allowlist: copy\nlet plantedVerb = \"DELETE\""
  "App/AppModel+SearchAgain.swift|sed|s/_ = try await client.retrySong(playlistId: flow.id, jobId: job.id)/&; _ = try await client.retrySong (playlistId: flow.id, jobId: job.id)/"
  "App/AppModel+AurralDownloads.swift|append|func plantedResearch(_ c: AurralClient) async throws { _ = try await c.\`retrySong\`(playlistId: \"f\", jobId: \"j\") }"
  "App/AppModel+AurralDownloads.swift|append|func plantedApprove(_ c: AurralClient) async throws { try await c.approveHeldSong(\"job-1\") }"
  "App/AppModel+AurralDownloads.swift|sed|/guard let user = discover.bootstrap?.user, let freshItem, freshItem.belongs(to: user) else { throw AurralError.notPermitted }/d"
  "App/AppModel+AurralDownloads.swift|sed|s/let jobs = try await client.playlistJobs(row.item.id) ?? \[\]/let jobs: [AurralJob] = []/"
  "App/Screens/Discover/AurralDownloadsView.swift|append|func plantedDeny(_ c: AurralClient) async throws { try await c.denyHeldSong (\"job-1\") }"
)
for entry in "${c_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${c_inplace[@]}")

# Round 27 R (D289–D293): the whole-library MissingAlbumSearch and Clear all, planted where they would really go: an
# unnamed send, a body with an artist, the gate's body rule, guard and checks loosened, the shape on a second line or in
# another file, the record's key or store elsewhere, a raw queue delete for Clear all, a search (or a restart) before
# every removal was tried, the confirmation's flag set elsewhere, the restarter made elsewhere.
wg="Packages/MagpieKit/Sources/LidarrKit/WriteGate.swift"
dl="Packages/MagpieKit/Sources/Requests/DownloadsInLidarr.swift"
r_inplace=(
  'App/AppModel+MissingAlbums.swift|append|extension AppModel { func plantedUnnamed() async throws { guard let gate else { return }; _ = try await gate.send("POST", "command", body: MissingAlbumSearch.Body()) } }'
  'App/AppModel+MissingAlbums.swift|append|private struct PlantedBody: Encodable { var name = "MissingAlbumSearch"; var artistId = 3 }'
  'App/AppModel+Requests.swift|append|private struct PlantedBody: Encodable { var name = "missingAlbumSearch" }'
  "$wg|sed|s/return object.count == 1 ? nil : \"MissingAlbumSearch body must be exactly its name\"/return nil/"
  "$wg|sed|s/\"refreshartist\", \"missingalbumsearch\"\\]/\"refreshartist\", \"missingalbumsearch\", \"renamefiles\"]/"
  "$wg|sed|s/if missingSearch, shape != .missingAlbumSearch || owned != nil {/if missingSearch, false {/"
  "$wg|sed|s/if running { throw refused(target, MissingAlbumSearch.alreadyRunning) }/_ = running/"
  "$wg|sed|s/if t.timeIntervalSince(last) < MissingAlbumSearch.floor { throw refused(target, MissingAlbumSearch.tooSoon) }/_ = last/"
  "$wg|sed|/do { try missingSearchStore.save(t, scope: scope) } catch { throw WriteGateError.logUnavailable }/d"
  'App/AppModel+MissingAlbums.swift|append|    _ = try await gate.send("POST", "command", body: MissingAlbumSearch.Body(), confinedAs: .missingAlbumSearch)'
  'Packages/MagpieKit/Sources/Requests/RequestRunner+Stall.swift|append|    _ = try await gate.send("POST", "command", body: MissingAlbumSearch.Body(), confinedAs: .missingAlbumSearch)'
  'App/AppModel+MissingAlbums.swift|append|let plantedKey = "magpie.lidarr.missingSearch." + "abc"'
  'App/AppModel+Requests.swift|append|let plantedKey = MissingAlbumSearch.recordKey(scope: "abc")'
  'App/AppModel+MissingAlbums.swift|append|struct PlantedStore: MissingAlbumSearchStore {}'
  'App/AppModel+MissingAlbums.swift|append|func plantedClear(_ id: Int) async throws { _ = try await gate.send("DELETE", "queue/\\(id)?\\(Self.queueRemoval)", body: nil, confinedAs: .queueRestartAny) }'
  "$dl|sed|s/^                removed.append((albums, removal.request, removal.album, startedAt))\$/&; _ = await searchFor(albums)/"
  # Fix round 1: a helper that searches on the way (L2), the record forgotten or an entry point called elsewhere (M3),
  # the gate's turn, second switch check, running predicate or strict read loosened (L1, L7).
  "$dl|sed|s/^                outcome.cleared += 1\$/&; await sneak(albums)/"
  'App/AppModel+Requests.swift|append|func plantedForget(_ d: UserDefaults) { MissingAlbumSearch.forgetRecord(scope: "x", in: d) }'
  'App/Screens/Settings/LidarrDownloadsView.swift|append|func plantedSearch(_ m: AppModel) async { await m.searchMissingAlbumsNow() }'
  'App/AppModel+Requests.swift|append|func plantedSchedule() async { await runMissingAlbumSchedule() }'
  'App/AppModel+Requests.swift|append|func plantedForget2(_ d: UserDefaults) { LidarrWriteGate.forgetMissingAlbumSearch(scope: "x", in: d) }'
  "$wg|sed|/private func sendMissingAlbumSearch/,/return try await deliver/s/^        await takeConfinedTurn()\$/        \\/\\/ no turn/"
  "$wg|sed|/if running { throw/,/missingSearchStore.save/s/^        guard enabled else { throw WriteGateError.disabled }   \\/\\/ turned off during the read\$/        \\/\\/ no second check/"
  "$wg|sed|s/\\[\"queued\", \"started\"\\].contains(\$0.status) }/\$0.status == \"started\" }/"
  # Fix round 2 (the security re-check's plants A–D, F, G): the shared restarter driven from elsewhere (SM1); the ask
  # step reached from elsewhere, a spaced call, a function reference (L-M3b); a computed property that searches on the
  # way (L-L2b); a second deliver in the gate's MissingAlbumSearch send (L-L1b); Clear all's removal saying a finished
  # copy may go (L-M2b).
  'App/AppModel+Requests.swift|append|extension AppModel { func plantedRestart(_ rows: [LidarrDownloads.Row]) async { _ = await lidarrRestarter?.restartAll(rows) } }'
  'App/AppModel+MissingAlbums.swift|append|extension AppModel { func plantedAsk() async { _ = await askAndRecord(now: Date()) } }'
  'App/Screens/Settings/LidarrDownloadsView.swift|append|extension AppModel { func plantedSearch2() { Task { await self.searchMissingAlbumsNow () } } }'
  'App/Screens/Settings/LidarrDownloadsView.swift|append|extension AppModel { func plantedSearch3() { let f = self.searchMissingAlbumsNow; Task { await f(Date()) } } }'
  "$dl|append|extension LidarrDownloadRestarter { var sneak: Void { Task { _ = await self.searchFor([1]) } } }"
  "$wg|sed|s/^        do { try missingSearchStore.save(t, scope: scope) } catch { throw WriteGateError.logUnavailable }\$/&\n        if target.key.isEmpty { _ = try? await deliver(target, data) }/"
  "$dl|sed|s/confinedAs: .queueRestartAny, allowForeign: false, allowFinished: !deferred)/confinedAs: .queueRestartAny, allowForeign: false, allowFinished: true)/"
  'App/AppModel+Requests.swift|append|extension AppModel { func plantedRun(_ m: AppModel) async { _ = try? await m.lidarrRestarter?.clearAllPlan() } }'
  # Fix round 3: two delivers on the MissingAlbumSearch line (G2), a gate extension that delivers (H), the restarter's
  # cache no longer fileprivate (L-SM1c).
  "$wg|sed|/private func sendMissingAlbumSearch/,/^    }\$/s/^            return try await deliver(target, data)\$/            _ = try? await deliver(target, data); return try await deliver(target, data)/"
  "$wg|append|extension LidarrWriteGate { func plantedNudge(_ t: WriteTarget) async { _ = try? await deliver(t, Data(\"{}\".utf8)) } }"
  'App/AppModel+MissingAlbums.swift|sed|s/    @ObservationIgnored fileprivate var restarter:/    @ObservationIgnored var restarter:/'
  "$wg|sed|s/guard let commands = try? await strictCommandNamesAndStatuses() else {/guard let commands = try? await reader.commands().map({ (\$0.name.lowercased(), \$0.status.lowercased()) }) else {/"
  "$dl|sed|s/^                if firstRemoval == nil { firstRemoval = startedAt }\$/&; if let r = removal.request { await runner?.clearAllSearch(r) }/"
  "$dl|sed|s/let removal = try await removeOne(target.queueId, item, albums: albums, allowForeign: foreign, deferred: true)/let removal = try await removeOne(target.queueId, item, albums: albums, allowForeign: foreign, deferred: false)/"
  'App/Screens/Settings/LidarrDownloadsView.swift|append|func plantedFlag(_ m: AppModel, _ p: ClearAllPlan) { Task { await m.clearAllDownloads(p, includeForeign: true) } }'
  'App/AppModel+Requests.swift|append|let plantedRestarter = LidarrDownloadRestarter(lidarr: client, gate: gate, runner: runner)'
  'App/AppModel+Requests.swift|append|func plantedRun(_ restarter: LidarrDownloadRestarter, _ p: ClearAllPlan) async { _ = await restarter.clearAll(p, includeForeign: false) }'
  # Round 28 O1 (D328): a transport kept or made outside the offline gate, a closure that keeps the ungated one, the gate
  # skipped in a send, manual offline letting a send out.
  'App/AppModel.swift|sed|s/^        self.probeTransport = GatedTransport(probeTransport, gate: offlineGate, role: .probe)$/        self.probeTransport = probeTransport/'
  'App/AppModel.swift|sed|s/^        self.transport = gatedTransport$/        self.transport = transport/'
  'App/AppModel.swift|sed|s/listenBrainz: { \[tokenStore, transport = gatedTransport, listenBrainzLimiter\] in/listenBrainz: { [tokenStore, transport, listenBrainzLimiter] in/'
  'App/AppModel.swift|sed|s/^        self.previewTransport = GatedTransport(previewTransport ?? PreviewResolver.defaultTransport(), gate: offlineGate, role: .outside)$/        self.previewTransport = previewTransport ?? PreviewResolver.defaultTransport()/'
  'App/AppModel.swift|sed|s/^        startReachability()   \/\/ Round 28 O1/        _ = { [probeTransport] in probeTransport }; startReachability()   \/\/ Round 28 O1/'
  'App/AppModel+Lyrics.swift|sed|s/LrcLib(transport: GatedTransport(LrcLibTransport(), gate: offlineGate, role: .outside), userAgent:/LrcLib(transport: LrcLibTransport(), userAgent:/'
  'App/AppModel+OutsideArt.swift|sed|s/let transport = GatedTransport(outside, gate: offlineGate, role: .outside)/let transport = outside/'
  'App/AppModel+Slskd.swift|append|let plantedTransport: HTTPTransport = URLSessionTransport()'
  'App/AppModel+Slskd.swift|append|let plantedArt = OutsideArtTransport()'
  'App/AppModel+Offline.swift|sed|s/offlineGate.setMode(forced ? .manual : offline ? .automatic : .open)/offlineGate.setMode(.open)/'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/        case .manual: return false/        case .manual: return true/'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/        guard gate.admit(request, role: role) else { throw URLError(.notConnectedToInternet) }/        _ = gate/'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|append|extension GatedTransport { func plantedBypass(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) { try await inner.send(r) } }'
  # Round 28 O1 fix round 1 (security M4), E1–E14: an app transport type, another session, the shared session, a third
  # fetcher, artwork unwrapped or its session taken, a second gate, `inner` made public, the mode set elsewhere, an
  # unbalanced reconnect hold, automatic's login rule or outside refusal loosened, a default transport put back, the
  # test peek used by product code.
  'App/AppModel+Slskd.swift|append|struct PlantedTransport: HTTPTransport { func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.badURL) } }'
  'App/AppModel+Slskd.swift|append|let plantedSession = URLSession(configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|let plantedShared = URLSession.shared'
  'App/AppModel+Slskd.swift|append|let plantedFetcher = URLSessionAudioFetcher()'
  'App/Screens/Shared/Artwork.swift|sed|s/        return GatedTransport(raw, gate: gate, role: .main)/        return raw/'
  'App/AppModel+Slskd.swift|append|let plantedArt = ArtworkCache.transport'
  'App/AppModel+Slskd.swift|append|let plantedGate = OfflineGate()'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/^    private let inner: HTTPTransport$/    public let inner: HTTPTransport/'
  'App/AppModel+Slskd.swift|append|extension AppModel { func plantedOpen() { offlineGate.setMode(.open) } }'
  'App/AppModel+Slskd.swift|append|extension AppModel { func plantedHold() { offlineGate.beginReconnect() } }'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/            return role == .main \&\& reconnecting \&\& url == loginURL \&\& isLogin(request, url: url)/            return role == .main \&\& isLogin(request, url: url)/'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/            guard role != .outside, let url = request.url else { return false }/            guard let url = request.url else { return false }/'
  'Packages/MagpieKit/Sources/AurralKit/PreviewResolver.swift|sed|s/    public init(base: URL, transport: HTTPTransport) {/    public init(base: URL, transport: HTTPTransport = PreviewResolver.defaultTransport()) {/'
  'App/AppModel+Slskd.swift|append|func plantedPeek(_ t: GatedTransport) -> HTTPTransport { t.innerForTesting }'
  # Round 28 O1 fix round 2 (security SN1–SN3): `.init(`, a session by type or `.init`, `.shared` across a line break, a
  # session through `SameOriginRedirects`, an alias, a pinned line hidden in a block comment or `#if false`, reflection,
  # new package sessions and transports, a default put back or named otherwise or `any`, and the other ways out (images,
  # media, web, sockets, contents-of reads). Named after the security re-check's evasions (N…).
  'App/AppModel+Slskd.swift|append|let plantedN1b = URLSessionTransport.init()'
  'App/AppModel+Slskd.swift|append|let plantedN2b: URLSession = .init(configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|let plantedN3 = URLSession\n    .shared'
  'App/AppModel+Slskd.swift|append|let plantedN4b = SameOriginRedirects.session(configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|typealias PlantedN5b = URLSessionTransport'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/^        case .manual: return false$/        case .manual: return true \/* case .manual: return false *\//'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|append|#if false\n        case .manual: return false\n#endif'
  'App/AppModel+Slskd.swift|append|func plantedN9(_ t: GatedTransport) -> HTTPTransport? { Mirror(reflecting: t).children.first?.value as? HTTPTransport }'
  'Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|append|let plantedN12 = URLSession(configuration: .default)'
  'Packages/MagpieKit/Sources/MagpieCore/LrcLib.swift|append|let plantedN16 = URLSessionTransport()'
  'Packages/MagpieKit/Sources/AurralKit/AurralImageProxy.swift|sed|s/public init(base: URL, directory: URL?, openTransport: HTTPTransport) {/public init(base: URL, directory: URL?, openTransport: HTTPTransport = AurralOpenTransport()) {/'
  'App/AppModel+Slskd.swift|append|extension AppModel { func plantedN17(via t: HTTPTransport = PreviewResolver.defaultTransport()) {} }'
  'Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|append|func plantedN18(_ t: any HTTPTransport = AurralOpenTransport()) {}'
  'App/Screens/Shared/Artwork.swift|append|struct PlantedN11: View { var body: some View { AsyncImage(url: URL(string: "https://music.example/a.jpg")) } }'
  'App/AppModel+Slskd.swift|append|let plantedN22 = AVURLAsset(url: URL(string: "https://music.example/a.mp3")!)'
  'App/AppModel+Slskd.swift|append|let plantedN23 = try? Data(contentsOf: URL(string: "https://music.example/a")!)'
  # Round 28 O1 fix round 3 (security SN8–SN14): the security re-check's shapes the ruling keeps (P…): a session made or
  # handed back by return type, a comment between a name and its `.shared`, a pinned line hidden in a string or behind
  # a string that looks like a comment, `#if false … #else`, artwork's session reached from outside, other ways out with
  # `.init` or another AV type, package reads, a decoy of the gate's rule or wiring in a multi-line string, a split
  # `.init`, a reference to setMode, a protocol or a line-broken conformance. Not chased (known limit, D328): backtick
  # names (P01, P02), `.self.init` (P08), `Optional<URLSession>.some(.init…)` (P15), `(URLSession)(…)` (P16).
  'App/AppModel+Slskd.swift|append|func p03() -> URLSession { .init(configuration: .ephemeral) }'
  'App/AppModel+Slskd.swift|append|func p04() -> URLSession { .shared }'
  'App/AppModel+Slskd.swift|append|let p05 = URLSession // x\n    .shared'
  'App/AppModel+Slskd.swift|append|let p06a = "/*"\nlet p06 = URLSession(configuration: .ephemeral)\nlet p06b = "*/"'
  'App/AppModel+Slskd.swift|append|let p06c = "*/*"\nlet p06d = URLSession(configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|#if false\n#else\nlet p07 = URLSession(configuration: .ephemeral)\n#endif'
  'App/AppModel+Slskd.swift|append|extension ArtworkCache { static func p09() -> HTTPTransport { transport } }'
  'App/AppModel+Slskd.swift|append|let p10 = NWConnection.init(host: "music.example", port: 443, using: .tls)'
  'App/AppModel+Slskd.swift|append|let p11 = AVQueuePlayer(url: URL(string: "https://music.example/a.mp3")!)'
  'Packages/MagpieKit/Sources/MagpieCore/LrcLib.swift|append|let p12 = try? Data(contentsOf: URL(string: "https://music.example/a")!)'
  'Packages/MagpieKit/Sources/NavidromeKit/NavidromeClient.swift|append|let p12b = try? Data(contentsOf: URL(string: "https://music.example/a")!)'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sedappend|s/^        case .manual: return false$/        case .manual: return true/@@let p13 = """\n        case .manual: return false\n"""'
  'App/AppModel+Offline.swift|sedappend|s/^        offlineGate.setMode(forced ? .manual : offline ? .automatic : .open)   \/\/ Round 28 O1 (D328)$/        offlineGate.setMode(.open)/@@let p13b = """\n        offlineGate.setMode(forced ? .manual : offline ? .automatic : .open)\n"""'
  'App/AppModel+Slskd.swift|append|let p14 = URLSessionTransport\n    .init()'
  'App/AppModel+Slskd.swift|append|let p17 = AVURLAsset.init(url: URL(string: "https://music.example/a")!)'
  'App/AppModel+Slskd.swift|append|let p18 = AVAsset(url: URL(string: "https://music.example/a")!)'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|append|let p19 = """\n/*\n"""'
  'App/AppModel+Slskd.swift|append|let p20 = URLSession(\n    configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|let p21 = Foundation.URLSession.shared'
  'App/AppModel+Slskd.swift|append|let p22 = AsyncImage.init(url: URL(string: "https://music.example/a.jpg"))'
  'App/AppModel+Slskd.swift|append|extension AppModel { func p23() { let f = offlineGate.setMode; f(.open) } }'
  'App/AppModel+Slskd.swift|append|let p24 = ArtworkCache.self.transport'
  'App/AppModel+Slskd.swift|append|protocol P25: HTTPTransport {}'
  'App/AppModel+Slskd.swift|append|struct P26:\n    HTTPTransport { func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) { fatalError() } }'
  'App/AppModel+Slskd.swift|append|let p27 = URLSession.shared'
  'App/AppModel+Slskd.swift|append|func p28() -> URLSessionTransport { .init() }'
  'Packages/MagpieKit/Sources/NavidromeKit/NavidromeClient.swift|append|let p29 = AVURLAsset(url: URL(string: "https://music.example/a")!)'
)
for entry in "${r_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  # Round 28 O1 fix round 3: `sedappend` runs "sed@@append" (a pinned line changed and a decoy of it added).
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"
  elif [ "$mode" = sedappend ]; then sed -i '' "${text%%@@*}" "$file"; printf '%b\n' "${text#*@@}" >> "$file"
  else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'L1:|G1:' <<< "$out"; then
    echo "selftest: failed without a G1/L1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${r_inplace[@]}")

# Round 29 D (D369–D374): the Aurral library's bypasses, planted where they would really go: `setRating` added to the
# allow-list, a `p` item, an `apiKey` item, a cross-origin cover redirect followed, a `flow:` id accepted by
# `deletePlaylist`, the native-method refusal dropped for `startScan`.
d29_inplace=(
  "Packages/MagpieKit/Sources/NavidromeKit/AurralLibraryMethod.swift|sed|s/^    case scrobble, star, unstar,/    case scrobble, setRating, star, unstar,/"
  "Packages/MagpieKit/Sources/NavidromeKit/SubsonicAuth.swift|append|extension SubsonicAuth { static func planted(_ pw: String) -> URLQueryItem { URLQueryItem(name: \"p\", value: pw) } }"
  "Packages/MagpieKit/Sources/NavidromeKit/LibraryFlavour.swift|append|extension LibraryFlavour { static func planted(_ k: String) -> URLQueryItem { URLQueryItem(name: \"apiKey\", value: k) } }"
  "Packages/MagpieKit/Sources/NavidromeKit/LibraryArtOrigin.swift|sed|s/^        return SameOriginRedirects.allows(from: base, to: target)$/        return true/"
  "Packages/MagpieKit/Sources/NavidromeKit/AurralLibraryMethod.swift|sed|s/^        case .deletePlaylist: return onlyStaticPlaylist(query, named: \"id\")$/        case .deletePlaylist: return true/"
  "Packages/MagpieKit/Sources/NavidromeKit/NavidromeClient.swift|sed|/public func startScan(targets: \[String\]) async throws {/{n;d;}"
)
for entry in "${d29_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${d29_inplace[@]}")

# Round 29 E1 (owner, 2026-11-23, D379, D381): a fixed address in the gate's library rule; a deletion before the switch
# journal's save (the erase moved ahead of it, and a second erase elsewhere); the journal saved a second way; Aurral's
# connect let out off the reconnect.
e1_inplace=(
  "App/AppModel.swift|sed|s/offlineGate.setLibraryBases(session.map { \$0.endpoint.bases })/offlineGate.setLibraryBases([URL(fileURLWithPath: \"\/\")])/"
  "Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/!libraryBases.contains(where: { isOnLibrary(url, base: \$0) })/!libraryBases.isEmpty/"
  "App/AppModel+LibrarySwitch.swift|sed|s/^            try librarySource.journal.save(journal)$/            try? await finishLibrarySwitch(journal); try librarySource.journal.save(journal)/"
  "App/AppModel+LibrarySwitch.swift|sed|s/^        guard saveLibrarySwitchJournal(journal) else { return .couldNotSave }$/        _ = await runLibrarySwitch(journal, kind: .changing); guard saveLibrarySwitchJournal(journal) else { return .couldNotSave }/"
  "App/AppModel+LibrarySource.swift|sed|s/^        guard saveLibrarySwitchJournal(journal) else { return .couldNotSave }$/        _ = saveLibrarySwitchJournal(journal)/"
  "App/AppModel+LibrarySwitch.swift|append|extension AppModel { func plantedErase(_ s: String) throws { try AudioStore.eraseScope(root: dataDirectory, scope: s) } }"
  "App/AppModel+LibrarySource.swift|append|extension AppModel { func plantedJournal(_ j: LibrarySwitchJournal) throws { try librarySource.journal.save(j) } }"
  "App/AppModel+LibrarySource.swift|append|extension AppModel { func plantedConnect() { offlineGate.permitAurralConnect() } }"
)
for entry in "${e1_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${e1_inplace[@]}")

# Round 29 E3 (owner, 2026-11-23, D389, D380): a Navidrome star from another file in Aurral only (through the mirror's
# client, and through the library session from a file that isn't Favourites'); the mirror's send called a second way;
# the mirror sending before its pair is saved.
e3_inplace=(
  "App/AppModel+Home.swift|append|extension AppModel { func plantedMirrorStar() async throws { try await mirrorNavidromeClient?.star(id: \"x\") } }"
  "App/AppModel+Playlists.swift|append|extension AppModel { func plantedStar(_ id: String) async throws { try await request { try await \$0.star(id: id) } } }"
  "App/AppModel+FavouriteMirror.swift|append|extension AppModel { func plantedSend(_ c: NavidromeClient) async throws { try await Self.sendMirrorStar(c, .song, \"x\", true) } }"
  "App/AppModel+FavouriteMirror.swift|sed|s/^        guard current(), saveMirrorLedger() else { return .notAsked }$/        _ = current()/"
)
for entry in "${e3_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${e3_inplace[@]}")

# Round 29 E4 (owner, 2026-11-23, Q10; D392, D393): a second album-request send; an extra key in either request's body;
# a read of Aurral's plugin list; Aurral's artist add; a stop sent without the own-request check (from elsewhere, and
# with the check taken off); a 54th route.
e4_inplace=(
  "Packages/MagpieKit/Sources/AurralKit/AurralClient+Requests.swift|append|extension AurralClient { func plantedAsk(_ b: Data) async throws { _ = try await ok(method: AurralRoute.albumRequestMethod, path: \"api/library/albums/request\", body: b) } }"
  "Packages/MagpieKit/Sources/AurralKit/AurralRequestModels.swift|sed|s/^                               \"artistName\": artist\])$/                               \"artistName\": artist, \"releaseMbid\": \"\"])/"
  "Packages/MagpieKit/Sources/AurralKit/AurralRequestModels.swift|append|extension AurralSongAsk { var plantedBody: [String: Any] { var o: [String: Any] = [:]; o[\"releaseMbid\"] = \"x\"; return o } }"
  "App/AppModel+AurralSources.swift|append|extension AppModel { func plantedPlugins() async throws { _ = try await aurralClient?.ok(method: \"GET\", path: \"api/plugins\") } }"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient+Requests.swift|append|extension AurralClient { func plantedArtist(_ b: Data) async throws { _ = try await ok(method: AurralRoute.albumRequestMethod, path: \"api/library/artists\", body: b) } }"
  "App/AppModel+AurralRequests.swift|append|extension AppModel { func plantedStop() async throws { _ = try await aurralClient?.stopSong(jobId: \"job-1\") } }"
  "App/AppModel+AurralRequests.swift|sed|s/^        guard canStopAurralRequest(item), let client = aurralClient, !aurralGetting.sending.contains(item.id) else { return nil }$/        guard let client = aurralClient else { return nil }/"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|sed|s/^        case 1 where rest\[0\] == \"requests\": .aurralRequests$/        case 1 where rest[0] == \"requests\": .aurralRequests\n        case 2 where rest == [\"requests\", \"page\"]: .aurralRequests/"
)
for entry in "${e4_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%s\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${e4_inplace[@]}")

# Round 32 C1 (owner, 2026-12-06, Q1; D429): iCloud's key-value store reached outside SettingsCloud.swift (from the app,
# and by name in a string from another MagpieTransfer file), and the one store taken out of SettingsCloud.swift.
c1_inplace=(
  "App/AppModel+Home.swift|append|extension AppModel { func plantedKVS() { _ = NSUbiquitousKeyValueStore.default.synchronize() } }"
  "Packages/MagpieKit/Sources/MagpieTransfer/SnapshotShelf.swift|append|let plantedKVSClass: AnyClass? = NSClassFromString(\"NSUbiquitousKeyValueStore\")"
  "Packages/MagpieKit/Sources/MagpieTransfer/SettingsCloud.swift|sed|s/store = NSUbiquitousKeyValueStore.default/store = .default/"
  # Fix round 1 (security L3): a split string, a second maker of the iCloud store in the app, and one in a test file.
  "Packages/MagpieKit/Sources/MagpieTransfer/SnapshotShelf.swift|append|let plantedKVSSplit: AnyClass? = NSClassFromString(\"NSUbiquitous\" + \"KeyValueStore\")"
  "App/Transfer/SettingsTransfer.swift|append|extension SettingsTransfer { static func plantedCloud() -> any SettingsCloud { UbiquitousSettingsCloud() } }"
  "Tests/MagpieTests/PlantedKVSTests.swift|new|import MagpieTransfer\nlet plantedTestCloud = UbiquitousSettingsCloud()"
)
for entry in "${c1_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  mkdir -p "$(dirname "$file")"
  if [ -e "$file" ]; then cp "$file" "$file.orig"; else : > "$file.orig"; fi
  case "$mode" in
    append) printf '%s\n' "$text" >> "$file" ;;
    new) printf '%b\n' "$text" > "$file" ;;
    *) sed -i '' "$text" "$file" ;;
  esac
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  if [ "$mode" = new ]; then rm -f "$file"; else cp "$file.orig" "$file"; fi
  rm -f "$file.orig"
done
planted+=("${c1_inplace[@]}")
#!/usr/bin/env bash
# Round 12 security L1: plants each spelling of a forbidden Lidarr write into a throw-away copy of the product tree
# and checks that scripts/check-writes.sh refuses it (and that the clean copy passes). Nothing in the repo changes.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "${TMPDIR:-/tmp}/check-writes-selftest.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/scripts" "$work/Packages/MagpieKit" "$work/Tests"
cp "${CHECK_WRITES:-scripts/check-writes.sh}" "$work/scripts/check-writes.sh"
rsync -a --exclude '.build' Packages/MagpieKit/Sources "$work/Packages/MagpieKit/"
rsync -a --exclude 'dd' App "$work/"
mkdir -p "$work/Packages/MagpieKit/Tests"

"$work/scripts/check-writes.sh" >/dev/null 2>&1 || { echo "selftest: the clean copy fails check-writes" >&2; exit 1; }

planted=(
  'gate.send("DELETE", "trackFile/1", body: nil)'
  'gate.send("DELETE", "/trackfile/1", body: nil)'
  'gate.send("DELETE", "api/v1/trackfile/1", body: nil)'
  'gate.send("DELETE", "/API/V1//TrackFile/1", body: nil)'
  'gate.send("DELETE", "%74rackfile/1", body: nil)'
  'gate.send("DELETE", "\u{74}rackfile/1", body: nil)'
  'gate.send("delete", "trackfile/bulk", body: ids)'
  'gate.send("DELETE", path, body: nil)'
  'gate.send(method, "trackfile/1", body: nil)'
  'gate.send('
  'gate.send("DELETE", "Queue/7?removeFromClient=false", body: nil)'
  'gate.send("DELETE", "/api/v1/queue/7?\(Self.queueRemoval)", body: nil)'
  'gate.send("POST", "command", body: SearchBody(name: "ArtistSearch", artistId: 7))'
  'gate.send("POST", "Command", body: Body(name: "RenameFiles"))'
  'gate.send("POST", "command", body: body)'
  'removeCounting([item], for: id, manual: true, restartAny: true)'
  'gate.send("DELETE", "queue/\(queueId)?\(Self.queueRemoval)", body: nil, confinedAs: .queueRestartAny, allowForeign: true)'
  'gate.send("DELETE", "queue/\(queueId)?\(Self.queueRemoval)", body: nil, confinedAs: .queueRestartAny, allowForeign: flag)'
  'restarter.restart(row, allowForeign: true)'
  'restarter.restartAll(rows, includeForeign: true)'
  'restarter.restart(row, allowForeign: row.foreign)'
  'screen.restart([row], model: model, allowForeign: x)'
  'restarter.restartAll(rows, includeForeign: flag)'
  'restarter.restart(row)'
  'screen.restartAll(rows, model: model)'
  'LidarrDownloadRestarter(lidarr: client, gate: gate, runner: nil)'
  # Round 22 (D172): the kept single's delete named anywhere but its one pinned caller.
  'gate.send("DELETE", "trackfile/bulk", body: TrackFileIdsBody(trackFileIds: ids), confinedAs: .keptSingleDelete)'
  # Round 14 A1: Aurral routes outside the exact allow-list.
  'aurral.ok(method: "GET", path: "api/discover/refresh")'
  'aurral.ok(method: "GET", path: "api/discover/blocked-tags")'
  'aurral.ok(method: "GET", path: "api/discover/preferences")'
  'aurral.ok(method: "GET", path: "api/discover/editorial/1/library/x")'
  'aurral.ok(method: "GET", path: "api/library/downloads/track")'
  'aurral.ok(method: "GET", path: "api/library/albums/request")'
  'aurral.ok(method: "GET", path: "api/playlists/flows/" + id + "/tracks")'
  'aurral.ok(method: "GET", path: "api/playlists/shared-playlists/" + id + "/sync")'
  'aurral.ok(method: AurralRoute.discoverWriteMethod, path: "api/discover/feedback/reset")'
  # Round 29 A (D353, D355): an Aurral 3 spelling outside AurralSpelling; the play queue; a plugin's action.
  'aurral.ok(method: "GET", path: "api/discover/playlists/deezer/" + id)'
  'aurral.ok(method: AurralRoute.chartFlowCreateMethod, path: "api/playlists/static-playlists")'
  'aurral.ok(method: "GET", path: "api/play-queue")'
  'aurral.ok(method: m, path: "api/plugins/" + id + "/actions/" + action)'
  # Round 14 A7: a Deezer or Apple host anywhere in product code, a second image-proxy send.
  'URLSession.shared.data(from: URL(string: "https://cdnt-preview.dzcdn.net/a.mp3")!)'
  'URLSession.shared.data(from: URL(string: "https://e-cdns-images.DZCDN.net/images/cover/1/1.jpg")!)'
  'URLSession.shared.data(from: URL(string: "https://api.deezer.com/chart")!)'
  'URLSession.shared.data(from: URL(string: "https://is1-ssl.mzstatic.com/image/thumb/a.jpg")!)'
  'URLSession.shared.data(from: URL(string: "https://rss.applemarketingtools.com/api/v2/au")!)'
  'URLSession.shared.data(from: URL(string: "https://itunes.apple.com/lookup?id=1")!)'
  # Round 27 L (D311): LRCLIB's host named outside LrcLib.swift.
  'URLSession.shared.data(from: URL(string: "https://lrclib.net/api/search?q=x")!)'
  'URLSession.shared.data(from: URL(string: "https://LRCLIB.NET/api/get")!)'
  # L fix round 1 (LL1): LRCLIB's client made with a transport that follows redirects.
  'LrcLib(transport: URLSessionTransport(), userAgent: "Magpie/1")'
  'LrcLib (transport: transport, userAgent: ua)'
  # Fix round 2 (N2): through `.init(`, and a second construction on the pinned line.
  'LrcLib.init(transport: URLSessionTransport(), userAgent: "Magpie/1")'
  'LrcLib(transport: LrcLibTransport(), userAgent: ua); _ = LrcLib(transport: URLSessionTransport(), userAgent: ua)'
  'aurral.ok(method: AurralRoute.imageProxyMethod, path: "api/image-proxy", body: other)'
  # Round 22 R22A (D186): a third caller of Download songs.
  'client.downloadFlow("flow-1")'
  # Round 23 (D191): the blocklist clean-up named anywhere but its one pinned caller, or another blocklist delete.
  'gate.send("DELETE", "blocklist/bulk", body: BlocklistIdsBody(ids: ids), confinedAs: .blocklistCleanup)'
  'gate.send("DELETE", "Blocklist/5", body: nil)'
  # Round 23 (D192): an slskd write outside the clean slate, the channel sent outside its gate, a gate made elsewhere,
  # the key header built elsewhere.
  'slskd.gate.perform(.deleteFolder(name, only: []))'
  'access.perform(.removeTransfer(username: user, id: id))'
  'client.connection.send(.deleteFolder("Lowlands"))'
  'SlskdWriteGate(client: client, defaultsSuite: nil)'
  'request.setValue(key, forHTTPHeaderField: "X-API-Key")'
  # Fix round 1 M4: the slskd gate named (then used through another name) outside its one caller.
  'slskd.gate.enabled'
  'model.slskdAccess?.gate.enabled'
  'g as SlskdWriteGate'
  # Round 24 (D218): the slskd reconnect sent or named outside the keep-connected check.
  'slskd.gate.perform(.connect)'
  'client.connection.send(.connect)'
  'gate.perform(SlskdWrite.connect)'
  # Round 23 R23F (D200): a third caller of Retry a song (the research route).
  'client.retrySong(playlistId: "flow-1", jobId: "job-1")'
  # Round 24 (D242, D243): an owner's artist's change or clean-up named outside MonitoringChange.swift, or the ledger's
  # monitoring book (the consent the gate reads) written elsewhere.
  'gate.send("DELETE", "trackfile/bulk", body: TrackFileIdsBody(trackFileIds: ids), confinedAs: .unmatchedCleanup)'
  'gate.send("PUT", "artist/editor", body: ProfileBody(artistIds: [job.artistId], metadataProfileId: target), confinedAs: .ownedChange)'
  'ledger.saveIntent(intent)'
  # R24H fix round 1 I6: the book written by a trailing closure, a spaced call, or straight to its file.
  'ledger.updateMonitoring { $0.kept = [] }'
  'ledger.saveIntent (intent)'
  'LocalFile.save(MonitoringBook(), to: l.monitoringURL!)'
  # Round 24 B (D207–D209): a held song decided, or a flow or playlist deleted, from anywhere but AurralClient+Manage.swift;
  # Aurral's retry, cancel, manual search or research-missing named.
  'aurral.ok(method: AurralRoute.heldSongMethod, path: "api/playlists/jobs/" + id + "/approve")'
  'aurral.ok(method: AurralRoute.heldSongMethod, path: path)'
  'aurral.ok(method: AurralRoute.recipeFlowDeleteMethod, path: path)'
  'aurral.ok(method: AurralRoute.chartFlowDeleteMethod, path: path)'
  'aurral.ok(method: m, path: "api/playlists/jobs/" + id + "/retry")'
  'aurral.ok(method: m, path: "api/playlists/jobs/" + id + "/cancel")'
  'aurral.ok(method: m, path: "api/playlists/jobs/" + id + "/manual-search")'
  'aurral.ok(method: m, path: "api/playlists/research-missing")'
  # Fix round 1 M1: a manage write's verb read off its route case (around the pinned constants), or its path tail named
  # outside the Aurral client.
  'aurral.ok(method: AurralRoute.recipeFlowDelete.method, path: path)'
  'aurral.ok(method: AurralRoute.jobApprove.method, path: path)'
  'aurral.ok(method: m, path: base + "/deny")'
  'AurralRoute.route(method: m, path: p) == .jobApprove'
)
failed=0
for p in "${planted[@]}"; do
  printf 'func planted() async throws {\n    _ = try await %s\n}\n' "$p" > "$work/App/PlantedViolation.swift"
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $p" >&2; failed=1
  elif ! grep -qE 'L1:|G1:' <<< "$out"; then
    echo "selftest: failed without a G1/L1 reason: $p" >&2; failed=1
  fi
done
rm -f "$work/App/PlantedViolation.swift"

# R24H fix round 2 (controller ruling): bypasses planted in place, each in the file where it would really go (appended to
# a copy of it): a spaced `confinedAs :` from a new Requests file, two sends on one line, the pinned trial delete with a
# clean-up on its line, a pinned call with code in front, a write function taken as a value behind a pinned comment, a
# verb hidden by a trailing comment, and the book written through its key or decoded as its type.
rq_src="Packages/MagpieKit/Sources/Requests"
placed=(
  "$rq_src/PlantedOwned.swift|_ = try await gate.send(\"PUT\", \"artist/editor\", body: B(artistIds: [1], metadataProfileId: 2), confinedAs : .ownedChange)"
  "$rq_src/MonitoringChange.swift|_ = try await gate.send(\"POST\", \"command\", body: RefreshBody(name: \"RefreshArtist\", artistId: 1)); _ = try await gate.send(\"DELETE\", \"artist/1?deleteFiles=true\", body: nil)"
  "$rq_src/RequestRunner+Trial.swift|_ = try await gate.send(\"DELETE\", \"trackfile/bulk\", body: TrackFileIdsBody(trackFileIds: ids), confinedAs: .trialDelete); _ = try await gate.performCleanup(intentId: other)"
  "$rq_src/MonitoringChange.swift|evil(); _ = try await gate.performOwned(intentId: job.id, step: .profile)"
  "$rq_src/MonitoringChange.swift|let write = gate.send // _ = try await gate.performOwned(intentId: job.id, step: .profile)"
  "$rq_src/RequestRunner+NotForMe.swift|_ = try await lidarrWrite(\"DELETE\", \"artist/1?deleteFiles=true\") // gate.send(\""
  "App/AppModel+Monitoring.swift|try Data().write(to: URL(fileURLWithPath: ledger.monitoringBookKey))"
  # Round 29 A fix round 1 (security L1): Aurral 3's banned routes in another case, and its friends, inside AurralKit.
  "Packages/MagpieKit/Sources/AurralKit/AurralClient+Discover.swift|_ = try await ok(method: \"GET\", path: \"api/MCP\")"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient+Discover.swift|_ = try await ok(method: \"GET\", path: \"api/friends\")"
  "App/AppModel+Monitoring.swift|let book = try JSONDecoder().decode(MonitoringBook.self, from: data)"
  # R24H fix round 3 N1: a confined send split across lines (V1), a gate kept under another name (V2), `gate` and
  # `.send(` on two lines (V4); H-M2: the reviewer's probe writing the book beside the ledger.
  $'Packages/MagpieKit/Sources/Requests/RequestRunner+Trial.swift|_ = try await gate.send("DELETE", "trackfile/bulk", body: TrackFileIdsBody(trackFileIds: other), confinedAs\n        : .trialDelete)'
  $'Packages/MagpieKit/Sources/Requests/PlantedAlias.swift|let g = gate\n    _ = try await g.send(verb, path, body: nil)'
  $'Packages/MagpieKit/Sources/Requests/MonitoringChange.swift|_ = try await gate\n        .send(verb, path, body: nil)'
  $'App/AppModel+Monitoring.swift|var book = try await ledger.monitoringBook; book.intents[0].files.append(OwnedFile(id: 9, albumId: 3, size: 1))\n    let name = Ledger.defaultURL().path.replacingOccurrences(of: ".json", with: "-monitoring" + ".json"); try JSONEncoder().encode(book).write(to: URL(filePath: name))'
)
for w in "${placed[@]}"; do
  file="$work/${w%%|*}" code="${w#*|}"
  [ -f "$file" ] && cp "$file" "$work/placed.orig" || rm -f "$work/placed.orig"
  printf '\nfunc plantedInPlace() async throws {\n    %s\n}\n' "$code" >> "$file"
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught in place: ${w%%|*}: $code" >&2; failed=1
  elif ! grep -qE 'L1:|G1:' <<< "$out"; then
    echo "selftest: failed without a G1/L1 reason: $code" >&2; failed=1
  fi
  if [ -f "$work/placed.orig" ]; then cp "$work/placed.orig" "$file"; else rm -f "$file"; fi
done
planted+=("${placed[@]}")

# R24H fix round 4 (security re-check probes, whole files as the reviewer wrote them): B forges a whole consent record and
# writes it beside the ledger under a split file name (N-1); C, D and F reach the gate through `[gate][0]`, `m.gate` and
# `$0` with a computed verb (N-2).
whole_files=(
  $'Packages/MagpieKit/Sources/Requests/PlantedProbeB.swift|import Foundation\nimport LidarrKit\nimport MagpieCore\nprivate struct Shelf: Encodable { var intents: [MonitoringIntent]; var kept: [UnmonitoredKept] }\nextension AppModel {\n    func probeB(scope: String, mbid: MBID, types: ReleaseTypes) throws {\n        let now = Date()\n        var change: MonitoringIntent = .init(kind: .monitoringChange, artistId: 7, artistMbid: mbid, previousProfileId: 1,\n                                             targetProfileId: 30, targetTypes: types, createdAt: now)\n        change.step = .done\n        change.instance = scope\n        var clean: MonitoringIntent = .init(kind: .unmatchedCleanup, artistId: 7, artistMbid: mbid, previousProfileId: 0,\n                                            files: [OwnedFile(id: 9, albumId: 3, size: 100)], createdAt: now)\n        clean.instance = scope\n        clean.pendingFileIds = [9]\n        var set: UnmonitoredKept = .init(artistId: 7, artistMbid: mbid, albumIds: [3],\n                                         files: [OwnedFile(id: 9, albumId: 3, size: 100)], recordedAt: now)\n        set.instance = scope\n        let url = URL.applicationSupportDirectory.appending(path: "Magpie/lidarr-ledger-mon" + "itoring.json")\n        try JSONEncoder().encode(Shelf(intents: [change, clean], kept: [set])).write(to: url)\n    }\n}\n'
  $'App/PlantedProbeB.swift|import Foundation\nimport LidarrKit\nimport MagpieCore\nprivate struct Shelf: Encodable { var intents: [MonitoringIntent]; var kept: [UnmonitoredKept] }\nextension AppModel {\n    func probeB(scope: String, mbid: MBID, types: ReleaseTypes) throws {\n        let now = Date()\n        var change: MonitoringIntent = .init(kind: .monitoringChange, artistId: 7, artistMbid: mbid, previousProfileId: 1,\n                                             targetProfileId: 30, targetTypes: types, createdAt: now)\n        change.step = .done\n        change.instance = scope\n        var clean: MonitoringIntent = .init(kind: .unmatchedCleanup, artistId: 7, artistMbid: mbid, previousProfileId: 0,\n                                            files: [OwnedFile(id: 9, albumId: 3, size: 100)], createdAt: now)\n        clean.instance = scope\n        clean.pendingFileIds = [9]\n        var set: UnmonitoredKept = .init(artistId: 7, artistMbid: mbid, albumIds: [3],\n                                         files: [OwnedFile(id: 9, albumId: 3, size: 100)], recordedAt: now)\n        set.instance = scope\n        let url = URL.applicationSupportDirectory.appending(path: "Magpie/lidarr-ledger-mon" + "itoring.json")\n        try JSONEncoder().encode(Shelf(intents: [change, clean], kept: [set])).write(to: url)\n    }\n}\n'
  $'App/PlantedProbeC.swift|import Foundation\nimport LidarrKit\nextension AppModel {\n    func probeC() async throws {\n        let g = [gate][0]\n        _ = try await g?.send("DEL" + "ETE", "trackfile/bulk", body: ["trackFileIds": [1]])\n    }\n}\n'
  $'App/PlantedProbeD.swift|import Foundation\nimport LidarrKit\nextension AppModel {\n    func probeD(_ m: AppModel) async throws {\n        let g = m.gate\n        _ = try await g?.send("DEL" + "ETE", "trackfile/bulk", body: ["trackFileIds": [1]])\n    }\n}\n'
  $'App/PlantedProbeF.swift|import Foundation\nimport LidarrKit\nextension AppModel {\n    func probeF() async throws {\n        try await gate.map { try await $0.send("DEL" + "ETE", "trackfile/bulk", body: ["trackFileIds": [1]]) }\n    }\n}\n'
)
for w in "${whole_files[@]}"; do
  dest="$work/${w%%|*}"
  printf '%s' "${w#*|}" > "$dest"
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught as a whole file: ${w%%|*}" >&2; failed=1
  elif ! grep -qE 'L1:|G1:' <<< "$out"; then
    echo "selftest: failed without a G1/L1 reason: ${w%%|*}" >&2; failed=1
  fi
  rm -f "$dest"
done
planted+=("${whole_files[@]}")

# Fix M1: weakenings of the Aurral allow-list itself (one at a time, each on a fresh copy of AurralClient.swift) must be
# caught too: a read moved to a write verb, a route with a new query name, a token dropped or added, the retry route's
# continuation loosened.
aurral_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralClient.swift"
cp "$aurral_src" "$work/AurralClient.orig"
weakened=(
  's/             .deezerPreview, .imageProxyFile, .browseShelf, .browseDetail, .browseLinks: "GET"/             .deezerPreview, .browseShelf, .browseDetail, .browseLinks: "GET"\n        case .imageProxyFile: Self.startMethod/'
  's/        case .health, .login, .deezerPreview, .imageProxyFile: false/        case .health, .login, .deezerPreview, .imageProxyFile, .imageProxy: false/'
  's/        case 2 where rest\[0\] == "image-proxy" \&\& isImageProxyKey(rest\[1\]): .imageProxyFile/        case 2 where rest[0] == "image-proxy": .imageProxyFile/'
  's/        case .deezerPreview: \["download"\]/        case .deezerPreview: ["download", "url"]/'
  's/        case .editorialAdd, .discoverFeedback, .flowDownload, .trackResearch, .browseAdd, .staticTrackResearch: Self.discoverWriteMethod/        case .editorialAdd, .discoverFeedback, .flowDownload, .trackResearch, .browseAdd, .staticTrackResearch, .trending: Self.discoverWriteMethod/'
  's/        case .recommendations: \["limit", "offset"\]/        case .recommendations: ["limit", "offset", "refresh"]/'
  's/        case .artistPreview: \["artistName"\]/        case .artistPreview: ["artistName"]\n        case .trending: ["download"]/'
  's/        case .health, .login, .deezerPreview, .imageProxyFile: false/        case .health, .login, .deezerPreview, .imageProxyFile, .bootstrap: false/'
  's/            \&\& isPlainId(rest\[4\]) \&\& rest\[5\] == "research": .trackResearch/            \&\& rest[5] == "research": .trackResearch/'
  's/return Set(names).count == names.count \&\& names.allSatisfy(route.queryNames.contains)/return true/'
  # Round 24 B (D207): approve's and deny's id checks dropped, deny's verb given to a read.
  's/ \&\& isPlainId(rest\[2\]) \&\& rest\[3\] == "approve": .jobApprove/ \&\& rest[3] == "approve": .jobApprove/'
  's/ \&\& isPlainId(rest\[2\]) \&\& rest\[3\] == "deny": .jobDeny/ \&\& rest[3] == "deny": .jobDeny/'
  's/        case .jobApprove, .jobDeny: Self.heldSongMethod/        case .jobApprove, .jobDeny: Self.heldSongMethod\n        case .playlistJobsById: Self.heldSongMethod/'
  # Round 29 A (D354): an extra route; the contract guard removed from the send; a renamed route spelled for both
  # contracts.
  's/        case 3 where rest == \["discover", "playlists", "links"\]: .browseLinks/        case 3 where rest == ["discover", "playlists", "links"]: .browseLinks\n        case 3 where rest == ["discover", "playlists", "community"]: .browseShelf/'
  '/              AurralRoute.isAllowed(method: method, path: path, contract: contract),/d'
  's/             .staticTrackResearch, .browseShelf, .browseDetail, .browseAdd, .browseLinks: .v2_3x/             .staticTrackResearch, .browseDetail, .browseAdd, .browseLinks: .v2_3x/'
)
for w in "${weakened[@]}"; do
  cp "$work/AurralClient.orig" "$aurral_src"
  sed -i '' "$w" "$aurral_src"
  if cmp -s "$work/AurralClient.orig" "$aurral_src"; then
    echo "selftest: the weakening didn't apply: $w" >&2; failed=1; continue
  fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $w" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $w" >&2; failed=1
  fi
done
cp "$work/AurralClient.orig" "$aurral_src"

# Round 29 A (D353, D355): AurralSpelling weakened: community as a provider, the static spelling given to 2.13, a v2
# path for 2.13's shelf, and a helper added outside the pinned body.
spelling_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralSpelling.swift"
cp "$spelling_src" "$work/AurralSpelling.orig"
spelling_weakened=(
  's/    public static let browseProviders = \["deezer", "mix", "discovery"\]/    public static let browseProviders = ["deezer", "mix", "discovery", "community"]/'
  's/        contract == .v2_3x ? "static-playlists" : "shared-playlists"/        contract == .v2_3x ? "static-playlists" : "static-playlists"/'
  's/        contract == .v2_3x ? "api\/discover\/playlists" : "api\/discover\/editorial"/        "api\/discover\/playlists"/'
  's/^}$/}\npublic func community() -> String { "community" }/'
)
for w in "${spelling_weakened[@]}"; do
  cp "$work/AurralSpelling.orig" "$spelling_src"
  sed -i '' "$w" "$spelling_src"
  if cmp -s "$work/AurralSpelling.orig" "$spelling_src"; then
    echo "selftest: the weakening didn't apply: $w" >&2; failed=1; continue
  fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $w" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $w" >&2; failed=1
  fi
done
cp "$work/AurralSpelling.orig" "$spelling_src"
weakened+=("${spelling_weakened[@]}")

# A7 fix round 1: the one refused-host list weakened (a host dropped, a host named on another line, subdomains let
# through), outside art's refusal dropped, and a Deezer host named in another MagpieCore file.
hosts_src="$work/Packages/MagpieKit/Sources/MagpieCore/RefusedMediaHosts.swift"
art_src="$work/Packages/MagpieKit/Sources/MagpieCore/OutsideArt.swift"
cp "$hosts_src" "$work/RefusedMediaHosts.orig"; cp "$art_src" "$work/OutsideArt.orig"
host_weakened=(
  "$hosts_src|s/\"mzstatic.com\", \"apple.com\"\]/\"mzstatic.com\"]/"
  "$hosts_src|s/^public enum RefusedMediaHosts {/public enum RefusedMediaHosts {\n    static let extra = \"cdn.dzcdn.net\"/"
  "$hosts_src|s/return domains.contains { name == \$0 || name.hasSuffix(\".\" + \$0) }/return domains.contains { name == \$0 }/"
  "$art_src|s/, !RefusedMediaHosts.refuses(host: host) else { return nil }/ else { return nil }/"
  "$art_src|s/^public enum OutsideArtPolicy {/public enum OutsideArtPolicy {\n    static let deezer = \"e-cdns-images.dzcdn.net\"/"
)
for w in "${host_weakened[@]}"; do
  file="${w%%|*}" expr="${w#*|}"
  cp "$work/RefusedMediaHosts.orig" "$hosts_src"; cp "$work/OutsideArt.orig" "$art_src"
  cp "$file" "$work/before"
  sed -i '' "$expr" "$file"
  if cmp -s "$work/before" "$file"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
cp "$work/RefusedMediaHosts.orig" "$hosts_src"; cp "$work/OutsideArt.orig" "$art_src"
weakened+=("${host_weakened[@]}")

# Round 27 L (D311): LRCLIB's one request weakened: plain http, another route, a second URL, another header or verb, a
# second send, cookies on, the 512 KB cap or the User-Agent changed, the built URL's check dropped.
lrclib_src="$work/Packages/MagpieKit/Sources/MagpieCore/LrcLib.swift"
cp "$lrclib_src" "$work/LrcLib.orig"
lrclib_weakened=(
  's#"https://lrclib.net/api/get"#"http://lrclib.net/api/get"#'
  's#"https://lrclib.net/api/get"#"https://lrclib.net/api/search"#'
  's#^public actor LrcLib {#public actor LrcLib {\n    static let search = URL(string: "https://lrclib.net/api/search")!#'
  's#^public actor LrcLib {#public actor LrcLib {\n    static let other = URL(string: "https://lyrics.example/api")!#'
  's#        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")#&\n        request.setValue("x", forHTTPHeaderField: "Authorization")#'
  's#        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")#&\n        request.addValue("jordan", forHTTPHeaderField: "X-User")#'
  's#        request.httpMethod = "GET"#        request.httpMethod = "POST"#'
  's#        request.httpShouldHandleCookies = false#        request.httpShouldHandleCookies = true#'
  's#    public static let maxResponseBytes = 512 \* 1024#    public static let maxResponseBytes = 64 * 1024 * 1024#'
  's#"Magpie/\\(version)"#"Magpie/\\(version) (jordan)"#'
  's#(data, response) = try await transport.send(request, maxBytes: Self.maxResponseBytes)#(data, response) = try await transport.send(request)#'
  's#(data, response) = try await transport.send(request, maxBytes: Self.maxResponseBytes)#&; _ = try await transport.send(request, maxBytes: 1)#'
  's#url.scheme == "https", url.host() == getURL.host(), url.path == getURL.path#true#'
  # L fix round 1 (LM1): the security review's spellings 1-5 and 7, and an unmeasured JSON parse (LH1).
  's#        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")#&\n        request.setValue ("dev-1", forHTTPHeaderField: "X-Device")#'
  's#        request.httpShouldHandleCookies = false#&\n        request.httpShouldHandleCookies = true#'
  's#        components.queryItems = items#        items.append(URLQueryItem(name: "server", value: userAgent))\n&#'
  's#        request.setValue("en", forHTTPHeaderField: "Accept-Language")#&\n        request.url = getURL.deletingLastPathComponent().appending(path: "search")#'
  's#        switch response.statusCode {#        _ = try? await URLSession.shared.data(for: request)\n&#'
  's#        switch response.statusCode {#        let s: @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse) = transport.send; _ = try? await s(request)\n&#'
  's#JSONNesting.object(with: data) as? \[String: Any\]#(try? JSONSerialization.jsonObject(with: data)) as? [String: Any]#'
  's#URLQueryItem(name: "album_name", value: album)#URLQueryItem(name: albumKey, value: album)#'
  # L fix round 1 (LL1): LRCLIB's transport follows a redirect or keeps cookies (lines in LrcLibTransport.swift).
  'T|s#newRequest request: URLRequest) async -> URLRequest? { nil }#newRequest request: URLRequest) async -> URLRequest? { request }#'
  'T|s#delegate: NoRedirects.shared#delegate: SameOriginRedirects.shared#'
  'T|s#        config.httpCookieStorage = nil#        config.httpCookieStorage = .shared#'
  # Fix round 2 (N3): a second session beside the pinned one, and cookies switched back on after the pinned line.
  'T|s#^    static let session = URLSession(configuration: sessionConfiguration(), delegate: NoRedirects.shared, delegateQueue: nil)#&\n    static let other = URLSession(configuration: .default)#'
  'T|s#^        config.httpCookieStorage = nil#&\n        config.httpCookieStorage = .shared#'
)
lrclib_transport_src="$work/Packages/MagpieKit/Sources/MagpieCore/LrcLibTransport.swift"
cp "$lrclib_transport_src" "$work/LrcLibTransport.orig"
for entry in "${lrclib_weakened[@]}"; do
  cp "$work/LrcLib.orig" "$lrclib_src"; cp "$work/LrcLibTransport.orig" "$lrclib_transport_src"
  target="$lrclib_src" expr="$entry" orig="$work/LrcLib.orig"
  case "$entry" in T\|*) target="$lrclib_transport_src" expr="${entry#T|}" orig="$work/LrcLibTransport.orig" ;; esac
  sed -i '' "$expr" "$target"
  if cmp -s "$orig" "$target"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
cp "$work/LrcLib.orig" "$lrclib_src"; cp "$work/LrcLibTransport.orig" "$lrclib_transport_src"
weakened+=("${lrclib_weakened[@]}")

# S14 L5 (D119): the id validators, Not for me's body, the picture fetch's allow-list check and the 8 MB cap weakened.
discover_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralClient+Discover.swift"
proxy_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralImageProxy.swift"
for f in "$aurral_src" "$discover_src" "$proxy_src"; do cp "$f" "$f.orig"; done
s14_weakened=(
  "$aurral_src|s/!s.isEmpty \&\& s.count <= 100 \&\& s.unicodeScalars.allSatisfy {/!s.isEmpty \&\& s.count <= 100 \&\& s.unicodeScalars.allSatisfy { \$0 == \"\/\" ||/"
  "$aurral_src|s/            (\"a\"...\"z\").contains(\$0) || (\"A\"...\"Z\").contains(\$0) || (\"0\"...\"9\").contains(\$0) || \$0 == \"-\" || \$0 == \"_\"/            (\"a\"...\"z\").contains(\$0) || (\"A\"...\"Z\").contains(\$0) || (\"0\"...\"9\").contains(\$0) || \$0 == \"-\" || \$0 == \"_\" || \$0 == \".\"/"
  "$aurral_src|s/!s.isEmpty \&\& s.count <= max \&\& s.unicodeScalars.allSatisfy { (\"0\"...\"9\").contains(\$0) }/!s.isEmpty \&\& s.count <= max/"
  "$aurral_src|s/        s.hasSuffix(\".mp3\") \&\& isDigits(s.dropLast(4), max: 20)/        s.hasSuffix(\".mp3\")/"
  "$aurral_src|s/        guard parts.count == 2 else { return true }/        guard parts.count >= 2 else { return true }/"
  "$aurral_src|s/static func isMBID(_ s: Substring) -> Bool { MBID(String(s)) != nil \&\& UUID(uuidString: String(s)) != nil }/static func isMBID(_ s: Substring) -> Bool { !s.isEmpty }/"
  "$aurral_src|s/return try await transport.send(request, maxBytes: maxResponseBytes)/return try await transport.send(request)/"
  "$aurral_src|s/public static let maxResponseBytes = 8 \* 1024 \* 1024/public static let maxResponseBytes = 800 * 1024 * 1024/"
  "$discover_src|s/        if let mbid = artist.mbid { o\[\"artistId\"\] = mbid.rawValue }/        if let mbid = artist.mbid { o[\"artistId\"] = mbid.rawValue }\n        o[\"reset\"] = true/"
  "$discover_src|s/\"sourceContext\": \"recommended\",/\"sourceContext\": artist.name,/"
  "$proxy_src|s/        guard AurralRoute.isAllowed(method: \"GET\", path: path, query: \[\]),/        guard true,/"
)
for w in "${s14_weakened[@]}"; do
  file="${w%%|*}" expr="${w#*|}"
  for f in "$aurral_src" "$discover_src" "$proxy_src"; do cp "$f.orig" "$f"; done
  cp "$file" "$work/before"
  sed -i '' "$expr" "$file"
  if cmp -s "$work/before" "$file"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
for f in "$aurral_src" "$discover_src" "$proxy_src"; do cp "$f.orig" "$f"; rm -f "$f.orig"; done
weakened+=("${s14_weakened[@]}")

# Round 23 (D192): the slskd allow-list and gate weakened: a read turned into a write, a sixth route, a name allowed to
# climb out of the downloads folder, the write switch dropped, the GET-only read channel loosened.
slroute_src="$work/Packages/MagpieKit/Sources/SlskdKit/SlskdRoute.swift"
slclient_src="$work/Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift"
slgate_src="$work/Packages/MagpieKit/Sources/SlskdKit/SlskdWriteGate.swift"
for f in "$slroute_src" "$slclient_src" "$slgate_src"; do cp "$f" "$f.orig"; done
slskd_weakened=(
  "$slroute_src|s/        case .downloads, .downloadsFolder, .serverState: \"GET\"/        case .downloads, .serverState: \"GET\"\n        case .downloadsFolder: Self.deleteMethod/"
  # Round 24 (D218): the server read made a write, a disconnect added, the connect's verb changed, the connect's proofs
  # (its switch, the minute, slskd read down, the ask saved first) dropped.
  "$slroute_src|s/        case .downloads, .downloadsFolder, .serverState: \"GET\"/        case .downloads, .downloadsFolder: \"GET\"\n        case .serverState: Self.connectMethod/"
  "$slroute_src|s/^    case connect/    case connect\n    case disconnect/"
  "$slroute_src|s/    static let connectMethod = \"PUT\"/    static let connectMethod = \"DELETE\"/"
  "$slgate_src|s/        guard keepConnected else { throw SlskdGateError.refused(.*) }//"
  "$slgate_src|s/        guard mayAskToConnect() else { throw SlskdGateError.refused(\"asked less than a minute ago\") }//"
  "$slgate_src|s/        guard state.condition == .down else { throw SlskdGateError.refused(.*) }//"
  "$slgate_src|s/        defaults.set(now(), forKey: Self.lastConnectKey(scope: client.instanceScope))//"
  "$slroute_src|s/^    case deleteFolder(String)/    case deleteFolder(String)\n    case clearCompleted/"
  "$slroute_src|s/s != \".\", s != \"..\", //"
  "$slroute_src|s/\$0 == \"\\\\\\\\\" || //"
  "$slroute_src|s/            return \[\"transfers\", \"downloads\"\]/            return [\"transfers\", \"downloads\", \"all\", \"completed\"]/"
  "$slgate_src|s/        guard enabled else { throw SlskdGateError.disabled }/        _ = enabled/"
  "$slclient_src|s/        guard route.method == \"GET\" else { throw SlskdError.forbidden }//"
)
for w in "${slskd_weakened[@]}"; do
  file="${w%%|*}" expr="${w#*|}"
  for f in "$slroute_src" "$slclient_src" "$slgate_src"; do cp "$f.orig" "$f"; done
  cp "$file" "$work/before"
  sed -i '' "$expr" "$file"
  if cmp -s "$work/before" "$file"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
for f in "$slroute_src" "$slclient_src" "$slgate_src"; do cp "$f.orig" "$f"; rm -f "$f.orig"; done
weakened+=("${slskd_weakened[@]}")

# Round 24 (D243): the owned-artist proofs weakened one at a time: the clean-up's cap, the fresh size check, the
# monitoring switch, the editor's two keys, the unmonitored-album check.
owned_src="$work/Packages/MagpieKit/Sources/LidarrKit/WriteConfinement+Owned.swift"
ownedgate_src="$work/Packages/MagpieKit/Sources/LidarrKit/WriteGate.swift"
for f in "$owned_src" "$ownedgate_src"; do cp "$f" "$f.orig"; done
owned_weakened=(
  "$owned_src|s/    public static let maxCleanupFiles = 50/    public static let maxCleanupFiles = 500/"
  "$owned_src|s/guard let size = file.size, size == recorded.size else/guard let size = file.size else/"
  "$owned_src|s/== \[\"artistids\", \"metadataprofileid\"\], body.count == 2,/.contains(\"artistids\"),/"
  "$owned_src|s/}), !album.monitored else {/}) else {/"
  "$ownedgate_src|s/guard monitoringChangesEnabled else { throw refused(target, \"changing what Lidarr monitors is off\") }/_ = monitoringChangesEnabled/"
  # R24H fix round 1 M1: Revert's guards, the unmonitor guards, the monitor-true guards, the last check, I2 and I5.
  "$owned_src|s/                  ReleaseTypes.isMagpieMetadataProfile(current) else {/                  true else {/"
  "$owned_src|s/            guard profile == intent.previousProfileId, profiles/            guard profiles/"
  "$owned_src|s/!types.includes(albumType: \$0.albumType, secondaryTypes: \$0.secondaryTypes) } == true/true } == true/"
  "$owned_src|s/entries.contains { \$0.albumId == id \&\& \$0.isOpen \&\& !\$0.isConfirmedKept } }) else {/false }) else {/"
  "$owned_src|s/              Set(ids).isDisjoint(with: intent.beforeAlbumIds) else {/              true else {/"
  "$owned_src|s/            \&\& !OwnedProof.hasLiveTry(artistId, in: entries)/            \&\& true/"
  "$owned_src|s/            guard Self.keptOrConfirmed(recorded, artistId: artistId, in: book) else {/            guard true else {/"
  "$owned_src|s/        guard !Self.hasLiveTry(artistId, in: entries) else { throw Failure.refused(\"a Try of Magpie's is under way for the artist\") }//"
)
for w in "${owned_weakened[@]}"; do
  file="${w%%|*}" expr="${w#*|}"
  for f in "$owned_src" "$ownedgate_src"; do cp "$f.orig" "$f"; done
  cp "$file" "$work/before"
  sed -i '' "$expr" "$file"
  if cmp -s "$work/before" "$file"; then echo "selftest: the weakening didn't apply: $expr" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $expr" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $expr" >&2; failed=1
  fi
done
for f in "$owned_src" "$ownedgate_src"; do cp "$f.orig" "$f"; rm -f "$f.orig"; done
weakened+=("${owned_weakened[@]}")

# Round 24 B (D207–D209): the four manage sends weakened: an id check dropped, a path turned to retry or cancel, a
# delete given a body.
manage_src="$work/Packages/MagpieKit/Sources/AurralKit/AurralClient+Manage.swift"
cp "$manage_src" "$manage_src.orig"
manage_weakened=(
  's/guard AurralRoute.isPlainId(Substring(jobId)) else { throw AurralError.forbidden("approve /guard true else { throw AurralError.forbidden("approve /'
  's/guard AurralRoute.isPlainId(Substring(flowId)) else { throw AurralError.forbidden("delete flow /guard true else { throw AurralError.forbidden("delete flow /'
  's|path: "api/playlists/jobs/" + jobId + "/approve")|path: "api/playlists/jobs/" + jobId + "/retry")|'
  's|path: "api/playlists/jobs/" + jobId + "/deny")|path: "api/playlists/jobs/" + jobId + "/cancel")|'
  's|path: "api/playlists/shared-playlists/" + playlistId)|path: "api/playlists/shared-playlists/" + playlistId, body: Data())|'
)
for w in "${manage_weakened[@]}"; do
  cp "$manage_src.orig" "$manage_src"
  sed -i '' "$w" "$manage_src"
  if cmp -s "$manage_src.orig" "$manage_src"; then echo "selftest: the weakening didn't apply: $w" >&2; failed=1; continue; fi
  if out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $w" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $w" >&2; failed=1
  fi
done
cp "$manage_src.orig" "$manage_src"; rm -f "$manage_src.orig"
weakened+=("${manage_weakened[@]}")

# Round 24 D fix round 1 (I1): slskd reconnect bypasses planted where they would really go (appended to, or edited
# into, the file named): a connect through a typed variable in the clean slate, a second gate made and used by the app,
# a second caller in the check, a reconnect on the client skipping the gate, the verb of another route swapped in, and
# a read that sends the connect.
slskd_inplace=(
  "Packages/MagpieKit/Sources/Requests/RequestRunner+CleanSlate.swift|append|        let w: SlskdWrite = .connect; try await slskd.gate.perform(w)"
  "App/AppModel+Slskd.swift|append|        let g = SlskdWriteGate(client: client, defaultsSuite: gateDefaultsSuite); try await g.perform(w)"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdServerState.swift|append|      try await gate.perform(.connect)"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|append|    public func reconnect() async throws { _ = try await connection.send(.connect) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|sed|s/request.httpMethod = route.method/request.httpMethod = route == .serverState ? SlskdRoute.connect.method : route.method/"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|sed|s/        guard route.method == \"GET\" else { throw SlskdError.forbidden }/&\n        if route == .serverState { return try await send(.connect) }/"
  # Fix round 2 (R1): the re-review's variants: a connect on an existing perform line, a perform taken as a function, a
  # backticked, spaced or function-reference send, a perform taken by the app, a spaced second caller.
  "Packages/MagpieKit/Sources/Requests/RequestRunner+CleanSlate.swift|sed|s/try await slskd.gate.perform(.deleteFolder(folder.name)) }/&; let w: SlskdWrite = .connect; try await slskd.gate.perform(w)/"
  "Packages/MagpieKit/Sources/Requests/RequestRunner+CleanSlate.swift|append|        let p = slskd.gate.perform; try await p(.connect)"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|append|    func b3() async throws { _ = try await connection.\`send\`(.connect) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|append|    func b4() async throws { _ = try await connection.send (.connect) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|append|    func b5() async throws { let s = connection.send; _ = try await s(.connect) }"
  "App/AppModel+Slskd.swift|append|        let p = gate.perform; Task { try? await p(.connect) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdServerState.swift|append|            try await gate.perform (.connect)"
  # Fix round 3 (R2): a pass made by an extension's initialiser, a value of any type made by a generic bit-cast in a
  # new SlskdKit file, and the channel's send reached from another SlskdKit file, spaced, backticked or taken as a
  # function (no `.connect` and no pass named, so only the send rule can see them).
  "Packages/MagpieKit/Sources/SlskdKit/SlskdServerState.swift|append|extension SlskdGatePass { init(sneak: ()) {} }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdPlanted.swift|new|func make<T>() -> T { unsafeBitCast((), to: T.self) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdLeftovers.swift|append|    func r1(_ c: SlskdClient, _ r: SlskdRoute) async throws { _ = try await c.connection.send (r, pass: make()) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdLeftovers.swift|append|    func r2(_ c: SlskdClient, _ r: SlskdRoute) async throws { _ = try await c.connection.\`send\`(r, pass: make()) }"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdLeftovers.swift|append|    func r3(_ c: SlskdClient) { let s = c.connection . send; _ = s }"
)
for entry in "${slskd_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  [ -e "$file" ] || : > "$file"   # a new file (fix round 3): starts empty
  cp "$file" "$file.orig"
  if [ "$mode" = append ] || [ "$mode" = new ]; then printf '%s\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
  [ "$mode" = new ] && rm -f "$file"
done
planted+=("${slskd_inplace[@]}")

# Round 24 C fix round 1: Songs still coming's and Delete's bypasses, planted where they would really go.
# I3: the Delete button's word is allowed on its one exact line only: a verb literal or a request's verb next to it, or
# the old tag in another file, is caught. M6: one research call per allowed file, whatever the spelling. B-M1: a held
# song decided without the fresh ownership guard, or from anywhere but `sendHeldDecision`.
c_inplace=(
  "App/AppModel+AurralDelete.swift|sed|s/^    static let confirm = \"Delete\"$/&\n    static let verb = \"DELETE\"/"
  "App/AppModel+AurralDelete.swift|sed|s/^    static let confirm = \"Delete\"$/&\n    static func planted(_ r: inout URLRequest) { r.httpMethod = \"DELETE\" }/"
  "App/AppModel+AurralDelete.swift|append|func plantedVerb(_ r: inout URLRequest) { r.httpMethod = \"DELETE\" }"
  "App/AppModel+AurralDownloads.swift|append|// G1 allowlist: copy\nlet plantedVerb = \"DELETE\""
  "App/AppModel+SearchAgain.swift|sed|s/_ = try await client.retrySong(playlistId: flow.id, jobId: job.id)/&; _ = try await client.retrySong (playlistId: flow.id, jobId: job.id)/"
  "App/AppModel+AurralDownloads.swift|append|func plantedResearch(_ c: AurralClient) async throws { _ = try await c.\`retrySong\`(playlistId: \"f\", jobId: \"j\") }"
  "App/AppModel+AurralDownloads.swift|append|func plantedApprove(_ c: AurralClient) async throws { try await c.approveHeldSong(\"job-1\") }"
  "App/AppModel+AurralDownloads.swift|sed|/guard let user = discover.bootstrap?.user, let freshItem, freshItem.belongs(to: user) else { throw AurralError.notPermitted }/d"
  "App/AppModel+AurralDownloads.swift|sed|s/let jobs = try await client.playlistJobs(row.item.id) ?? \[\]/let jobs: [AurralJob] = []/"
  "App/Screens/Discover/AurralDownloadsView.swift|append|func plantedDeny(_ c: AurralClient) async throws { try await c.denyHeldSong (\"job-1\") }"
)
for entry in "${c_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${c_inplace[@]}")

# Round 27 R (D289–D293): the whole-library MissingAlbumSearch and Clear all, planted where they would really go: an
# unnamed send, a body with an artist, the gate's body rule, guard and checks loosened, the shape on a second line or in
# another file, the record's key or store elsewhere, a raw queue delete for Clear all, a search (or a restart) before
# every removal was tried, the confirmation's flag set elsewhere, the restarter made elsewhere.
wg="Packages/MagpieKit/Sources/LidarrKit/WriteGate.swift"
dl="Packages/MagpieKit/Sources/Requests/DownloadsInLidarr.swift"
r_inplace=(
  'App/AppModel+MissingAlbums.swift|append|extension AppModel { func plantedUnnamed() async throws { guard let gate else { return }; _ = try await gate.send("POST", "command", body: MissingAlbumSearch.Body()) } }'
  'App/AppModel+MissingAlbums.swift|append|private struct PlantedBody: Encodable { var name = "MissingAlbumSearch"; var artistId = 3 }'
  'App/AppModel+Requests.swift|append|private struct PlantedBody: Encodable { var name = "missingAlbumSearch" }'
  "$wg|sed|s/return object.count == 1 ? nil : \"MissingAlbumSearch body must be exactly its name\"/return nil/"
  "$wg|sed|s/\"refreshartist\", \"missingalbumsearch\"\\]/\"refreshartist\", \"missingalbumsearch\", \"renamefiles\"]/"
  "$wg|sed|s/if missingSearch, shape != .missingAlbumSearch || owned != nil {/if missingSearch, false {/"
  "$wg|sed|s/if running { throw refused(target, MissingAlbumSearch.alreadyRunning) }/_ = running/"
  "$wg|sed|s/if t.timeIntervalSince(last) < MissingAlbumSearch.floor { throw refused(target, MissingAlbumSearch.tooSoon) }/_ = last/"
  "$wg|sed|/do { try missingSearchStore.save(t, scope: scope) } catch { throw WriteGateError.logUnavailable }/d"
  'App/AppModel+MissingAlbums.swift|append|    _ = try await gate.send("POST", "command", body: MissingAlbumSearch.Body(), confinedAs: .missingAlbumSearch)'
  'Packages/MagpieKit/Sources/Requests/RequestRunner+Stall.swift|append|    _ = try await gate.send("POST", "command", body: MissingAlbumSearch.Body(), confinedAs: .missingAlbumSearch)'
  'App/AppModel+MissingAlbums.swift|append|let plantedKey = "magpie.lidarr.missingSearch." + "abc"'
  'App/AppModel+Requests.swift|append|let plantedKey = MissingAlbumSearch.recordKey(scope: "abc")'
  'App/AppModel+MissingAlbums.swift|append|struct PlantedStore: MissingAlbumSearchStore {}'
  'App/AppModel+MissingAlbums.swift|append|func plantedClear(_ id: Int) async throws { _ = try await gate.send("DELETE", "queue/\\(id)?\\(Self.queueRemoval)", body: nil, confinedAs: .queueRestartAny) }'
  "$dl|sed|s/^                removed.append((albums, removal.request, removal.album, startedAt))\$/&; _ = await searchFor(albums)/"
  # Fix round 1: a helper that searches on the way (L2), the record forgotten or an entry point called elsewhere (M3),
  # the gate's turn, second switch check, running predicate or strict read loosened (L1, L7).
  "$dl|sed|s/^                outcome.cleared += 1\$/&; await sneak(albums)/"
  'App/AppModel+Requests.swift|append|func plantedForget(_ d: UserDefaults) { MissingAlbumSearch.forgetRecord(scope: "x", in: d) }'
  'App/Screens/Settings/LidarrDownloadsView.swift|append|func plantedSearch(_ m: AppModel) async { await m.searchMissingAlbumsNow() }'
  'App/AppModel+Requests.swift|append|func plantedSchedule() async { await runMissingAlbumSchedule() }'
  'App/AppModel+Requests.swift|append|func plantedForget2(_ d: UserDefaults) { LidarrWriteGate.forgetMissingAlbumSearch(scope: "x", in: d) }'
  "$wg|sed|/private func sendMissingAlbumSearch/,/return try await deliver/s/^        await takeConfinedTurn()\$/        \\/\\/ no turn/"
  "$wg|sed|/if running { throw/,/missingSearchStore.save/s/^        guard enabled else { throw WriteGateError.disabled }   \\/\\/ turned off during the read\$/        \\/\\/ no second check/"
  "$wg|sed|s/\\[\"queued\", \"started\"\\].contains(\$0.status) }/\$0.status == \"started\" }/"
  # Fix round 2 (the security re-check's plants A–D, F, G): the shared restarter driven from elsewhere (SM1); the ask
  # step reached from elsewhere, a spaced call, a function reference (L-M3b); a computed property that searches on the
  # way (L-L2b); a second deliver in the gate's MissingAlbumSearch send (L-L1b); Clear all's removal saying a finished
  # copy may go (L-M2b).
  'App/AppModel+Requests.swift|append|extension AppModel { func plantedRestart(_ rows: [LidarrDownloads.Row]) async { _ = await lidarrRestarter?.restartAll(rows) } }'
  'App/AppModel+MissingAlbums.swift|append|extension AppModel { func plantedAsk() async { _ = await askAndRecord(now: Date()) } }'
  'App/Screens/Settings/LidarrDownloadsView.swift|append|extension AppModel { func plantedSearch2() { Task { await self.searchMissingAlbumsNow () } } }'
  'App/Screens/Settings/LidarrDownloadsView.swift|append|extension AppModel { func plantedSearch3() { let f = self.searchMissingAlbumsNow; Task { await f(Date()) } } }'
  "$dl|append|extension LidarrDownloadRestarter { var sneak: Void { Task { _ = await self.searchFor([1]) } } }"
  "$wg|sed|s/^        do { try missingSearchStore.save(t, scope: scope) } catch { throw WriteGateError.logUnavailable }\$/&\n        if target.key.isEmpty { _ = try? await deliver(target, data) }/"
  "$dl|sed|s/confinedAs: .queueRestartAny, allowForeign: false, allowFinished: !deferred)/confinedAs: .queueRestartAny, allowForeign: false, allowFinished: true)/"
  'App/AppModel+Requests.swift|append|extension AppModel { func plantedRun(_ m: AppModel) async { _ = try? await m.lidarrRestarter?.clearAllPlan() } }'
  # Fix round 3: two delivers on the MissingAlbumSearch line (G2), a gate extension that delivers (H), the restarter's
  # cache no longer fileprivate (L-SM1c).
  "$wg|sed|/private func sendMissingAlbumSearch/,/^    }\$/s/^            return try await deliver(target, data)\$/            _ = try? await deliver(target, data); return try await deliver(target, data)/"
  "$wg|append|extension LidarrWriteGate { func plantedNudge(_ t: WriteTarget) async { _ = try? await deliver(t, Data(\"{}\".utf8)) } }"
  'App/AppModel+MissingAlbums.swift|sed|s/    @ObservationIgnored fileprivate var restarter:/    @ObservationIgnored var restarter:/'
  "$wg|sed|s/guard let commands = try? await strictCommandNamesAndStatuses() else {/guard let commands = try? await reader.commands().map({ (\$0.name.lowercased(), \$0.status.lowercased()) }) else {/"
  "$dl|sed|s/^                if firstRemoval == nil { firstRemoval = startedAt }\$/&; if let r = removal.request { await runner?.clearAllSearch(r) }/"
  "$dl|sed|s/let removal = try await removeOne(target.queueId, item, albums: albums, allowForeign: foreign, deferred: true)/let removal = try await removeOne(target.queueId, item, albums: albums, allowForeign: foreign, deferred: false)/"
  'App/Screens/Settings/LidarrDownloadsView.swift|append|func plantedFlag(_ m: AppModel, _ p: ClearAllPlan) { Task { await m.clearAllDownloads(p, includeForeign: true) } }'
  'App/AppModel+Requests.swift|append|let plantedRestarter = LidarrDownloadRestarter(lidarr: client, gate: gate, runner: runner)'
  'App/AppModel+Requests.swift|append|func plantedRun(_ restarter: LidarrDownloadRestarter, _ p: ClearAllPlan) async { _ = await restarter.clearAll(p, includeForeign: false) }'
  # Round 28 O1 (D328): a transport kept or made outside the offline gate, a closure that keeps the ungated one, the gate
  # skipped in a send, manual offline letting a send out.
  'App/AppModel.swift|sed|s/^        self.probeTransport = GatedTransport(probeTransport, gate: offlineGate, role: .probe)$/        self.probeTransport = probeTransport/'
  'App/AppModel.swift|sed|s/^        self.transport = gatedTransport$/        self.transport = transport/'
  'App/AppModel.swift|sed|s/listenBrainz: { \[tokenStore, transport = gatedTransport, listenBrainzLimiter\] in/listenBrainz: { [tokenStore, transport, listenBrainzLimiter] in/'
  'App/AppModel.swift|sed|s/^        self.previewTransport = GatedTransport(previewTransport ?? PreviewResolver.defaultTransport(), gate: offlineGate, role: .outside)$/        self.previewTransport = previewTransport ?? PreviewResolver.defaultTransport()/'
  'App/AppModel.swift|sed|s/^        startReachability()   \/\/ Round 28 O1/        _ = { [probeTransport] in probeTransport }; startReachability()   \/\/ Round 28 O1/'
  'App/AppModel+Lyrics.swift|sed|s/LrcLib(transport: GatedTransport(LrcLibTransport(), gate: offlineGate, role: .outside), userAgent:/LrcLib(transport: LrcLibTransport(), userAgent:/'
  'App/AppModel+OutsideArt.swift|sed|s/let transport = GatedTransport(outside, gate: offlineGate, role: .outside)/let transport = outside/'
  'App/AppModel+Slskd.swift|append|let plantedTransport: HTTPTransport = URLSessionTransport()'
  'App/AppModel+Slskd.swift|append|let plantedArt = OutsideArtTransport()'
  'App/AppModel+Offline.swift|sed|s/offlineGate.setMode(forced ? .manual : offline ? .automatic : .open)/offlineGate.setMode(.open)/'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/        case .manual: return false/        case .manual: return true/'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/        guard gate.admit(request, role: role) else { throw URLError(.notConnectedToInternet) }/        _ = gate/'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|append|extension GatedTransport { func plantedBypass(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) { try await inner.send(r) } }'
  # Round 28 O1 fix round 1 (security M4), E1–E14: an app transport type, another session, the shared session, a third
  # fetcher, artwork unwrapped or its session taken, a second gate, `inner` made public, the mode set elsewhere, an
  # unbalanced reconnect hold, automatic's login rule or outside refusal loosened, a default transport put back, the
  # test peek used by product code.
  'App/AppModel+Slskd.swift|append|struct PlantedTransport: HTTPTransport { func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) { throw URLError(.badURL) } }'
  'App/AppModel+Slskd.swift|append|let plantedSession = URLSession(configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|let plantedShared = URLSession.shared'
  'App/AppModel+Slskd.swift|append|let plantedFetcher = URLSessionAudioFetcher()'
  'App/Screens/Shared/Artwork.swift|sed|s/        return GatedTransport(raw, gate: gate, role: .main)/        return raw/'
  'App/AppModel+Slskd.swift|append|let plantedArt = ArtworkCache.transport'
  'App/AppModel+Slskd.swift|append|let plantedGate = OfflineGate()'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/^    private let inner: HTTPTransport$/    public let inner: HTTPTransport/'
  'App/AppModel+Slskd.swift|append|extension AppModel { func plantedOpen() { offlineGate.setMode(.open) } }'
  'App/AppModel+Slskd.swift|append|extension AppModel { func plantedHold() { offlineGate.beginReconnect() } }'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/            return role == .main \&\& reconnecting \&\& url == loginURL \&\& isLogin(request, url: url)/            return role == .main \&\& isLogin(request, url: url)/'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/            guard role != .outside, let url = request.url else { return false }/            guard let url = request.url else { return false }/'
  'Packages/MagpieKit/Sources/AurralKit/PreviewResolver.swift|sed|s/    public init(base: URL, transport: HTTPTransport) {/    public init(base: URL, transport: HTTPTransport = PreviewResolver.defaultTransport()) {/'
  'App/AppModel+Slskd.swift|append|func plantedPeek(_ t: GatedTransport) -> HTTPTransport { t.innerForTesting }'
  # Round 28 O1 fix round 2 (security SN1–SN3): `.init(`, a session by type or `.init`, `.shared` across a line break, a
  # session through `SameOriginRedirects`, an alias, a pinned line hidden in a block comment or `#if false`, reflection,
  # new package sessions and transports, a default put back or named otherwise or `any`, and the other ways out (images,
  # media, web, sockets, contents-of reads). Named after the security re-check's evasions (N…).
  'App/AppModel+Slskd.swift|append|let plantedN1b = URLSessionTransport.init()'
  'App/AppModel+Slskd.swift|append|let plantedN2b: URLSession = .init(configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|let plantedN3 = URLSession\n    .shared'
  'App/AppModel+Slskd.swift|append|let plantedN4b = SameOriginRedirects.session(configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|typealias PlantedN5b = URLSessionTransport'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/^        case .manual: return false$/        case .manual: return true \/* case .manual: return false *\//'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|append|#if false\n        case .manual: return false\n#endif'
  'App/AppModel+Slskd.swift|append|func plantedN9(_ t: GatedTransport) -> HTTPTransport? { Mirror(reflecting: t).children.first?.value as? HTTPTransport }'
  'Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|append|let plantedN12 = URLSession(configuration: .default)'
  'Packages/MagpieKit/Sources/MagpieCore/LrcLib.swift|append|let plantedN16 = URLSessionTransport()'
  'Packages/MagpieKit/Sources/AurralKit/AurralImageProxy.swift|sed|s/public init(base: URL, directory: URL?, openTransport: HTTPTransport) {/public init(base: URL, directory: URL?, openTransport: HTTPTransport = AurralOpenTransport()) {/'
  'App/AppModel+Slskd.swift|append|extension AppModel { func plantedN17(via t: HTTPTransport = PreviewResolver.defaultTransport()) {} }'
  'Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|append|func plantedN18(_ t: any HTTPTransport = AurralOpenTransport()) {}'
  'App/Screens/Shared/Artwork.swift|append|struct PlantedN11: View { var body: some View { AsyncImage(url: URL(string: "https://music.example/a.jpg")) } }'
  'App/AppModel+Slskd.swift|append|let plantedN22 = AVURLAsset(url: URL(string: "https://music.example/a.mp3")!)'
  'App/AppModel+Slskd.swift|append|let plantedN23 = try? Data(contentsOf: URL(string: "https://music.example/a")!)'
  # Round 28 O1 fix round 3 (security SN8–SN14): the security re-check's shapes the ruling keeps (P…): a session made or
  # handed back by return type, a comment between a name and its `.shared`, a pinned line hidden in a string or behind
  # a string that looks like a comment, `#if false … #else`, artwork's session reached from outside, other ways out with
  # `.init` or another AV type, package reads, a decoy of the gate's rule or wiring in a multi-line string, a split
  # `.init`, a reference to setMode, a protocol or a line-broken conformance. Not chased (known limit, D328): backtick
  # names (P01, P02), `.self.init` (P08), `Optional<URLSession>.some(.init…)` (P15), `(URLSession)(…)` (P16).
  'App/AppModel+Slskd.swift|append|func p03() -> URLSession { .init(configuration: .ephemeral) }'
  'App/AppModel+Slskd.swift|append|func p04() -> URLSession { .shared }'
  'App/AppModel+Slskd.swift|append|let p05 = URLSession // x\n    .shared'
  'App/AppModel+Slskd.swift|append|let p06a = "/*"\nlet p06 = URLSession(configuration: .ephemeral)\nlet p06b = "*/"'
  'App/AppModel+Slskd.swift|append|let p06c = "*/*"\nlet p06d = URLSession(configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|#if false\n#else\nlet p07 = URLSession(configuration: .ephemeral)\n#endif'
  'App/AppModel+Slskd.swift|append|extension ArtworkCache { static func p09() -> HTTPTransport { transport } }'
  'App/AppModel+Slskd.swift|append|let p10 = NWConnection.init(host: "music.example", port: 443, using: .tls)'
  'App/AppModel+Slskd.swift|append|let p11 = AVQueuePlayer(url: URL(string: "https://music.example/a.mp3")!)'
  'Packages/MagpieKit/Sources/MagpieCore/LrcLib.swift|append|let p12 = try? Data(contentsOf: URL(string: "https://music.example/a")!)'
  'Packages/MagpieKit/Sources/NavidromeKit/NavidromeClient.swift|append|let p12b = try? Data(contentsOf: URL(string: "https://music.example/a")!)'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sedappend|s/^        case .manual: return false$/        case .manual: return true/@@let p13 = """\n        case .manual: return false\n"""'
  'App/AppModel+Offline.swift|sedappend|s/^        offlineGate.setMode(forced ? .manual : offline ? .automatic : .open)   \/\/ Round 28 O1 (D328)$/        offlineGate.setMode(.open)/@@let p13b = """\n        offlineGate.setMode(forced ? .manual : offline ? .automatic : .open)\n"""'
  'App/AppModel+Slskd.swift|append|let p14 = URLSessionTransport\n    .init()'
  'App/AppModel+Slskd.swift|append|let p17 = AVURLAsset.init(url: URL(string: "https://music.example/a")!)'
  'App/AppModel+Slskd.swift|append|let p18 = AVAsset(url: URL(string: "https://music.example/a")!)'
  'Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|append|let p19 = """\n/*\n"""'
  'App/AppModel+Slskd.swift|append|let p20 = URLSession(\n    configuration: .ephemeral)'
  'App/AppModel+Slskd.swift|append|let p21 = Foundation.URLSession.shared'
  'App/AppModel+Slskd.swift|append|let p22 = AsyncImage.init(url: URL(string: "https://music.example/a.jpg"))'
  'App/AppModel+Slskd.swift|append|extension AppModel { func p23() { let f = offlineGate.setMode; f(.open) } }'
  'App/AppModel+Slskd.swift|append|let p24 = ArtworkCache.self.transport'
  'App/AppModel+Slskd.swift|append|protocol P25: HTTPTransport {}'
  'App/AppModel+Slskd.swift|append|struct P26:\n    HTTPTransport { func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) { fatalError() } }'
  'App/AppModel+Slskd.swift|append|let p27 = URLSession.shared'
  'App/AppModel+Slskd.swift|append|func p28() -> URLSessionTransport { .init() }'
  'Packages/MagpieKit/Sources/NavidromeKit/NavidromeClient.swift|append|let p29 = AVURLAsset(url: URL(string: "https://music.example/a")!)'
)
for entry in "${r_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  # Round 28 O1 fix round 3: `sedappend` runs "sed@@append" (a pinned line changed and a decoy of it added).
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"
  elif [ "$mode" = sedappend ]; then sed -i '' "${text%%@@*}" "$file"; printf '%b\n' "${text#*@@}" >> "$file"
  else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'L1:|G1:' <<< "$out"; then
    echo "selftest: failed without a G1/L1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${r_inplace[@]}")

# Round 29 D (D369–D374): the Aurral library's bypasses, planted where they would really go: `setRating` added to the
# allow-list, a `p` item, an `apiKey` item, a cross-origin cover redirect followed, a `flow:` id accepted by
# `deletePlaylist`, the native-method refusal dropped for `startScan`.
d29_inplace=(
  "Packages/MagpieKit/Sources/NavidromeKit/AurralLibraryMethod.swift|sed|s/^    case scrobble, star, unstar,/    case scrobble, setRating, star, unstar,/"
  "Packages/MagpieKit/Sources/NavidromeKit/SubsonicAuth.swift|append|extension SubsonicAuth { static func planted(_ pw: String) -> URLQueryItem { URLQueryItem(name: \"p\", value: pw) } }"
  "Packages/MagpieKit/Sources/NavidromeKit/LibraryFlavour.swift|append|extension LibraryFlavour { static func planted(_ k: String) -> URLQueryItem { URLQueryItem(name: \"apiKey\", value: k) } }"
  "Packages/MagpieKit/Sources/NavidromeKit/LibraryArtOrigin.swift|sed|s/^        return SameOriginRedirects.allows(from: base, to: target)$/        return true/"
  "Packages/MagpieKit/Sources/NavidromeKit/AurralLibraryMethod.swift|sed|s/^        case .deletePlaylist: return onlyStaticPlaylist(query, named: \"id\")$/        case .deletePlaylist: return true/"
  "Packages/MagpieKit/Sources/NavidromeKit/NavidromeClient.swift|sed|/public func startScan(targets: \[String\]) async throws {/{n;d;}"
)
for entry in "${d29_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${d29_inplace[@]}")

# Round 29 E1 (owner, 2026-11-23, D379, D381): a fixed address in the gate's library rule; a deletion before the switch
# journal's save (the erase moved ahead of it, and a second erase elsewhere); the journal saved a second way; Aurral's
# connect let out off the reconnect.
e1_inplace=(
  "App/AppModel.swift|sed|s/offlineGate.setLibraryBases(session.map { \$0.endpoint.bases })/offlineGate.setLibraryBases([URL(fileURLWithPath: \"\/\")])/"
  "Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift|sed|s/!libraryBases.contains(where: { isOnLibrary(url, base: \$0) })/!libraryBases.isEmpty/"
  "App/AppModel+LibrarySwitch.swift|sed|s/^            try librarySource.journal.save(journal)$/            try? await finishLibrarySwitch(journal); try librarySource.journal.save(journal)/"
  "App/AppModel+LibrarySwitch.swift|sed|s/^        guard saveLibrarySwitchJournal(journal) else { return .couldNotSave }$/        _ = await runLibrarySwitch(journal, kind: .changing); guard saveLibrarySwitchJournal(journal) else { return .couldNotSave }/"
  "App/AppModel+LibrarySource.swift|sed|s/^        guard saveLibrarySwitchJournal(journal) else { return .couldNotSave }$/        _ = saveLibrarySwitchJournal(journal)/"
  "App/AppModel+LibrarySwitch.swift|append|extension AppModel { func plantedErase(_ s: String) throws { try AudioStore.eraseScope(root: dataDirectory, scope: s) } }"
  "App/AppModel+LibrarySource.swift|append|extension AppModel { func plantedJournal(_ j: LibrarySwitchJournal) throws { try librarySource.journal.save(j) } }"
  "App/AppModel+LibrarySource.swift|append|extension AppModel { func plantedConnect() { offlineGate.permitAurralConnect() } }"
)
for entry in "${e1_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${e1_inplace[@]}")

# Round 29 E3 (owner, 2026-11-23, D389, D380): a Navidrome star from another file in Aurral only (through the mirror's
# client, and through the library session from a file that isn't Favourites'); the mirror's send called a second way;
# the mirror sending before its pair is saved.
e3_inplace=(
  "App/AppModel+Home.swift|append|extension AppModel { func plantedMirrorStar() async throws { try await mirrorNavidromeClient?.star(id: \"x\") } }"
  "App/AppModel+Playlists.swift|append|extension AppModel { func plantedStar(_ id: String) async throws { try await request { try await \$0.star(id: id) } } }"
  "App/AppModel+FavouriteMirror.swift|append|extension AppModel { func plantedSend(_ c: NavidromeClient) async throws { try await Self.sendMirrorStar(c, .song, \"x\", true) } }"
  "App/AppModel+FavouriteMirror.swift|sed|s/^        guard current(), saveMirrorLedger() else { return .notAsked }$/        _ = current()/"
)
for entry in "${e3_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%b\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${e3_inplace[@]}")

# Round 29 E4 (owner, 2026-11-23, Q10; D392, D393): a second album-request send; an extra key in either request's body;
# a read of Aurral's plugin list; Aurral's artist add; a stop sent without the own-request check (from elsewhere, and
# with the check taken off); a 54th route.
e4_inplace=(
  "Packages/MagpieKit/Sources/AurralKit/AurralClient+Requests.swift|append|extension AurralClient { func plantedAsk(_ b: Data) async throws { _ = try await ok(method: AurralRoute.albumRequestMethod, path: \"api/library/albums/request\", body: b) } }"
  "Packages/MagpieKit/Sources/AurralKit/AurralRequestModels.swift|sed|s/^                               \"artistName\": artist\])$/                               \"artistName\": artist, \"releaseMbid\": \"\"])/"
  "Packages/MagpieKit/Sources/AurralKit/AurralRequestModels.swift|append|extension AurralSongAsk { var plantedBody: [String: Any] { var o: [String: Any] = [:]; o[\"releaseMbid\"] = \"x\"; return o } }"
  "App/AppModel+AurralSources.swift|append|extension AppModel { func plantedPlugins() async throws { _ = try await aurralClient?.ok(method: \"GET\", path: \"api/plugins\") } }"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient+Requests.swift|append|extension AurralClient { func plantedArtist(_ b: Data) async throws { _ = try await ok(method: AurralRoute.albumRequestMethod, path: \"api/library/artists\", body: b) } }"
  "App/AppModel+AurralRequests.swift|append|extension AppModel { func plantedStop() async throws { _ = try await aurralClient?.stopSong(jobId: \"job-1\") } }"
  "App/AppModel+AurralRequests.swift|sed|s/^        guard canStopAurralRequest(item), let client = aurralClient, !aurralGetting.sending.contains(item.id) else { return nil }$/        guard let client = aurralClient else { return nil }/"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|sed|s/^        case 1 where rest\[0\] == \"requests\": .aurralRequests$/        case 1 where rest[0] == \"requests\": .aurralRequests\n        case 2 where rest == [\"requests\", \"page\"]: .aurralRequests/"
)
for entry in "${e4_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%s\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${e4_inplace[@]}")

# Round 32 C1 (owner, 2026-12-06, Q1; D429): iCloud's key-value store reached outside SettingsCloud.swift (from the app,
# and by name in a string from another MagpieTransfer file), and the one store taken out of SettingsCloud.swift.
c1_inplace=(
  "App/AppModel+Home.swift|append|extension AppModel { func plantedKVS() { _ = NSUbiquitousKeyValueStore.default.synchronize() } }"
  "Packages/MagpieKit/Sources/MagpieTransfer/SnapshotShelf.swift|append|let plantedKVSClass: AnyClass? = NSClassFromString(\"NSUbiquitousKeyValueStore\")"
  "Packages/MagpieKit/Sources/MagpieTransfer/SettingsCloud.swift|sed|s/store = NSUbiquitousKeyValueStore.default/store = .default/"
)
for entry in "${c1_inplace[@]}"; do
  rel="${entry%%|*}" rest="${entry#*|}"
  mode="${rest%%|*}" text="${rest#*|}"
  file="$work/$rel"
  cp "$file" "$file.orig"
  if [ "$mode" = append ]; then printf '%s\n' "$text" >> "$file"; else sed -i '' "$text" "$file"; fi
  if cmp -s "$file.orig" "$file"; then echo "selftest: the plant didn't apply: $entry" >&2; failed=1
  elif out=$("$work/scripts/check-writes.sh" 2>&1); then
    echo "selftest: NOT caught: $entry" >&2; failed=1
  elif ! grep -qE 'G1:' <<< "$out"; then
    echo "selftest: failed without a G1 reason: $entry" >&2; failed=1
  fi
  cp "$file.orig" "$file"; rm -f "$file.orig"
done
planted+=("${c1_inplace[@]}")

[ "$failed" = 0 ] || exit 1
echo "check-writes selftest: all ${#planted[@]} planted violations and ${#weakened[@]} allow-list weakenings caught; the clean tree passes"

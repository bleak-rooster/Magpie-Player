#!/usr/bin/env bash
# G1 grep check: Lidarr writes only go through LidarrWriteGate.
#
# Product code (Packages/MagpieKit/Sources, which includes MagpieTestSupport, and App/) fails when anything outside
# LidarrKit/WriteGate.swift builds a request with a write verb:
#   - any `httpMethod = ...` other than "GET" or "HEAD" (a literal verb or a variable), or
#   - a "POST" / "PUT" / "DELETE" / "PATCH" literal, except as the verb of `gate.send(...)` (which is the gate).
# Test code (Packages/MagpieKit/Tests, Tests/) is scanned for the first rule only: tests name verbs all the time in
# mock stubs, but a test that builds and sets a write method on a real request must be allowlisted (security FL7).
# Comment lines are ignored.
#
# Allowlist (file relative to the repo, and a text that must appear on the 3 lines above the hit or on it):
#   Packages/MagpieKit/Sources/NavidromeKit/NavidromeClient.swift  auth/login
#       Navidrome sign-in, not Lidarr.
#   Packages/MagpieKit/Sources/MagpieTestSupport/SharedLoginTransport.swift  auth/login
#       IT helper sharing that Navidrome sign-in (H1); refuses every non-local host (H2b G0).
#   Packages/MagpieKit/Sources/ListenBrainzKit/ListenBrainzClient+Submit.swift  G1 allowlist: listenbrainz submit-listens
#       The one non-Lidarr, non-Navidrome POST: the owner's own ListenBrainz scrobbles (D31). The router (not this
#       client) enforces D29.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral start flow
#       Round 12 Y6 (D56): Aurral's Refresh Flow, `POST /api/playlists/start/:flowId`, the one write Magpie sends to
#       Aurral's data; the client's allow-list (`AurralRoute`) refuses every other call. Pinned below.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral session
#       Round 13 (D70): Aurral's `POST /api/auth/login` and `POST /api/auth/logout` (Magpie signs in as a user; they
#       change only Aurral's own sessions). Pinned below.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral discover writes
#       Round 14 A1 (D82): Add flow (`POST /api/discover/editorial/:id/library`), Not for me
#       (`POST /api/discover/feedback`), Download songs (`POST /api/playlists/flows/:flowId/download`) and Retry a song
#       (`POST /api/playlists/shared-playlists/:playlistId/tracks/:jobId/research`), each only on the owner's tap.
#       Pinned below.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral image proxy
#       Round 14 A7 (D111): `POST /api/image-proxy` with exactly `{"src": <url>}`, only for a picture link an Aurral
#       answer named this session; it changes only Aurral's own image cache. Pinned below.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral chart flows
#       Round 15 C2 (D131, fix round): a chart flow (a chart's top N songs) is the user's own Aurral playlist:
#       `POST /api/playlists/shared-playlists` (Create flow), `POST …/:id/tracks` (songs that come in),
#       `POST …/:id/track-removals` (songs that leave, with their files) and `DELETE …/:id` (Remove flow), each only
#       on the owner's tap. Pinned below (the four sends in AurralKit/ChartFlows.swift).
#   Packages/MagpieKit/Sources/MagpieTestSupport/StubAurral.swift  G1 allowlist: stub aurral chart flows
#       The in-process stub names the verbs it answers for those routes; it sends nothing.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral recipe flows
#       Round 16: the user's own flows from a recipe: `POST /api/playlists/flows` (New flow), `PUT …/:id/enabled`
#       with exactly `{enabled: true}` (a new flow turned on so its songs download; never off), `PUT …/:id` (Edit flow:
#       the changed fields) and `DELETE …/:id` (Delete flow), each only on the owner's tap. Pinned below (the four sends
#       in AurralKit/RecipeFlows.swift; round 24 B moved the delete's send to AurralClient+Manage.swift).
#   Packages/MagpieKit/Sources/MagpieTestSupport/StubAurral.swift  G1 allowlist: stub aurral recipe flows
#       The in-process stub names the verbs it answers for those routes; it sends nothing.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral held songs
#       Round 24 B (D207, D209): a song Aurral held for review, `POST /api/playlists/jobs/:jobId/approve` (Approve) and
#       `POST …/deny` (Try another source), each only on the owner's tap on their own song. With the two deletes
#       (`DELETE /api/playlists/flows/:id`, `DELETE /api/playlists/shared-playlists/:id`, any own flow or playlist,
#       D208) they are sent only from AurralKit/AurralClient+Manage.swift. Pinned below.
#   Packages/MagpieKit/Sources/MagpieTestSupport/StubAurral.swift  G1 allowlist: stub aurral held songs
#       The in-process stub names the verb it answers for approve and deny (POST only); it sends nothing.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral requests
#       Round 29 E4 (D393): in Aurral only, Aurral 3's album request (`POST /api/library/albums/request`), song request
#       (`POST /api/library/downloads/track`), a song's stop and try again (`POST /api/playlists/jobs/:id/cancel`,
#       `/retry`) and an album's stop (`POST /api/library/albums/:id/cancel`), each once on the owner's tap (stop and try
#       again only on the user's own requests), sent only from AurralKit/AurralClient+Requests.swift. Pinned below.
#   Packages/MagpieKit/Sources/AurralKit/AurralClient.swift  G1 allowlist: aurral live charts
#       Round 40 A1 (D586): Update now on a live chart Aurral keeps, `POST /api/playlists/static-playlists/:id/sync`
#       (Aurral 3 only, no body, once on the owner's tap), sent only from AurralKit/AurralClient+LiveCharts.swift.
#       Pinned below.
#   Packages/MagpieKit/Tests/RequestsTests/FindsIT.swift  G1 allowlist: devLidarr
#       Raw requests to the dev Lidarr for IT set-up and clean-up (manual import, removing the test artist), after
#       TryDevStack verified the host is local and the dev marker matches (G0). Never product code.
#   Tests/MagpieUITests/ChartFlowUITests.swift  G1 allowlist: stub reset
#       Round 15 C2: the UI test empties the localhost stub Aurral (its own control route) before it runs.
#   Packages/MagpieKit/Tests/MagpieCoreTests/HTTPTransportTests.swift  RedirectStub
#       A POST into a URLProtocol stub (redirect policy test); nothing leaves the process.
#   Packages/MagpieKit/Tests/MagpieCoreTests/SharedLoginTransportTests.swift  auth/login
#       A login request handed to MockTransport.
#   Packages/MagpieKit/Tests/MagpieCoreTests/OfflineGateTests.swift  auth/login
#       Round 28 O1 (D328): a login request the offline gate is asked about, handed to MockTransport.
#   Packages/MagpieKit/Sources/SlskdKit/SlskdRoute.swift, SlskdClient.swift  G1 allowlist: slskd clean-up
#       Round 23 (D192): slskd's three clean-up DELETEs (a finished transfer's record, a file or folder directly inside
#       its downloads folder), only through `SlskdWriteGate.perform`, only from the clean slate. Pinned below.
#   Packages/MagpieKit/Sources/SlskdKit/SlskdRoute.swift  G1 allowlist: slskd keep connected
#       Round 24 (D218): "Keep Soulseek connected" asks slskd to reconnect, `PUT /api/v0/server` with no body, only
#       through the gate's `connect` shape, only from `SlskdKeepConnected.check`. Pinned below.
#   Packages/MagpieKit/Sources/MagpieTestSupport/FakeSlskd.swift  G1 allowlist: stub slskd
#       The in-process stub names the verb it answers for those routes; it sends nothing.
#   TV/Aurral/TVAurralReadOnlyTransport.swift  G1 allowlist: tv aurral session
#       Round 33 A1 fix round 1 (S-M3, D519): the TV's read-only guard names the session's two POSTs (login, logout) as
#       the only non-GET calls it lets through; it sends nothing itself. Its pairs are pinned whole below.
#   Tests/MagpieTVTests/DiscoverTests.swift  G1 allowlist: tv aurral guard test
#       Round 33 A1 fix round 1 (S-M3): the hosted test builds the write-shaped requests the guard must refuse; the
#       guard throws before any is sent (the test asserts nothing reached its in-process fake).
#   Packages/MagpieKit/Sources/AudioMuseKit/AudioMuseRoute.swift, AudioMuseClient.swift  G1 allowlist: audiomuse sign-in
#       Round 41 A1 (D600): AudioMuse-AI's sign-in, its one POST; its other call is a GET (both pinned whole below).
#   Packages/MagpieKit/Sources/HubKit/HubClient.swift  G1 allowlist: hub sign-in / G1 allowlist: hub sign-out
#       Round 43 I1 (owner, 2026-12-18; D652): a device's own sign-in to a Magpie server (`POST /hub/api/devices`) and
#       sign-out (`DELETE /hub/api/devices/current`); they change only the server's list of devices. Pinned whole below.
#   Packages/MagpieKit/Tests/HubKitTests/HubTransportTests.swift  G1 allowlist: hub transport test
#       Round 43 I1 (D653): write-shaped requests handed to MockTransport through `HubTransport`; nothing leaves the process.
#   Packages/MagpieKit/Sources/MagpieTestSupport/StubHub.swift  G1 allowlist: stub hub
#       Round 43 I1 (D657): the in-process Magpie server names the verbs it answers and signs in to the in-process
#       stub services it forwards to; it sends nothing anywhere else (it answers only its own origin).
#   App/AppModel+AurralDelete.swift  exactly the line `static let confirm = "Delete"`
#       Round 24 C (D212, fix round 1 I3): the Delete confirmation's button says "Delete" (the plan's words); copy, never
#       a request's verb. Only that one line in that one file; no tag is honoured for it.
#
# G1_SRC overrides the product tree to scan and skips the others (used to check this script against a planted
# violation).
set -euo pipefail
cd "$(dirname "$0")/.."
if [ -n "${G1_SRC:-}" ]; then
  product=("$G1_SRC")
  tests=()
else
  product=(Packages/MagpieKit/Sources App)
  tests=(Packages/MagpieKit/Tests Tests)
  # Round 32 T0 (D454): the Apple TV app's sources are product code too.
  [ -d TV ] && product+=(TV)
fi
gate="Packages/MagpieKit/Sources/LidarrKit/WriteGate.swift"
[ -n "${G1_SRC:-}" ] && gate="$G1_SRC/LidarrKit/WriteGate.swift"
allow=(
  "Packages/MagpieKit/Sources/NavidromeKit/NavidromeClient.swift|auth/login"
  "Packages/MagpieKit/Sources/MagpieTestSupport/SharedLoginTransport.swift|auth/login"
  "Packages/MagpieKit/Sources/ListenBrainzKit/ListenBrainzClient+Submit.swift|G1 allowlist: listenbrainz submit-listens"
  "Packages/MagpieKit/Tests/RequestsTests/FindsIT.swift|G1 allowlist: devLidarr"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral start flow"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral session"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral discover writes"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral image proxy"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral chart flows"
  "Packages/MagpieKit/Sources/MagpieTestSupport/StubAurral.swift|G1 allowlist: stub aurral chart flows"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral recipe flows"
  "Packages/MagpieKit/Sources/MagpieTestSupport/StubAurral.swift|G1 allowlist: stub aurral recipe flows"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral held songs"
  "Packages/MagpieKit/Sources/MagpieTestSupport/StubAurral.swift|G1 allowlist: stub aurral held songs"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral requests"
  "Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|G1 allowlist: aurral live charts"
  "Tests/MagpieUITests/ChartFlowUITests.swift|G1 allowlist: stub reset"
  "Packages/MagpieKit/Tests/MagpieCoreTests/HTTPTransportTests.swift|RedirectStub"
  "Packages/MagpieKit/Tests/MagpieCoreTests/SharedLoginTransportTests.swift|auth/login"
  "Packages/MagpieKit/Tests/MagpieCoreTests/OfflineGateTests.swift|auth/login"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdRoute.swift|G1 allowlist: slskd clean-up"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift|G1 allowlist: slskd clean-up"
  "Packages/MagpieKit/Sources/SlskdKit/SlskdRoute.swift|G1 allowlist: slskd keep connected"
  "Packages/MagpieKit/Sources/MagpieTestSupport/FakeSlskd.swift|G1 allowlist: stub slskd"
  "TV/Aurral/TVAurralReadOnlyTransport.swift|G1 allowlist: tv aurral session"
  "Packages/MagpieKit/Sources/AudioMuseKit/AudioMuseRoute.swift|G1 allowlist: audiomuse sign-in"
  "Packages/MagpieKit/Sources/AudioMuseKit/AudioMuseClient.swift|G1 allowlist: audiomuse sign-in"
  "Tests/MagpieTVTests/DiscoverTests.swift|G1 allowlist: tv aurral guard test"
  "Packages/MagpieKit/Sources/HubKit/HubClient.swift|G1 allowlist: hub sign-in"
  "Packages/MagpieKit/Sources/HubKit/HubClient.swift|G1 allowlist: hub sign-out"
  "Packages/MagpieKit/Tests/HubKitTests/HubTransportTests.swift|G1 allowlist: hub transport test"
  "Packages/MagpieKit/Sources/MagpieTestSupport/StubHub.swift|G1 allowlist: stub hub"
)
[ -n "${G1_SRC:-}" ] && allow=("$G1_SRC/NavidromeKit/NavidromeClient.swift|auth/login"
                               "$G1_SRC/MagpieTestSupport/SharedLoginTransport.swift|auth/login")

# R24H fix round 2: one normalised view of `file:line:text` hits: whole-line comments dropped, a trailing `//` comment
# stripped (only when no quote follows it, so a URL in a string stays), leading and trailing space trimmed.
clean_lines() {
  perl -ne 'my ($f, $n, $t) = /^([^:]+):(\d+):(.*)$/ or next; next if $t =~ m{^\s*//};
            $t =~ s{\s+//[^"]*$}{}; $t =~ s/^\s+|\s+$//g; print "$f:$n:$t\n"'
}

# R24H fix round 3 N1: the Lidarr checks read a normalised copy of the product tree, in which a line that starts with
# `.` or `:` is joined to the line before it (so `gate` / `.send(` or `confinedAs` / `: .trialDelete` across two lines
# reads as one). `ngrep` greps it and answers with the product's own paths.
# Round 40 (2026-12-17): the copy is made once, here, in one perl process. Made on first use inside `ngrep`, it was lost
# with each `$(ngrep …)` subshell: every call made it again (91 of a run's 117 s) and none was ever removed.
norm_root=$(mktemp -d "${TMPDIR:-/tmp}/check-writes-norm.XXXXXX")
trap 'rm -rf "$norm_root"' EXIT   # cleanup_norm takes over below
find "${product[@]}" -name '*.swift' | perl -MFile::Path=make_path -MFile::Basename=dirname -e '
  my $root = shift @ARGV; my %made;
  while (my $f = <STDIN>) {
    chomp $f; my $dir = "$root/" . dirname($f);
    $made{$dir}++ or make_path($dir);
    open(my $in, "<", $f) or die "check-writes: $f: $!\n"; local $/; my $t = <$in>; close $in;
    $t = "" unless defined $t;
    $t =~ s/\n[ \t]*(?=[.:])/ /g;
    open(my $out, ">", "$root/$f") or die "check-writes: $root/$f: $!\n"; print {$out} $t; close $out or die "check-writes: $!\n";
    $/ = "\n";
  }' "$norm_root"
ngrep() { (cd "$norm_root" && grep -rnE --include='*.swift' "$@" "${product[@]}") || true; }
# Round 28 O1 fix round 3 (security SN16): the offline-gate check's copy (og_root) goes with it.
cleanup_norm() { [ -n "$norm_root" ] && rm -rf "$norm_root"; [ -n "${og_root:-}" ] && rm -rf "$og_root"; return 0; }
trap cleanup_norm EXIT

method_sets() {
  grep -rnE --include='*.swift' 'httpMethod[[:space:]]*=[^=]' "$@" \
    | grep -vE 'httpMethod[[:space:]]*=[[:space:]]*"(GET|HEAD)"' || true
}

hits=$(
  {
    method_sets "${product[@]}"
    grep -rniE --include='*.swift' '"(POST|PUT|DELETE|PATCH)"' "${product[@]}" | clean_lines |
      grep -iE '^[^:]+:[0-9]+:.*"(POST|PUT|DELETE|PATCH)"' | grep -vE 'gate\.send\("' || true
    [ ${#tests[@]} -eq 0 ] || method_sets "${tests[@]}"
  } | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -v "^$gate:" | cut -d: -f1,2 | sort -u
)

bad=0
for hit in $hits; do
  file="${hit%%:*}" line="${hit##*:}"
  ok=0
  # Round 24 C fix round 1 (I3): the Delete button's word, on its one exact line.
  if [ "$file" = "App/AppModel+AurralDelete.swift" ] &&
     [ "$(sed -n "${line}p" "$file")" = '    static let confirm = "Delete"' ]; then ok=1; fi
  for entry in "${allow[@]}"; do
    if [ "$file" = "${entry%%|*}" ] &&
       sed -n "$((line > 3 ? line - 3 : 1)),${line}p" "$file" | grep -qF "${entry##*|}"; then ok=1; fi
  done
  if [ "$ok" = 0 ]; then
    echo "G1: write verb outside LidarrWriteGate: $file:$line: $(sed -n "${line}p" "$file" | sed 's/^[[:space:]]*//')" >&2
    bad=1
  fi
done
# R17: the one queue write, DELETE /queue/{id}, is sent only with the runner's `queueRemoval` query, spelled exactly
# removeFromClient=true&blocklist=true&skipRedownload=true (the gate refuses any other shape too).
if [ -z "${G1_SRC:-}" ]; then
  queue_sends=$(grep -rnE --include='*.swift' 'gate\.send\("DELETE",[[:space:]]*"queue/' "${product[@]}" || true)
  while IFS= read -r q; do
    [ -n "$q" ] || continue
    case "$q" in
      *'?\(Self.queueRemoval)"'*) ;;
      *) echo "G1: queue delete without the one allowed query: ${q%%:*}" >&2; bad=1 ;;
    esac
  done <<< "$queue_sends"
  stall="Packages/MagpieKit/Sources/Requests/RequestRunner+Stall.swift"
  grep -qF 'static let queueRemoval = "removeFromClient=true&blocklist=true&skipRedownload=true"' "$stall" ||
    { echo "G1: $stall: queueRemoval isn't exactly removeFromClient=true&blocklist=true&skipRedownload=true" >&2; bad=1; }
  # D49 (round 12 item 6): the gate's `queueRestartAny` shape (Settings › Downloads in Lidarr restarts ANY download) is
  # named only by the screen's restarter and the runner's counted removal, only as a queue delete with the same exact
  # query, never through a variable.
  restarter="Packages/MagpieKit/Sources/Requests/DownloadsInLidarr.swift"
  trialfile="Packages/MagpieKit/Sources/Requests/RequestRunner+Trial.swift"
  singlesfile="Packages/MagpieKit/Sources/Requests/SinglesSwitch.swift"
  keptsinglefile="Packages/MagpieKit/Sources/Requests/RequestRunner+KeptSingle.swift"
  cleanslatefile="Packages/MagpieKit/Sources/Requests/RequestRunner+CleanSlate.swift"
  monitoringfile="Packages/MagpieKit/Sources/Requests/MonitoringChange.swift"
  # Round 15 C3 (re-review m2): the singles-switch journal the gate trusts is made and written only by its owners: the
  # store type only in SinglesSwitch.swift and the runner's rebuild (one shared store per Lidarr), and nothing else saves
  # to a switcher's store.
  for f in $(grep -rlE --include='*.swift' 'SinglesSwitchStore' "${product[@]}" | sort -u || true); do
    case "$f" in
      "$singlesfile"|App/AppModel+Requests.swift) ;;
      *) echo "G1: the singles-switch journal named outside its owners: $f" >&2; bad=1 ;;
    esac
  done
  [ "$(grep -c 'SinglesSwitchStore.shared(fileURL:' App/AppModel+Requests.swift)" = 1 ] ||
    { echo "G1: App/AppModel+Requests.swift: the singles journal isn't the one shared store" >&2; bad=1; }
  if grep -rnE --include='*.swift' '(switcher|singlesSwitcher\??)\.store\.save\(' "${product[@]}" | grep -v "^$singlesfile:" | grep -q .; then
    echo "G1: a singles-switch journal saved outside SinglesSwitch.swift" >&2; bad=1
  fi
  # R24H fix round 2 (controller ruling): every `confinedAs` (any spacing) is compared whole: the trimmed line, a trailing
  # `//` comment dropped, must be exactly one of these `file|line` pins. Round 15 C3 (D147, D146) the trial Reject's
  # delete and the singles switch's journal; round 22 (D172) a kept single's delete; round 23 (D191) the clean slate's
  # blocklist delete; D49 / round 13 (D63) / Y5 I9 the restarter's and Stall's queue restarts and the restart's search.
  # The owned-artist writes (round 24) have no shape a caller can name: `performOwned` / `performCleanup`, below.
  shaped_pins=(
    "$trialfile|_ = try await gate.send(\"DELETE\", \"trackfile/bulk\", body: TrackFileIdsBody(trackFileIds: ids), confinedAs: .trialDelete)"
    "$keptsinglefile|_ = try await gate.send(\"DELETE\", \"trackfile/bulk\", body: TrackFileIdsBody(trackFileIds: ids), confinedAs: .keptSingleDelete)"
    "$cleanslatefile|_ = try await gate.send(\"DELETE\", \"blocklist/bulk\", body: BlocklistIdsBody(ids: ids), confinedAs: .blocklistCleanup)"
    "$singlesfile|_ = try await gate.send(\"PUT\", \"artist/editor\", body: FollowBody(artistIds: [job.artistId], monitorNewItems: \"none\"), confinedAs: .singlesSwitch)"
    "$singlesfile|_ = try await gate.send(\"PUT\", \"artist/editor\", body: FollowBody(artistIds: [job.artistId], monitorNewItems: job.originalFollow), confinedAs: .singlesSwitch)"
    "$singlesfile|_ = try await gate.send(\"PUT\", \"artist/editor\", body: ProfileBody(artistIds: [job.artistId], metadataProfileId: job.singlesProfileId!), confinedAs: .singlesSwitch)"
    "$singlesfile|_ = try await gate.send(\"PUT\", \"artist/editor\", body: ProfileBody(artistIds: [job.artistId], metadataProfileId: job.originalProfileId), confinedAs: .singlesSwitch)"
    "$singlesfile|let data = try await gate.send(\"POST\", \"command\", body: RefreshBody(name: \"RefreshArtist\", artistId: job.artistId), confinedAs: .singlesSwitch)"
    "$singlesfile|_ = try await gate.send(\"PUT\", \"album/monitor\", body: UnmonitorBody(albumIds: extras, monitored: false), confinedAs: .singlesSwitch)"
    "$stall|_ = try await gate.send(\"DELETE\", \"queue/\\(queueId)?\\(Self.queueRemoval)\", body: nil, confinedAs: .queueRestartAny)"
    "$restarter|_ = try await gate.send(\"DELETE\", \"queue/\\(queueId)?\\(Self.queueRemoval)\", body: nil, confinedAs: .queueRestartAny, allowForeign: false, allowFinished: !deferred)"
    "$restarter|_ = try await gate.send(\"DELETE\", \"queue/\\(queueId)?\\(Self.queueRemoval)\", body: nil, confinedAs: .queueRestartAny, allowForeign: true, allowFinished: !deferred)"
    "$restarter|_ = try await gate.send(\"POST\", \"command\", body: SearchBody(name: \"AlbumSearch\", albumIds: rest), confinedAs: .restartSearch)"
    # Round 27 R (D289, D293): the whole-library MissingAlbumSearch, sent from this one line only (counted below too).
    "App/AppModel+MissingAlbums.swift|_ = try await gate.send(\"POST\", \"command\", body: MissingAlbumSearch.Body(), confinedAs: .missingAlbumSearch)"
  )
  shaped=$(ngrep 'confinedAs[[:space:]]*:' | grep -v "^$gate:" | clean_lines || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    file="${s%%:*}" rest="${s#*:}"; text="${rest#*:}"
    ok=0
    for pin in "${shaped_pins[@]}"; do [ "$file|$text" = "$pin" ] && ok=1 && break; done
    [ "$ok" = 1 ] || { echo "G1: a confined write that isn't exactly as pinned: $file:${rest%%:*}" >&2; bad=1; }
  done <<< "$shaped"
  # R24H fix round 2: the owned-artist writes go only through the gate's own entry points, named only on these exact
  # lines of MonitoringChange.swift; the gate builds each request from the saved intent.
  owned_call_pins=(
    "$monitoringfile|_ = try await gate.performOwned(intentId: job.id, step: .unmonitor)"
    "$monitoringfile|_ = try await gate.performOwned(intentId: job.id, step: .profile)"
    "$monitoringfile|let data = try await gate.performOwned(intentId: job.id, step: .refresh)"
    "$monitoringfile|_ = try await gate.performOwned(intentId: job.id, step: .monitor)"
    "$monitoringfile|_ = try await gate.performOwned(intentId: job.id, step: .search)"
    "$monitoringfile|_ = try await gate.performCleanup(intentId: job.id)"
  )
  owned_calls=$(ngrep '\b(performOwned|performCleanup|sendConfined|OwnedShape)\b' | grep -v "^$gate:" | clean_lines || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    file="${s%%:*}" rest="${s#*:}"; text="${rest#*:}"
    ok=0
    for pin in "${owned_call_pins[@]}"; do [ "$file|$text" = "$pin" ] && ok=1 && break; done
    [ "$ok" = 1 ] || { echo "G1: an owned-artist write named outside its pinned lines: $file:${rest%%:*}" >&2; bad=1; }
  done <<< "$owned_calls"
  # 2 + 5: at most one write call per line anywhere, and never a write function taken as a value.
  multi=$(ngrep 'gate[[:space:]]*\.[[:space:]]*(send|performOwned|performCleanup)[[:space:]]*\(.*gate[[:space:]]*\.[[:space:]]*(send|performOwned|performCleanup)[[:space:]]*\(' \
            | grep -v "^$gate:" | clean_lines | grep -E 'gate\.(send|performOwned|performCleanup)[[:space:]]*\(.*gate\.(send|performOwned|performCleanup)[[:space:]]*\(' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: more than one gate write on one line: ${s%%:*}" >&2; bad=1
  done <<< "$multi"
  refs=$(ngrep 'gate\.(send|performOwned|performCleanup)' | grep -v "^$gate:" | clean_lines |
           grep -E '=[[:space:]]*gate\.(send|performOwned|performCleanup)\b|gate\.(send|performOwned|performCleanup)([^(a-zA-Z]|$)' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: a gate write taken as a value, not called: ${s%%:*}" >&2; bad=1
  done <<< "$refs"
  # N1 (V4, V2): a gate write split from `gate` (`gate` then `.send(` on the next line), and a write gate bound to any
  # name but `gate` (`let g = gate`, a `g: LidarrWriteGate` parameter, a capture `[g = gate]`, a new gate kept as `g`):
  # every write must read `gate.send(` / `gate.performOwned(` / `gate.performCleanup(` on one line.
  split=$(ngrep 'gate[[:space:]]+\.[[:space:]]*[A-Za-z]|gate\.[[:space:]]+[A-Za-z]' | grep -v "^$gate:" | clean_lines |
            grep -E 'gate[[:space:]]+\.[[:space:]]*[A-Za-z]|gate\.[[:space:]]+[A-Za-z]' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: a gate write split across lines or spaced: ${s%%:*}" >&2; bad=1
  done <<< "$split"
  gate_names=$(ngrep 'LidarrWriteGate|gate' | grep -v "^$gate:" | clean_lines | perl -ne '
      my ($f, $n, $t) = /^([^:]+):(\d+):(.*)$/ or next;
      next if "$f|$t" eq "App/AppModel+Requests.swift|let reader = gate ?? LidarrWriteGate(";
      my @bad;
      push @bad, $1 while $t =~ /\b(?:let|var)\s+(\w+)\s*(?::[^=]*)?=\s*(?:self\.)?gate\b(?!\s*\.)/g;
      push @bad, $1 while $t =~ /\b(?:let|var)\s+(\w+)\s*(?::[^=]*)?=[^;]*\bLidarrWriteGate\s*\(/g;
      push @bad, $1 while $t =~ /\b(\w+)\??\s*:\s*\[?\s*LidarrWriteGate\b(?!\s*\.)/g;
      push @bad, $1 while $t =~ /\[\s*(?:weak\s+|unowned\s+)?(\w+)\s*=\s*(?:self\.)?gate\b/g;
      print "$f:$n:$_\n" for grep { $_ ne "gate" } @bad;' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: a write gate bound to another name (${s##*:}): ${s%%:*}" >&2; bad=1
  done <<< "$gate_names"
  lk4="Packages/MagpieKit/Sources/LidarrKit"
  # R24H fix round 4 N-2 (controller ruling): outside LidarrKit a `.send(` / `.performOwned(` / `.performCleanup(` has
  # one of these literal receivers only (the gate's is `gate`; the others are HTTP transports, slskd's own gated
  # connection and Aurral's client), so no alias (`g?`, `$0`, `[gate][0]`, `m.gate`, `self.gate`) can reach the gate.
  receivers=$(ngrep '\.[[:space:]]*(send|performOwned|performCleanup)[[:space:]]*\(' | grep -v "^Packages/MagpieKit/Sources/LidarrKit/" | clean_lines |
      perl -ne 'my ($f, $n, $t) = /^([^:]+):(\d+):(.*)$/ or next;
                while ($t =~ /((?:[\w\$]+[?!]?\s*\.\s*)*[\w\$]+[?!]?|[\]\)])\s*\.\s*(?:send|performOwned|performCleanup)\s*\(/g) {
                  my $r = $1; $r =~ s/\s+//g;
                  print "$f:$n:$r\n" unless $r =~ /^(gate|transport|inner|probeTransport|client\.connection|Self)$/;
                }' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: a send whose receiver isn't literally gate (${s##*:}): ${s%%:*}" >&2; bad=1
  done <<< "$receivers"
  # The verb of every gate send outside the gate is a literal on the line, nothing computed.
  computed=$(ngrep 'gate\.send[[:space:]]*\(' | grep -v "^$gate:" | clean_lines |
      perl -ne 'my ($f, $n, $t) = /^([^:]+):(\d+):(.*)$/ or next;
                while ($t =~ /gate\.send\s*\(\s*(.{0,24})/g) { my $rest = $1; print "$f:$n\n" unless $rest =~ /^"(POST|PUT|DELETE)"\s*,/; }' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: a gate send whose verb isn't a literal: ${s%%:*}" >&2; bad=1
  done <<< "$computed"
  # No `[gate]`, and no other name bound to an expression's `.gate` (`let g = m.gate`).
  wrapped=$(ngrep 'gate' | grep -v "^$gate:" | clean_lines |
      perl -ne 'my ($f, $n, $t) = /^([^:]+):(\d+):(.*)$/ or next;
                print "$f:$n:[gate]\n" if $t =~ /\[\s*(?:self\s*\.\s*)?gate\s*[?!]?\s*\]/;
                while ($t =~ /\b(?:let|var)\s+(\w+)\s*(?::[^=]*)?=[^;{]*?[\w\$\])][?!]?\s*\.\s*gate\b/g) { print "$f:$n:$1\n" if $1 ne "gate"; }' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: a write gate wrapped or taken from another value (${s##*:}): ${s%%:*}" >&2; bad=1
  done <<< "$wrapped"
  # R24H fix round 4 N-1 (controller ruling): the consent records' types are named only by their owners, and the
  # ledger's file name only by the ledger (in any spelling that starts it).
  for f in $(ngrep '\b(MonitoringIntent|UnmonitoredKept|MonitoringBook)\b' | clean_lines |
             grep -E '^[^:]+:[0-9]+:.*\b(MonitoringIntent|UnmonitoredKept|MonitoringBook)\b' | cut -d: -f1 | sort -u || true); do
    case "$f" in
      "$lk4/Ledger.swift"|"$lk4/MonitoringIntent.swift"|"$lk4/WriteGate.swift"|"$lk4/WriteConfinement.swift"|"$lk4/WriteConfinement+Owned.swift"|Packages/MagpieKit/Sources/Requests/MonitoringChange.swift) ;;
      *) echo "G1: a monitoring consent record named outside its owners: $f" >&2; bad=1 ;;
    esac
  done
  for f in $(ngrep 'lidarr-ledger|ledger-mon' | clean_lines | grep -E '^[^:]+:[0-9]+:.*(lidarr-ledger|ledger-mon)' | cut -d: -f1 | sort -u || true); do
    [ "$f" = "$lk4/Ledger.swift" ] || { echo "G1: the ledger's file name spelled outside the ledger: $f" >&2; bad=1; }
  done
  grep -qF 'static let queueRemoval = "removeFromClient=true&blocklist=true&skipRedownload=true"' "$restarter" ||
    { echo "G1: $restarter: queueRemoval isn't exactly removeFromClient=true&blocklist=true&skipRedownload=true" >&2; bad=1; }
  # Round 13 item 6 (D63; Z4 review I1): every `allowForeign:` / `includeForeign:` ARGUMENT in product code, whatever
  # its value (a literal, a variable, an expression), must be one of these exact lines, each exactly once: the screen's
  # flagged confirmation and Restart all's second button (the only places it's turned on), the lines that pass it on
  # (screen → restarter → gate) and the gate's own. Declarations (`allowForeign: Bool`) don't count. And only the
  # screen makes a restarter or a screen state, or calls restart/restartAll on them.
  view="App/Screens/Settings/LidarrDownloadsView.swift"
  lk="Packages/MagpieKit/Sources/LidarrKit"
  flagged=$(grep -rnE --include='*.swift' '(allowForeign|includeForeign):' "${product[@]}" |
            grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' |
            perl -ne 'my ($f, $n, $t) = /^([^:]+):(\d+):(.*)$/ or next; (my $u = $t) =~ s/(allowForeign|includeForeign):\s*Bool//g;
                      next unless $u =~ /(allowForeign|includeForeign):/; $t =~ s/^\s+|\s+$//g; print "$f|$t\n"' || true)
  allowed_flag_lines=(
    "$view|Task { await screen.restart([row], model: model, allowForeign: true) }"
    "$view|Task { await screen.restartAll(rows, model: model, includeForeign: true) }"
    "$view|message = LidarrDownloadsCopy.summary([await restarter.restart(row, allowForeign: allowForeign)])"
    "$view|message = LidarrDownloadsCopy.summary(await restarter.restartAll(rows, includeForeign: includeForeign))"
    "$restarter|return await restartOne(row, allowForeign: allowForeign)"
    "$restarter|let outcome = await restartOne(row, allowForeign: includeForeign && row.foreign)"
    # Round 27 R (D292): Restart and Clear all share one removal; each passes on the fresh read's "another app's",
    # Clear all only past its `guard !foreign || includeForeign` (the confirmation's flag).
    "$restarter|let removal = try await removeOne(queueId, item, albums: albums, allowForeign: foreign, deferred: false)"
    "$restarter|let removal = try await removeOne(target.queueId, item, albums: albums, allowForeign: foreign, deferred: true)"
    # Round 27 R (D292, owner's Q2): Clear all's one confirmation (shared by Settings › Lidarr and Downloads in Lidarr)
    # sets the flag; the model passes it on to the restarter.
    "App/Screens/Settings/MissingAlbumsSection.swift|Task { await model.clearAllDownloads(confirmed, includeForeign: true) }"
    "App/AppModel+MissingAlbums.swift|let outcome = await restarter.clearAll(plan, includeForeign: includeForeign) { done, total in"
    "$restarter|"'_ = try await gate.send("DELETE", "queue/\(queueId)?\(Self.queueRemoval)", body: nil, confinedAs: .queueRestartAny, allowForeign: true, allowFinished: !deferred)'
    "$lk/WriteGate.swift|try await send(method, path, body: body, shape: shape, allowForeign: allowForeign)"
    "$lk/WriteGate.swift|confined = .queueRestartAny(id, allowForeign: allowForeign, allowFinished: allowFinished)"
    "$lk/WriteConfinement.swift|return await Self.queueRestartAny(id, allowForeign: allowForeign, allowFinished: allowFinished, lidarr: lidarr)"
    # Round 27 R fix round 2 (L-M2b): the gate's overload that also says whether a finished-but-not-added copy may go,
    # and the restarter's non-foreign removal, which names allowForeign: false with it.
    "$lk/WriteGate.swift|try await send(method, path, body: body, shape: shape, allowForeign: allowForeign, allowFinished: allowFinished)"
    "$restarter|"'_ = try await gate.send("DELETE", "queue/\(queueId)?\(Self.queueRemoval)", body: nil, confinedAs: .queueRestartAny, allowForeign: false, allowFinished: !deferred)'
  )
  seen_flag_lines=""
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    ok=0
    for a in "${allowed_flag_lines[@]}"; do [ "$s" = "$a" ] && ok=1 && break; done
    if [ "$ok" = 0 ]; then
      echo "G1: allowForeign/includeForeign passed outside its pinned lines: ${s%%|*}" >&2; bad=1
    elif grep -qxF -- "$s" <<< "$seen_flag_lines"; then
      echo "G1: a pinned allowForeign/includeForeign line appears twice: ${s%%|*}" >&2; bad=1
    else
      seen_flag_lines+="$s"$'\n'
    fi
  done <<< "$flagged"
  callers=$(grep -rnE --include='*.swift' '(restarter|screen)\.(restart|restartAll)\(|LidarrDownloadRestarter\(|LidarrDownloadsScreen\(' \
              "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -v "^$view:" | clean_lines |
              grep -vxE '^App/AppModel\+MissingAlbums\.swift:[0-9]+:let made = LidarrDownloadRestarter\(lidarr: client, gate: gate, runner: runner\)$' || true)
  # Round 27 R fix round 1 (L4): that one restarter (the model's, shared with Downloads in Lidarr) is made on one line.
  [ "$(grep -rcF --include='*.swift' 'LidarrDownloadRestarter(lidarr:' "${product[@]}" | awk -F: '{s+=$2} END {print s}')" = 1 ] ||
    { echo "G1: the restarter is made in more than one place" >&2; bad=1; }
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: the restarter is made or called outside Downloads in Lidarr's screen: ${s%%:*}" >&2; bad=1
  done <<< "$callers"
  # Round 27 R (D293): the whole-library MissingAlbumSearch and Clear all.
  missingfile="App/AppModel+MissingAlbums.swift"
  mas="$lk/MissingAlbumSearch.swift"
  # The command's allow-list entry, its body rule, the gate's "only ever the named shape" guard and its checks, whole.
  for pinned_line in \
    'static let allowedCommands: Set<String> = ["albumsearch", "artistsearch", "refreshartist", "missingalbumsearch"]' \
    'return object.count == 1 ? nil : "MissingAlbumSearch body must be exactly its name"' \
    'if missingSearch, shape != .missingAlbumSearch || owned != nil {' \
    'guard missingSearch, owned == nil else { throw refused(target, "missingAlbumSearch is a MissingAlbumSearch command only") }' \
    'if t.timeIntervalSince(last) < MissingAlbumSearch.floor { throw refused(target, MissingAlbumSearch.tooSoon) }' \
    'if running { throw refused(target, MissingAlbumSearch.alreadyRunning) }' \
    'let running = commands.contains { $0.name == "missingalbumsearch" && ["queued", "started"].contains($0.status) }' \
    'guard let commands = try? await strictCommandNamesAndStatuses() else {' \
    'guard target.query.isEmpty else { throw refused(target, "missingAlbumSearch carries no query") }   // fix round 1 task M6' \
    'missingSearchStore.restore(previous, scope: scope)   // fix round 1 L6: nothing was sent after all' \
    'do { try missingSearchStore.save(t, scope: scope) } catch { throw WriteGateError.logUnavailable }'; do
    [ "$(grep -cF -- "$pinned_line" "$lk/WriteGate.swift")" = 1 ] ||
      { echo "G1: $lk/WriteGate.swift: the MissingAlbumSearch rule isn't exactly as pinned: $pinned_line" >&2; bad=1; }
  done
  # Fix round 1 L1: in the gate's send for it, in this order: the switch, the confined turn, the record's floor, the
  # strict command read, the switch again, the record saved, the one deliver.
  perl -ne 'BEGIN { $in = 0; $n = 0 } $in = 1 if /private func sendMissingAlbumSearch\(/; next unless $in;
            if (/^\s*guard enabled else \{ throw WriteGateError\.disabled \}/) { $n++; $on1 ||= $. if $n == 1; $on2 = $. if $n == 2 }
            $turn ||= $. if /^\s*await takeConfinedTurn\(\)$/; $pass ||= $. if /^\s*defer \{ passConfinedTurn\(\) \}$/;
            $floor ||= $. if /t\.timeIntervalSince\(last\) < MissingAlbumSearch\.floor/;
            $read ||= $. if /strictCommandNamesAndStatuses\(\)/; $save ||= $. if /missingSearchStore\.save\(t, scope: scope\) \} catch/;
            $send ||= $. if /return try await deliver\(target, data\)/; if (/^    \}$/) { $in = 0; last }
            END { exit(($n == 2 && $on1 && $turn && $pass && $floor && $read && $on2 && $save && $send
                        && $on1 < $turn && $turn < $pass && $pass < $floor && $floor < $read && $read < $on2
                        && $on2 < $save && $save < $send) ? 0 : 1) }' "$lk/WriteGate.swift" ||
    { echo "G1: $lk/WriteGate.swift: the MissingAlbumSearch checks aren't in their pinned order" >&2; bad=1; }
  # Fix round 1 M3: the record is forgotten only through the gate's helper, from disconnect and sign-out; the entry
  # points are called from their one line each.
  for f in $(ngrep '\bforgetRecord\(' | clean_lines | cut -d: -f1 | sort -u || true); do
    case "$f" in "$mas"|"$gate") ;; *) echo "G1: the missing-album search record forgotten outside the gate: $f" >&2; bad=1 ;; esac
  done
  # Fix round 2 (L-M3b, L-L2b, SM1): every mention (a call, a spaced call, a function reference, a declaration) of the
  # Missing albums entry points, the steps they go through, the shared restarter and Clear all's search and hold steps
  # is one of these exact lines (trimmed), each once. Comment lines don't count.
  mention_names='forgetMissingAlbumSearch|searchMissingAlbumsNow|runMissingAlbumSchedule|missingAlbumsSceneChanged|askAndRecord|askLidarrForMissingAlbums|lidarrRestarter|searchFor|clearAllSearch|clearAllRemove'
  mention_pins=(
    "$missingfile|private func askLidarrForMissingAlbums() async -> MissingAlbumSchedule.Answer {"
    "$missingfile|private func askAndRecord(now: Date) async -> MissingAlbumSchedule.Answer {"
    "$missingfile|let answer = await askLidarrForMissingAlbums()"
    "$missingfile|func searchMissingAlbumsNow(now: Date = Date()) async {"
    "$missingfile|missingAlbums.searchAnswer = await askAndRecord(now: now)"
    "$missingfile|func missingAlbumsSceneChanged(active: Bool) {"
    "$missingfile|Task { await runMissingAlbumSchedule() }"
    "$missingfile|func runMissingAlbumSchedule(now: Date = Date()) async {"
    "$missingfile|_ = await askAndRecord(now: now)"
    "$missingfile|LidarrWriteGate.forgetMissingAlbumSearch(scope: scope, in: gateDefaults)   // fix round 1 M3"
    "$missingfile|var lidarrRestarter: LidarrDownloadRestarter? {"
    "$missingfile|let restarter = lidarrRestarter else { return nil }"
    "$missingfile|guard missingAlbumsUsable, !missingAlbums.clearing, let restarter = lidarrRestarter else { return }"
    "App/AppModel+DownloadActivity.swift|missingAlbumsSceneChanged(active: phase == .active)   // Round 27 R (D291): the missing-album schedule"
    "$view|private func restarter(_ model: AppModel) -> LidarrDownloadRestarter? { model.lidarrRestarter }"
    "App/Screens/Settings/MissingAlbumsSection.swift|Button(MissingAlbumsCopy.confirmButton) { Task { await model.searchMissingAlbumsNow() } }"
    "$gate|public static func forgetMissingAlbumSearch(scope: String, in defaults: UserDefaults) {"
    "$restarter|return await searchFor(rest) ? .restarted : .removedNotSearched"
    "$restarter|if let runner, deferred { held = try await runner.clearAllRemove(item, albums: Set(albums), counted: !allowForeign) }"
    "$restarter|func searchFor(_ rest: [Int]) async -> Bool {"
    "$restarter|if await searchFor(rest) {"
    "$restarter|if await runner.clearAllSearch(request) {"
    "$restarter|func clearAllRemove(_ item: QueueItem, albums: Set<Int>, counted: Bool) async throws -> (RequestID, Int)? {"
    "$restarter|func clearAllSearch(_ id: RequestID) async -> Bool {"
  )
  mentions=$(grep -rnwE --include='*.swift' "$mention_names" "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' |
               perl -ne 'my ($f, $n, $t) = /^([^:]+):(\d+):(.*)$/ or next; $t =~ s/^\s+|\s+$//g; print "$f|$t\n"' || true)
  seen_mentions=""
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    ok=0
    for p in "${mention_pins[@]}"; do [ "$s" = "$p" ] && ok=1 && break; done
    if [ "$ok" = 0 ]; then
      echo "G1: a Missing albums or Clear all step named outside its pinned lines: ${s%%|*}" >&2; bad=1
    elif grep -qxF -- "$s" <<< "$seen_mentions"; then
      echo "G1: a pinned Missing albums or Clear all line appears twice: ${s%%|*}" >&2; bad=1
    else
      seen_mentions+="$s"$'\n'
    fi
  done <<< "$mentions"
  [ "$(grep -c . <<< "$mentions")" = "${#mention_pins[@]}" ] ||
    { echo "G1: a Missing albums or Clear all step's pinned line is missing" >&2; bad=1; }
  # Fix round 2 (SM1): a restarter's restart, Restart all or Clear all is called only from Downloads in Lidarr's screen
  # (restart, restartAll) and the model (clearAll, clearAllPlan), whatever it is called through.
  rcalls=$(ngrep '[Rr]estarter[?!]?[[:space:]]*\.[[:space:]]*(restart|restartAll|clearAll|clearAllPlan)\b' | clean_lines || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    file="${s%%:*}" rest="${s#*:}"; text="${rest#*:}"
    case "$file" in
      "$view") [[ "$text" =~ [Rr]estarter[?!]?[[:space:]]*\.[[:space:]]*(clearAll|clearAllPlan)\b ]] &&
                 { echo "G1: Clear all run from the Downloads screen: $file" >&2; bad=1; } ;;
      "$missingfile") [[ "$text" =~ [Rr]estarter[?!]?[[:space:]]*\.[[:space:]]*restart(All)?[[:space:]]*\( ]] &&
                 { echo "G1: a restart run from the model: $file" >&2; bad=1; } ;;
      *) echo "G1: a restarter's restart or Clear all called outside its screen and the model: $file" >&2; bad=1 ;;
    esac
  done <<< "$rcalls"
  # Fix round 2 (L-L1b): exactly one deliver inside the gate's MissingAlbumSearch send, after the record is saved.
  perl -ne 'BEGIN { $in = 0 } $in = 1 if /private func sendMissingAlbumSearch\(/; next unless $in;
            $save ||= $. if /missingSearchStore\.save\(t, scope: scope\) \} catch/;
            if (/\bdeliver\s*\(/) { $n += () = /\bdeliver\s*\(/g; $d = $.; $exact = /^            return try await deliver\(target, data\)$/ }
            if (/^    \}$/) { $in = 0; last }
            END { exit(($n == 1 && $exact && $save && $d > $save) ? 0 : 1) }' "$lk/WriteGate.swift" ||
    { echo "G1: $lk/WriteGate.swift: the MissingAlbumSearch send delivers other than once, after its record" >&2; bad=1; }
  # Fix round 3 (L-G2): `deliver` appears in the gate exactly as often as now (its declaration and four calls), every
  # match counted, comment lines aside: a second deliver on a line, or a new extension that delivers, is caught.
  [ "$(perl -ne 'next if m{^\s*//}; $n += () = /\bdeliver\s*\(/g; END { print $n + 0 }' "$lk/WriteGate.swift")" = 5 ] ||
    { echo "G1: $lk/WriteGate.swift: deliver is called more (or less) often than pinned" >&2; bad=1; }
  # Fix round 3 (L-SM1c): the shared restarter's cache is fileprivate (the compiler keeps it to its file).
  [ "$(grep -cxF '    @ObservationIgnored fileprivate var restarter: (gateId: ObjectIdentifier, restarter: LidarrDownloadRestarter)?' "$missingfile")" = 1 ] ||
    { echo "G1: $missingfile: the shared restarter's cache isn't fileprivate" >&2; bad=1; }
  # The shape named on exactly one line outside the gate, its body built only there, and its name spelled as a string only
  # in the gate, its own file and the artist page's "searching" list.
  ms_named=$(ngrep '\.missingAlbumSearch\b' | grep -v "^$gate:" | clean_lines || true)
  [ "$(grep -c . <<< "$ms_named")" = 1 ] && [ "${ms_named%%:*}" = "$missingfile" ] ||
    { echo "G1: .missingAlbumSearch named on more than its one send line" >&2; bad=1; }
  ms_body=$(ngrep 'MissingAlbumSearch\.Body\b|MissingAlbumSearch\.commandName' | grep -v "^$mas:" | clean_lines || true)
  [ "$(grep -c . <<< "$ms_body")" = 1 ] && [ "${ms_body%%:*}" = "$missingfile" ] ||
    { echo "G1: the MissingAlbumSearch body built outside its one send line" >&2; bad=1; }
  ms_literal=$(ngrep -i '"[^"]*missingalbumsearch[^"]*"' | clean_lines | grep -iE '"[^"]*missingalbumsearch' |
                 grep -vE "^($gate|$mas):" |
                 grep -vE '^Packages/MagpieKit/Sources/Requests/ArtistLidarr\.swift:[0-9]+:static let searchCommands: Set<String> = \["artistsearch", "missingalbumsearch", "albumsearch"\]$' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    echo "G1: the MissingAlbumSearch command spelled outside the gate: ${s%%:*}" >&2; bad=1
  done <<< "$ms_literal"
  # The gate's record: its key and its store types only in MissingAlbumSearch.swift (and the gate, which holds the store).
  for f in $(ngrep '"magpie\.lidarr\.missingSearch"|missingSearch\.|recordKeyPrefix|recordKey\(' | clean_lines |
             grep -E '^[^:]+:[0-9]+:.*("magpie\.lidarr\.missingSearch"|"magpie\.lidarr\.missingSearch\.|recordKeyPrefix|recordKey\()' | cut -d: -f1 | sort -u || true); do
    [ "$f" = "$mas" ] || { echo "G1: the missing-album search record's key spelled outside its file: $f" >&2; bad=1; }
  done
  for f in $(ngrep '\b(MissingAlbumSearchStore|DefaultsMissingAlbumSearchStore|missingSearchStore|useMissingSearchStore)\b' | clean_lines |
             cut -d: -f1 | sort -u || true); do
    case "$f" in "$mas"|"$gate") ;; *) echo "G1: the missing-album search record's store named outside its owners: $f" >&2; bad=1 ;; esac
  done
  # Clear all: made and run only from the model, its confirmation only in the Missing albums file; and in the
  # restarter's `clearAll`, every removal is tried (the loop over the plan closes) before the first search is sent.
  for s in $(grep -rnE --include='*.swift' 'restarter\.(clearAll|clearAllPlan)\(' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | cut -d: -f1 | sort -u || true); do
    [ "$s" = "$missingfile" ] || { echo "G1: Clear all run outside the model: $s" >&2; bad=1; }
  done
  for s in $(grep -rnE --include='*.swift' 'clearAllDownloads\(' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | cut -d: -f1 | sort -u || true); do
    case "$s" in "$missingfile"|App/Screens/Settings/MissingAlbumsSection.swift) ;;
      *) echo "G1: Clear all started outside its confirmation: $s" >&2; bad=1 ;; esac
  done
  perl -e '
    my @l = <STDIN>; my ($start, $end);
    for my $i (0..$#l) { if ($l[$i] =~ /^    public func clearAll\(/) { $start = $i; last } }
    exit 1 unless defined $start;
    for my $i ($start+1..$#l) { if ($l[$i] =~ /^    \}$/) { $end = $i; last } }
    exit 1 unless defined $end;
    my @b = @l[$start..$end];
    my ($loop, $loopEnd, $remove, $firstSearch, $removes, $bad) = (undef, undef, undef, undef, 0, 0);
    # Fix round 1 L2: inside the removal loop only these calls (no helper that could search on the way).
    my %allowed = map { $_ => 1 } qw(now progress queueDetails first filter contains grabbed removeOne append compactMap
                                      outcome lostAnswer timeIntervalSince);
    for my $i (0..$#b) {
      my $t = $b[$i]; next if $t =~ m{^\s*//};
      if (!defined $loop && $t =~ /^        for target in targets \{$/) { $loop = $i; next }
      if (defined $loop && !defined $loopEnd && $t =~ /^        \}$/) { $loopEnd = $i; next }
      if (defined $loop && !defined $loopEnd) {
        (my $code = $t) =~ s/"(?:[^"\\]|\\.)*"//g;
        while ($code =~ /\b([A-Za-z_]\w*)\s*\(/g) {
          my $name = $1; next if $name =~ /^(if|guard|for|while|switch|catch|return|where|case|let|var)$/;
          $bad = 1 unless $allowed{$name};
        }
      }
      if ($t =~ /removeOne\(/) { $removes++; $remove = $i; $bad = 1 unless $t =~ /deferred: true\)/ }
      if ($t =~ /(searchFor|clearAllSearch|searchAgainNow|restartOne|restartFromDownloads|restartSearch|gate\.send)\b/) { $firstSearch //= $i }
    }
    exit 1 if $bad || $removes != 1 || !defined $loop || !defined $loopEnd || !defined $firstSearch;
    exit 1 unless $loop < $remove && $remove < $loopEnd && $loopEnd < $firstSearch;
    exit 0;' < "$restarter" ||
    { echo "G1: $restarter: Clear all searches before every removal was tried (or removes other than through removeOne)" >&2; bad=1; }
fi
if [ -z "${G1_SRC:-}" ]; then
  # Y5: track files are deleted only by Not for me (a find's files) and the MP3 rule (a kept find's recorded MP3); the
  # gate confines both (findDelete / keptLossyDelete, one rule per call).
  tf_sends=$(grep -rlE --include='*.swift' 'gate\.send\("DELETE",[[:space:]]*"trackfile' "${product[@]}" | sort -u || true)
  for f in $tf_sends; do
    case "$f" in
      Packages/MagpieKit/Sources/Requests/RequestRunner+NotForMe.swift|Packages/MagpieKit/Sources/Requests/RequestRunner+Lossless.swift) ;;
      # Round 15 C3 (D147): a library trial's Reject, confined by `ConfinedShape.trialDelete` (pinned above).
      Packages/MagpieKit/Sources/Requests/RequestRunner+Trial.swift) ;;
      # Round 18 (D152): a song's Try keeps only that song: the release's other files of a find, confined by findDelete.
      Packages/MagpieKit/Sources/Requests/RequestRunner+OnlyTheSong.swift) ;;
      # Round 22 (D172): a kept single's files, confined by `ConfinedShape.keptSingleDelete` (pinned above).
      Packages/MagpieKit/Sources/Requests/RequestRunner+KeptSingle.swift) ;;
      *) echo "G1: track file delete outside Not for me and the MP3 rule: $f" >&2; bad=1 ;;
    esac
  done
  # Y5 C5 (fix I4: per call site, not per file): every check that refuses on "kept" reads `isKeptOrKeeping` (a Keep
  # under way counts). A bare `.keptAt` is allowed only at these call sites (file|text on the line):
  #   the ledger's storage (init, decoding, the record merge), the gate's confirmed-Keep rule, the Keep's commit and
  #   clean-up, the migration's legacy lock, and the Try's carry-over of the album entry (which also carries the intent).
  kept_allow=(
    "Packages/MagpieKit/Sources/LidarrKit/Ledger.swift|self.keptAt = keptAt"
    "Packages/MagpieKit/Sources/LidarrKit/Ledger.swift|forKey: .keptAt"
    "Packages/MagpieKit/Sources/LidarrKit/Ledger.swift|e.keptAt = old.keptAt"
    "Packages/MagpieKit/Sources/LidarrKit/WriteConfinement.swift|!mine.contains { \$0.keepIntentAt != nil }"
    "Packages/MagpieKit/Sources/Requests/RequestRunner+Keep.swift|{ \$0.keptAt = at }"
    "Packages/MagpieKit/Sources/Requests/RequestRunner+Keep.swift|{ \$0.findFiles = nil }"
    "Packages/MagpieKit/Sources/Requests/RequestRunner+Reconcile.swift|let lockedArtists"
    "Packages/MagpieKit/Sources/Requests/RequestRunner+Reconcile.swift|ledger.update(artistId: artistId) { \$0.keptAt = nil }"
    "Packages/MagpieKit/Sources/Requests/RequestRunner.swift|keptAt: prior?.keptAt"
  )
  kept_hits=$(grep -rnE --include='*.swift' '\.keptAt\b' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | cut -d: -f1,2 || true)
  for hit in $kept_hits; do
    file="${hit%%:*}" line="${hit##*:}"
    text="$(sed -n "${line}p" "$file")"
    ok=0
    for entry in "${kept_allow[@]}"; do
      [ "$file" = "${entry%%|*}" ] && case "$text" in *"${entry#*|}"*) ok=1 ;; esac
    done
    if [ "$ok" = 0 ]; then
      echo "Y5 C5: a bare .keptAt at $file:$line; use isKeptOrKeeping (refusing) or isConfirmedKept (requiring)" >&2
      bad=1
    fi
  done
fi
if [ -z "${G1_SRC:-}" ]; then
  # Round 24 (owner, 2026-11-08, D242, D243): the proofs that let Magpie change an owner's artist are pinned whole, so a
  # weakening fails here: the switch, the shapes' exact forms, the body's two keys, the 50-file cap, the fresh size,
  # folder and unmonitored-album checks, the confirmation's hash. And the ledger's monitoring book (the owner's consent
  # the gate reads) is written only by MonitoringChange.swift.
  lk="Packages/MagpieKit/Sources/LidarrKit"
  owned_pins=(
    "$lk/WriteGate.swift|            guard monitoringChangesEnabled else { throw refused(target, \"changing what Lidarr monitors is off\") }"
    "$lk/WriteGate.swift|            guard case .trackFileDelete(let ids)? = confined, target.key == [\"trackfile\", \"bulk\"], let ownedIntent else {"
    "$lk/WriteGate.swift|            default: throw refused(target, \"an owned change (performOwned) is a profile, a refresh, a monitor or a search only\")"
    # R24H fix round 3: H-M1 (the current profile's types), H-L5 (that very intent), the H-L4 batch.
    "$lk/WriteConfinement+Owned.swift|        guard let current, current.targetProfileId == artist.metadataProfileId, let types = current.targetTypes else {"
    "$lk/WriteConfinement+Owned.swift|            guard !types.includes(albumType: album.albumType, secondaryTypes: album.secondaryTypes) else {"
    "$lk/WriteConfinement+Owned.swift|        guard open.count == 1, let intent = open.first, intent.id == intentId else {"
    "$lk/WriteGate.swift|            guard intent.kind == .monitoringChange, (1...WriteConfinement.maxCleanupFiles).contains(batch.count),"
    "$lk/WriteConfinement.swift|        if let owned = await ownedCheck(write, lidarr: lidarr) { return owned }"
    "$lk/WriteConfinement+Owned.swift|    public static let maxCleanupFiles = 50"
    "$lk/WriteConfinement+Owned.swift|        guard Set(body.keys.map { \$0.lowercased() }) == [\"artistids\", \"metadataprofileid\"], body.count == 2,"
    "$lk/WriteConfinement+Owned.swift|        guard !ids.isEmpty, ids.count <= WriteConfinement.maxCleanupFiles, Set(ids).count == ids.count else {"
    "$lk/WriteConfinement+Owned.swift|        guard intent.matchesConfirmation else { throw Failure.refused(\"the clean-up isn't what the owner confirmed\") }"
    "$lk/WriteConfinement+Owned.swift|        guard ids.allSatisfy({ named[\$0] != nil && !excluded.contains(\$0) }) else {"
    "$lk/WriteConfinement+Owned.swift|            guard let size = file.size, size == recorded.size else { throw Failure.refused(\"the file changed\") }"
    "$lk/WriteConfinement+Owned.swift|            guard mainGuard.isInside(file.path), inside.isInside(file.path) else {"
    "$lk/WriteConfinement+Owned.swift|            guard let album = albums.first(where: { \$0.id == recorded.albumId }), !album.monitored else {"
    "$lk/WriteConfinement+Owned.swift|        guard !Self.hasLiveTry(artistId, in: entries) else { throw Failure.refused(\"a Try of Magpie's is under way for the artist\") }"
    "$lk/WriteConfinement+Owned.swift|                  let types = intent.targetTypes, name == types.profileName else {"
    "$lk/WriteConfinement+Owned.swift|        guard let rootFolder = artist.rootFolderPath, Self.sameBytes(rootFolder, main),"
    # R24H fix round 1 M1: Revert's guards, the unmonitor type and Magpie-request guards, the monitor-true guards, the
    # clean-up's last check; I2's kept-or-confirmed rule; I5's Try guards.
    "$lk/WriteConfinement+Owned.swift|            guard profile == intent.previousProfileId, profiles.contains(where: { \$0.id == profile }),"
    "$lk/WriteConfinement+Owned.swift|                  book.intents.contains(where: { \$0.kind == .monitoringChange && \$0.artistId == artistId && !\$0.isOpen"
    "$lk/WriteConfinement+Owned.swift|                  ReleaseTypes.isMagpieMetadataProfile(current) else {"
    "$lk/WriteConfinement+Owned.swift|            guard !ids.contains(where: { id in entries.contains { \$0.albumId == id && \$0.isOpen && !\$0.isConfirmedKept } }) else {"
    "$lk/WriteConfinement+Owned.swift|                albums.first { \$0.id == id }.map { !types.includes(albumType: \$0.albumType, secondaryTypes: \$0.secondaryTypes) } == true"
    "$lk/WriteConfinement+Owned.swift|        guard let types = intent.targetTypes, Set(ids).isSubset(of: intent.monitorAlbumIds),"
    "$lk/WriteConfinement+Owned.swift|              Set(ids).isDisjoint(with: intent.beforeAlbumIds) else {"
    "$lk/WriteConfinement+Owned.swift|                  types.includes(albumType: album.albumType, secondaryTypes: album.secondaryTypes) else {"
    "$lk/WriteConfinement+Owned.swift|            if search, !album.monitored { throw Failure.refused(\"a search only for an album just monitored\") }"
    "$lk/WriteConfinement+Owned.swift|        return book.intents.contains { \$0.id == id && \$0.isOpen && \$0.kind == .unmatchedCleanup && \$0.artistId == artistId }"
    "$lk/WriteConfinement+Owned.swift|            && !OwnedProof.hasLiveTry(artistId, in: entries)"
    "$lk/WriteConfinement+Owned.swift|        if book.kept(artistId: artistId)?.files.contains(file) == true { return true }"
    "$lk/WriteConfinement+Owned.swift|            change.kind == .monitoringChange && change.artistId == artistId && change.step == .done && !change.keepFiles"
    "$lk/WriteConfinement+Owned.swift|                && change.files.contains(file) && change.unmonitorAlbumIds.contains(file.albumId)"
    "$lk/WriteConfinement+Owned.swift|            guard Self.keptOrConfirmed(recorded, artistId: artistId, in: book) else {"
    "$lk/WriteConfinement+Owned.swift|        guard !Self.hasLiveTry(artistId, in: entries) else { throw Failure.refused(\"a Try of Magpie's is under way for the artist\") }"
    "$lk/WriteConfinement+Owned.swift|                guard !OwnedProof.hasLiveTry(artistId, in: entries) else { throw OwnedProof.Failure.refused(\"a Try of Magpie's is under way for the artist\") }"
    "$lk/Ledger.swift|    nonisolated var monitoringURL: URL? { fileURL.map(Self.monitoringURL(beside:)) }"
  )
  for pin in "${owned_pins[@]}"; do
    file="${pin%%|*}" want="${pin#*|}"
    grep -qxF -- "$want" "$file" || { echo "G1: $file: a Round 24 owned-artist proof changed or is gone: ${want#"${want%%[![:space:]]*}"}" >&2; bad=1; }
  done
  # R24H fix round 1 I6: any mention (a trailing closure, a spaced call), the book's file, URL or types made anywhere
  # else; comment lines don't count.
  # Fix round 2 S1: also the book's key, its type as a value (`MonitoringBook.self`) or a declared type.
  book_hits=$(ngrep '\b(saveIntent|updateMonitoring|setKept|monitoringURL|monitoringBookKey)\b|\b(MonitoringBook|MonitoringIntent)[[:space:]]*\(|-monitoring\.json|MonitoringBook\.self|:[[:space:]]*MonitoringBook\b|\.monitoringBook\b|monitoring"|"-monitoring|\bforgetMonitoring\b' \
                | clean_lines | grep -E '^[^:]+:[0-9]+:.*(\b(saveIntent|updateMonitoring|setKept|monitoringURL|monitoringBookKey)\b|\b(MonitoringBook|MonitoringIntent)[[:space:]]*\(|-monitoring\.json|MonitoringBook\.self|:[[:space:]]*MonitoringBook\b|\.monitoringBook\b|monitoring"|"-monitoring)' \
                | cut -d: -f1 | sort -u || true)
  # Fix round 3 H-M2: the ledger's file is named only where the ledger is made.
  for f in $(ngrep 'Ledger[[:space:]]*\.[[:space:]]*defaultURL\b' | clean_lines | grep -E 'Ledger[[:space:]]*\.[[:space:]]*defaultURL' | cut -d: -f1 | sort -u || true); do
    case "$f" in
      "$lk/Ledger.swift"|App/AppModel+Requests.swift) ;;
      *) echo "G1: the ledger's file named outside its owners: $f" >&2; bad=1 ;;
    esac
  done
  for f in $book_hits; do
    case "$f" in
      "$lk/Ledger.swift"|Packages/MagpieKit/Sources/Requests/MonitoringChange.swift|"$lk/WriteGate.swift"|"$lk/WriteConfinement+Owned.swift"|"$lk/MonitoringIntent.swift") ;;
      *) echo "G1: the ledger's monitoring book written outside MonitoringChange.swift: $f" >&2; bad=1 ;;
    esac
  done
fi
if [ -z "${G1_SRC:-}" ]; then
  # Round 12 Y6 (D56), round 13 (D70), round 14 A1 (D81): Aurral. The client allows exactly the calls below, each its
  # own `case N where` line (37 routes: the round-12/13 seven, round 14's 2.13 reads and four writes, the image proxy's
  # two, round 15's four chart flow and round 16's four recipe flow writes, and round 24 B's approve and deny; round 29
  # A, D354: and Aurral 3's nine spellings, 46 in all), and nothing in the product names Aurral's dangerous routes.
  aurral="Packages/MagpieKit/Sources/AurralKit/AurralClient.swift"
  aurral_discover="Packages/MagpieKit/Sources/AurralKit/AurralClient+Discover.swift"
  aurral_manage="Packages/MagpieKit/Sources/AurralKit/AurralClient+Manage.swift"
  preview_resolver="Packages/MagpieKit/Sources/AurralKit/PreviewResolver.swift"
  open_transport="Packages/MagpieKit/Sources/AurralKit/AurralOpenTransport.swift"
  for want in 'case 1 where rest[0] == "health": .health' \
              'case 2 where rest == ["playlists", "status"]: .playlistsStatus' \
              'case 2 where rest == ["playlists", "jobs"]: .playlistsJobs' \
              'case 3 where rest[0] == "library" && rest[1] == "lookup" && MBID(String(rest[2])) != nil' \
              'case 3 where rest[0] == "playlists" && rest[1] == "start" && isPlainId(rest[2]): .startFlow' \
              'case .health, .playlistsStatus, .playlistsJobs, .libraryLookup: "GET"' \
              'case .startFlow: Self.startMethod' \
              'case 2 where rest == ["auth", "login"]: .login' \
              'case 2 where rest == ["auth", "logout"]: .logout' \
              'case .login, .logout: Self.sessionMethod' \
              'static let sessionMethod = "POST"' \
              'case .health, .login, .deezerPreview, .imageProxyFile: false' \
              'case 2 where rest == ["health", "bootstrap"]: .bootstrap' \
              'case 2 where rest == ["auth", "me"]: .authMe' \
              'case 1 where rest[0] == "discover": .recommendations' \
              'case 2 where rest == ["discover", "trending"]: .trending' \
              'case 4 where rest[0] == "discover" && rest[1] == "trending" && rest[2] == "genres" && isDigits(rest[3], max: 6): .trendingGenre' \
              'case 2 where rest == ["discover", "editorial"]: .editorialShelf' \
              'case 3 where rest == ["discover", "editorial", "links"]: .editorialLinks' \
              'case 3 where rest[0] == "discover" && rest[1] == "editorial" && isDigits(rest[2], max: 20): .editorialPlaylist' \
              'case 4 where rest[0] == "discover" && rest[1] == "editorial" && isDigits(rest[2], max: 20) && rest[3] == "library": .editorialAdd' \
              'case 2 where rest == ["discover", "feedback"]: .discoverFeedback' \
              'case 3 where rest[0] == "artists" && isMBID(rest[1]) && rest[2] == "preview": .artistPreview' \
              'case 4 where rest[0] == "artists" && rest[1] == "release-group" && isMBID(rest[2]) && rest[3] == "tracks": .releaseGroupTracks' \
              'case 1 where rest[0] == "search": .search' \
              'case 2 where rest == ["search", "unified"]: .searchUnified' \
              'case 3 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]): .playlistJobsById' \
              'case 4 where rest[0] == "playlists" && rest[1] == "flows" && isPlainId(rest[2]) && rest[3] == "download": .flowDownload' \
              'case 6 where rest[0] == "playlists" && rest[1] == "shared-playlists" && isPlainId(rest[2]) && rest[3] == "tracks"' \
              'case 3 where rest[0] == "deezer" && rest[1] == "preview" && isPreviewFile(rest[2]): .deezerPreview' \
              'case 1 where rest[0] == "image-proxy": .imageProxy' \
              'case 2 where rest[0] == "image-proxy" && isImageProxyKey(rest[1]): .imageProxyFile' \
              'case 2 where rest == ["playlists", "shared-playlists"]: .chartFlowCreate' \
              'case 4 where rest[0] == "playlists" && rest[1] == "shared-playlists" && isPlainId(rest[2]) && rest[3] == "tracks": .chartFlowAppend' \
              'case 4 where rest[0] == "playlists" && rest[1] == "shared-playlists" && isPlainId(rest[2]) && rest[3] == "track-removals": .chartFlowRemoveSongs' \
              'case 3 where rest[0] == "playlists" && rest[1] == "shared-playlists" && isPlainId(rest[2]) && method == chartFlowDeleteMethod: .chartFlowDelete' \
              'static let chartFlowCreateMethod = "POST"' \
              'static let chartFlowAppendMethod = "POST"' \
              'static let chartFlowRemoveSongsMethod = "POST"' \
              'static let chartFlowDeleteMethod = "DELETE"' \
              'case 2 where rest == ["playlists", "flows"]: .recipeFlowCreate' \
              'case 4 where rest[0] == "playlists" && rest[1] == "flows" && isPlainId(rest[2]) && rest[3] == "enabled": .recipeFlowTurnOn' \
              'case 3 where rest[0] == "playlists" && rest[1] == "flows" && isPlainId(rest[2]) && method == recipeFlowUpdateMethod: .recipeFlowUpdate' \
              'case 3 where rest[0] == "playlists" && rest[1] == "flows" && isPlainId(rest[2]) && method == recipeFlowDeleteMethod: .recipeFlowDelete' \
              'static let recipeFlowCreateMethod = "POST"' \
              'static let recipeFlowTurnOnMethod = "PUT"' \
              'static let recipeFlowUpdateMethod = "PUT"' \
              'static let recipeFlowDeleteMethod = "DELETE"' \
              'case 4 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]) && rest[3] == "approve": .jobApprove' \
              'case 4 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]) && rest[3] == "deny": .jobDeny' \
              'static let heldSongMethod = "POST"' \
              'static let imageProxyMethod = "POST"' \
              'case .editorialAdd, .discoverFeedback, .flowDownload, .trackResearch, .browseAdd, .staticTrackResearch: Self.discoverWriteMethod' \
              'static let discoverWriteMethod = "POST"' \
              'guard AurralRoute.isAllowed(method: method, path: path),' \
              'AurralRoute.isAllowed(method: method, path: path, query: query),' \
              'case 2 where rest == ["playlists", "static-playlists"]: .staticPlaylistCreate' \
              'case 4 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && rest[3] == "tracks": .staticPlaylistAppend' \
              'case 4 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && rest[3] == "track-removals": .staticPlaylistRemoveSongs' \
              'case 3 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && method == chartFlowDeleteMethod: .staticPlaylistDelete' \
              'case 6 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && rest[3] == "tracks"' \
              'case 2 where rest == ["discover", "playlists"]: .browseShelf' \
              'case 3 where rest == ["discover", "playlists", "links"]: .browseLinks' \
              'case 4 where rest[0] == "discover" && rest[1] == "playlists" && AurralSpelling.isBrowseId(provider: String(rest[2]), id: String(rest[3])): .browseDetail' \
              'case 5 where rest[0] == "discover" && rest[1] == "playlists" && rest[2] == "deezer" && isDigits(rest[3], max: 20)' \
              'AurralRoute.isAllowed(method: method, path: path, contract: contract),' \
              'contract: await session.contract, transport: transport, log: log)' \
              'token: nil, body: body, contract: .none, transport: transport, log: log)'; do
    grep -qF -- "$want" "$aurral" || { echo "G1: $aurral: the Aurral allow-list changed (missing: $want)" >&2; bad=1; }
  done
  # Round 29 A (D354): 46 routes (round 24's 37 and Aurral 3's nine spellings). Round 29 E4 (D393): and E4's seven, 53.
  # Round 40 A1 (D586): and Update now, 54.
  [ "$(grep -cE 'case [0-9] where' "$aurral")" = 54 ] || { echo "G1: $aurral: the Aurral allow-list isn't exactly 54 routes" >&2; bad=1; }
  # Round 40 A1 (owner, 2026-12-15, Q3; D586): Update now on a live chart Aurral keeps. Its case line and verb exactly;
  # sent once, from exactly its line in AurralClient+LiveCharts.swift (the path from AurralSpelling, no body, the one
  # call there); asked for outside AurralKit only from App/AppModel+LiveCharts.swift, at most once (A2's Update now).
  aurral_live="Packages/MagpieKit/Sources/AurralKit/AurralClient+LiveCharts.swift"
  live_app="App/AppModel+LiveCharts.swift"
  for want in 'case 4 where rest[0] == "playlists" && rest[1] == "static-playlists" && isPlainId(rest[2]) && rest[3] == "sync": .staticPlaylistSync' \
              'static let staticPlaylistSyncMethod = "POST"'; do
    grep -qF -- "$want" "$aurral" || { echo "G1: $aurral: the live chart sync route changed (missing: $want)" >&2; bad=1; }
  done
  sends=$(grep -rnF --include='*.swift' 'AurralRoute.staticPlaylistSyncMethod' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  { [ "$(printf '%s\n' "$sends" | grep -c .)" = 1 ] && [ "${sends%%:*}" = "$aurral_live" ]; } ||
    { echo "G1: the Aurral live chart sync isn't exactly one send in $aurral_live" >&2; bad=1; }
  for want in '_ = try await ok(method: AurralRoute.staticPlaylistSyncMethod, path: path)' \
              'guard let path = AurralSpelling.staticPlaylistSync(id: playlistId, contract: contract) else {'; do
    grep -qxF -- "            $want" "$aurral_live" || grep -qxF -- "        $want" "$aurral_live" ||
      { echo "G1: $aurral_live: the live chart sync changed (missing: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE 'await ok\(' "$aurral_live")" = 1 ] || { echo "G1: $aurral_live: not exactly the one sync call" >&2; bad=1; }
  if grep -nE 'body:|query:|"api/|"/sync' "$aurral_live" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: $aurral_live: the live chart sync carries a body or query, or spells a path itself" >&2; bad=1
  fi
  live_callers=$(grep -rnE --include='*.swift' 'syncLiveChart[[:space:]]*\(' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' |
                 grep -vF "$aurral_live:" || true)
  { [ "$(grep -cE 'syncLiveChart[[:space:]]*\(' "$aurral_live")" = 1 ] &&
    grep -qxF '    func syncLiveChart(playlistId: String) async throws {' "$aurral_live"; } ||
    { echo "G1: $aurral_live: the live chart sync is named other than by its one definition" >&2; bad=1; }
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    [ "${c%%:*}" = "$live_app" ] || { echo "G1: Aurral's live chart sync asked for outside $live_app: ${c%%:*}" >&2; bad=1; }
  done <<< "$live_callers"
  [ "$(printf '%s\n' "$live_callers" | grep -c .)" -le 1 ] || { echo "G1: Aurral's live chart sync is asked for more than once" >&2; bad=1; }
  for f in $(grep -rlwE --include='*.swift' 'staticPlaylistSync' "${product[@]}" | sort -u || true); do
    case "$f" in
      "$aurral"|"$aurral_live"|Packages/MagpieKit/Sources/AurralKit/AurralSpelling.swift) ;;
      *) grep -nwE 'staticPlaylistSync' "$f" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q . &&
           { echo "G1: Aurral's live chart sync route named outside the Aurral client: $f" >&2; bad=1; } ;;
    esac
  done
  # Round 40 A2 (owner, 2026-12-15; D588–D593): who asks for Aurral's Add flow and the chart flow song sends, counted
  # per file (outside AurralKit, comments dropped, however spelt: spaced, backticked, taken as a value). Add flow's
  # client call only in the model's one Add flow (AppModel+DiscoverPlaylists.swift), whose callers are the page's tap,
  # Make a live playlist and the migration's add (one each); the songs' append and removal only in the chart flow's
  # send and the live keep-up (one each). And in each live send, its mark is saved before it goes (M6).
  # Each name is a regex; each allowance is "file=count", looked up literally.
  for spec in 'addEditorialPlaylist[[:space:]]*\(|App/AppModel+DiscoverPlaylists.swift=1' \
              'addFlow[[:space:]]*\([[:space:]]*deezerPlaylistId|App/AppModel+DiscoverPlaylists.swift=1 App/Screens/Discover/EditorialViews.swift=1 App/AppModel+LiveCharts.swift=1 App/AppModel+LiveChartMigration.swift=1' \
              'appendChartFlowSongs|App/AppModel+ChartFlows.swift=1 App/AppModel+LiveCharts.swift=1' \
              'removeChartFlowSongs|App/AppModel+ChartFlows.swift=1 App/AppModel+LiveCharts.swift=1' \
              'syncLiveChart|App/AppModel+LiveCharts.swift=1'; do
    name="${spec%%|*}" allowed="${spec#*|}"
    for f in $(grep -rlE --include='*.swift' "$name" "${product[@]}" | grep -v '^Packages/MagpieKit/Sources/AurralKit/' || true); do
      n=$(grep -vE '^[[:space:]]*//' "$f" | grep -oE "$name" | grep -c . || true)
      want=$(tr ' ' '\n' <<< "$allowed" | awk -F= -v f="$f" '$1 == f { print $2 }')
      [ "$n" = "${want:-0}" ] || { echo "G1: ${name%%\[*} named $n times in $f (allowed ${want:-0}) (D588–D593)" >&2; bad=1; }
    done
  done
  for pair in "$live_app|private func sendLiveChart(|guard aurralFeeds.markLiveChartLooked(id, at: now) else { return .couldnt }|client.appendChartFlowSongs(playlistId: id, tracks: tracks)" \
              "App/AppModel+LiveChartMigration.swift|func runLiveChartMigrations(|case .remove(let playlistId):|_ = try await deleteAurralItem(itemId: playlistId, confirmed: item)" \
              "App/AppModel+LiveChartMigration.swift|func runLiveChartMigrations(|case .add(let deezerPlaylistId):|_ = try await addFlow(deezerPlaylistId: deezerPlaylistId)"; do
    IFS='|' read -r f fn mark send <<< "$pair"
    body=$(awk -v fn="$fn" 'index($0, fn) { on = 1 } on { print } on && /^    }$/ { exit }' "$f" 2>/dev/null || true)
    at_mark=$(grep -nF -- "$mark" <<< "$body" | head -1 | cut -d: -f1 || true)
    at_send=$(grep -nF -- "$send" <<< "$body" | head -1 | cut -d: -f1 || true)
    if [ "$f" = "App/AppModel+LiveChartMigration.swift" ]; then
      save=$(awk -v m="$mark" 'index($0, m) { on = 1; next } on && /noteLiveChartMigration\(LiveChartMigration\.mark\(entry, for: action, at: now\)\)/ { print NR; exit }' <<< "$body" || true)
      { [ -n "$at_mark" ] && [ -n "$save" ] && [ -n "$at_send" ] && [ "$save" -lt "$at_send" ]; } ||
        { echo "G1: $f: the migration's step isn't saved before its send ($send) (M6, D592)" >&2; bad=1; }
    else
      { [ -n "$at_mark" ] && [ -n "$at_send" ] && [ "$at_mark" -lt "$at_send" ]; } ||
        { echo "G1: $f: the live keep-up's mark isn't saved before its send (M6, D589)" >&2; bad=1; }
    fi
  done
  # PD10 (D454): the TV never keeps up, migrates or makes a live chart.
  if [ -d TV ] && grep -rnwE --include='*.swift' 'LiveChartKeepUpPlan|LiveChartMigration|keepLiveChartsUp|makeLive|updateLiveChart' TV | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: the TV names a live chart write (PD10, D589)" >&2; bad=1
  fi
  # Round 40 A2 fix round 1 (D594). I2: the migration runs only from the live charts' one line of runs (its definition,
  # and one call each from the status read's run and the tap's); each entry is taken fresh from the book, and its old
  # flow checked, held and let go in the one send guard, before its step is decided. I1: Make a live playlist checks the
  # status is the user's whole list before anything it sends. M1: the entries are saved before the owner's answer.
  live_mig="App/AppModel+LiveChartMigration.swift"
  for f in $(grep -rlE --include='*.swift' 'runLiveChartMigrations' "${product[@]}" | sort -u || true); do
    n=$(grep -vE '^[[:space:]]*//' "$f" | grep -oE 'runLiveChartMigrations' | grep -c . || true)
    case "$f" in "$live_app") want=2 ;; "$live_mig") want=1 ;; *) want=0 ;; esac
    [ "$n" = "$want" ] || { echo "G1: the live charts' migration is named $n times in $f (allowed $want) (D594)" >&2; bad=1; }
  done
  # Each line: file|function|the lines (exact, comments after them aside) that must come in this order in its body.
  while IFS='|' read -r f fn rest; do
    body=$(awk -v fn="$fn" 'index($0, fn) { on = 1 } on { print } on && /^    }$/ { exit }' "$f" 2>/dev/null || true)
    last=0
    while IFS= read -r want; do
      at=$(awk -v w="$want" '{ t = $0; sub(/^[[:space:]]+/, "", t) } index(t, w) == 1 { print NR; exit }' <<< "$body" || true)
      if [ -z "$at" ] || [ "$at" -le "$last" ]; then
        echo "G1: $f: $fn: missing or out of order: $want (D594)" >&2; bad=1; break
      fi
      last="$at"
    done <<< "$(tr '|' '\n' <<< "$rest")"
  done <<'PINS'
App/AppModel+LiveChartMigration.swift|func runLiveChartMigrations(|for id in |guard let entry = aurralFeeds.liveChartBook.migration[id], |guard !chartFlowsSending.contains(id) else { continue }|chartFlowsSending.insert(id)|defer { chartFlowsSending.remove(id) }|let action = LiveChartMigration.next(entry, |case .remove(let playlistId):|case .add(let deezerPlaylistId):
App/AppModel+LiveChartMigration.swift|func acceptLiveChartMigration(|guard beginLiveChartMigration(entries) else { return }|setLiveChartConsent(.accepted)
App/AppModel+LiveCharts.swift|func makeLive(|let status = try await client.status()|guard isWholeList(status) else { throw AurralError.decoding }|guard beginLiveChartMigration(|let added = try await addFlow(deezerPlaylistId: deezerId)|let flow = try await createChartFlow(
App/AppModel+LiveCharts.swift|func isWholeList(|status.userKnown && status.listsComplete && discover.bootstrap?.user != nil
PINS
  # Round 29 E4 (owner, 2026-11-23, Q10; D392, D393): getting music through Aurral 3, in Aurral only. The seven case
  # lines and the five write verbs exactly; each write sent once, from exactly its line in AurralClient+Requests.swift,
  # with exactly its body; the album and song requests asked only from AppModel+AurralRequests.swift; a song's stop and
  # try again and an album's stop sent only behind the own-request check there. Aurral's plugin list, settings,
  # read-only folders and artist add stay banned (below).
  aurral_requests="Packages/MagpieKit/Sources/AurralKit/AurralClient+Requests.swift"
  aurral_request_models="Packages/MagpieKit/Sources/AurralKit/AurralRequestModels.swift"
  e4_app="App/AppModel+AurralRequests.swift"
  for want in 'case 3 where rest == ["library", "albums", "request"]: .aurralAlbumRequest' \
              'case 3 where rest == ["library", "downloads", "track"]: .aurralTrackRequest' \
              'case 4 where rest[0] == "library" && rest[1] == "albums" && isDigits(rest[2], max: 12) && rest[3] == "status": .aurralAlbumStatus' \
              'case 1 where rest[0] == "requests": .aurralRequests' \
              'case 4 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]) && rest[3] == "cancel": .aurralJobCancel' \
              'case 4 where rest[0] == "playlists" && rest[1] == "jobs" && isPlainId(rest[2]) && rest[3] == "retry": .aurralJobRetry' \
              'case 4 where rest[0] == "library" && rest[1] == "albums" && isDigits(rest[2], max: 12) && rest[3] == "cancel": .aurralAlbumCancel' \
              'static let albumRequestMethod = "POST"' 'static let trackRequestMethod = "POST"' 'static let jobCancelMethod = "POST"' \
              'static let jobRetryMethod = "POST"' 'static let albumCancelMethod = "POST"'; do
    grep -qF -- "$want" "$aurral" || { echo "G1: $aurral: the Aurral request routes changed (missing: $want)" >&2; bad=1; }
  done
  for verb in albumRequestMethod trackRequestMethod jobCancelMethod jobRetryMethod albumCancelMethod; do
    sends=$(grep -rnF --include='*.swift' "AurralRoute.$verb" "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
    { [ "$(printf '%s\n' "$sends" | grep -c .)" = 1 ] && [ "${sends%%:*}" = "$aurral_requests" ]; } ||
      { echo "G1: the Aurral request write $verb isn't exactly one send in $aurral_requests" >&2; bad=1; }
  done
  for want in 'return try AurralAlbumAsked.decode(try await ok(method: AurralRoute.albumRequestMethod, path: "api/library/albums/request", body: body))' \
              'return try AurralSongAsked.decode(try await ok(method: AurralRoute.trackRequestMethod, path: "api/library/downloads/track", body: body))' \
              'return try AurralAlbumProgress.decode(try await ok(method: "GET", path: "api/library/albums/" + albumId + "/status"))' \
              'try AurralActivity.decodeList(try await ok(method: "GET", path: "api/requests"))' \
              'return try await Self.control { _ = try await ok(method: AurralRoute.jobCancelMethod, path: "api/playlists/jobs/" + jobId + "/cancel") }' \
              'return try await Self.control { _ = try await ok(method: AurralRoute.jobRetryMethod, path: "api/playlists/jobs/" + jobId + "/retry") }' \
              'return try await Self.control { _ = try await ok(method: AurralRoute.albumCancelMethod, path: "api/library/albums/" + albumId + "/cancel") }' \
              'guard let body = ask.body else { throw AurralError.forbidden("album request: names") }' \
              'guard let body = ask.body else { throw AurralError.forbidden("track request: names") }' \
              'guard AurralRoute.isDigits(Substring(albumId), max: 12) else { throw AurralError.forbidden("album status \(albumId.count) chars") }' \
              'guard AurralRoute.isPlainId(Substring(jobId)) else { throw AurralError.forbidden("stop \(jobId.count) chars") }' \
              'guard AurralRoute.isPlainId(Substring(jobId)) else { throw AurralError.forbidden("try again \(jobId.count) chars") }' \
              'guard AurralRoute.isDigits(Substring(albumId), max: 12) else { throw AurralError.forbidden("stop album \(albumId.count) chars") }'; do
    grep -qF -- "$want" "$aurral_requests" || { echo "G1: $aurral_requests: an Aurral request changed (missing: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE 'await ok\(' "$aurral_requests")" = 9 ] ||
    { echo "G1: $aurral_requests: not exactly the nine request calls (five writes, four reads)" >&2; bad=1; }
  # The bodies: the album request exactly {albumMbid, albumName, artistMbid, artistName}; the song request
  # {artistName, trackName} and only these five optional keys; sorted keys, names bounded.
  for want in 'return AurralAsk.json(["albumMbid": albumMbid.rawValue, "albumName": album, "artistMbid": artistMbid.rawValue,' \
              '                               "artistName": artist])' \
              'var o: [String: Any] = ["artistName": artist, "trackName": track]' \
              'if let album = albumName.flatMap(AurralAsk.name) { o["albumName"] = album }' \
              'if let artistMbid { o["artistMbid"] = artistMbid.rawValue }' \
              'if let albumMbid { o["albumMbid"] = albumMbid.rawValue }' \
              'if let trackMbid { o["trackMbid"] = trackMbid.rawValue }' \
              'if let durationMs, (1...86_400_000).contains(durationMs) { o["durationMs"] = durationMs }' \
              'try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])' \
              'static let maxNameBytes = 500' \
              'return trimmed.isEmpty || trimmed.utf8.count > maxNameBytes ? nil : trimmed'; do
    grep -qF -- "$want" "$aurral_request_models" || { echo "G1: $aurral_request_models: a request body changed (missing: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE 'o\["[A-Za-z]+"\] =' "$aurral_request_models")" = 5 ] && [ "$(grep -cF 'AurralAsk.json(' "$aurral_request_models")" = 2 ] ||
    { echo "G1: $aurral_request_models: a request body gained a key" >&2; bad=1; }
  for f in $(grep -rlE --include='*.swift' '\.(askForAlbum|askForSong|stopSong|trySongAgain|stopAlbum)\(' "${product[@]}" | sort -u || true); do
    [ "$f" = "$e4_app" ] || { echo "G1: Aurral's requests asked for outside $e4_app: $f" >&2; bad=1; }
  done
  for call in askForAlbum askForSong stopSong trySongAgain stopAlbum; do
    [ "$(grep -cE "\.$call\(" "$e4_app")" = 1 ] || { echo "G1: $e4_app: Aurral's $call isn't exactly one call" >&2; bad=1; }
  done
  e4_block() {   # the body of `<decl> {` in file $2 up to its closing brace at the same indentation
    awk -v decl="$1" 'index($0, decl) && !on { on = 1; match($0, /^ */); ind = RLENGTH; next }
                      on { match($0, /^ */); if (RLENGTH == ind && $0 ~ /^ *}$/) exit; print }' "$2"
  }
  want_stop_head='        guard canStopAurralRequest(item), let client = aurralClient, !aurralGetting.sending.contains(item.id) else { return nil }'
  want_retry_head='        guard canTryAurralRequestAgain(item), let client = aurralClient, let job = item.jobId,'
  stop_body=$(e4_block 'func stopAurralRequest(_ item: AurralActivity) async -> String? {' "$e4_app")
  retry_body=$(e4_block 'func tryAurralRequestAgain(_ item: AurralActivity) async -> String? {' "$e4_app")
  { [ "$(printf '%s\n' "$stop_body" | head -1)" = "$want_stop_head" ] && printf '%s\n' "$stop_body" | grep -qF '.stopSong(' &&
    printf '%s\n' "$stop_body" | grep -qF '.stopAlbum('; } ||
    { echo "G1: $e4_app: a stop isn't sent only behind the own-request check" >&2; bad=1; }
  { [ "$(printf '%s\n' "$retry_body" | head -1)" = "$want_retry_head" ] && printf '%s\n' "$retry_body" | grep -qF '.trySongAgain('; } ||
    { echo "G1: $e4_app: a try again isn't sent only behind the own-request check" >&2; bad=1; }
  for want in 'guard !isOffline, isAurralOnly, aurralRequestState(item) == .onTheWay, isOwnAurralRequest(item) else { return false }' \
              'guard !isOffline, isAurralOnly, !item.isAlbum, item.jobId != nil, isOwnAurralRequest(item) else { return false }'; do
    grep -qF -- "$want" "$e4_app" || { echo "G1: $e4_app: the own-request check changed (missing: $want)" >&2; bad=1; }
  done
  # The activity is named only in the request client.
  for f in $(grep -rlE --include='*.swift' '"api/requests' "${product[@]}" | sort -u || true); do
    case "$f" in
      "$aurral_requests"|Packages/MagpieKit/Sources/MagpieTestSupport/*) ;;
      *) grep -nE '"api/requests' "$f" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q . &&
           { echo "G1: Aurral's activity named outside $aurral_requests: $f" >&2; bad=1; } ;;
    esac
  done
  # Fix M1: the verb, token and query-name switches are pinned whole (each read GET, only the seven writes POST, only
  # health, login and the preview without the token, the six routes with queries and exactly their names), and the
  # trackResearch route's continuation line too.
  aurral_block() {   # the body of `<decl> {` up to its closing brace at the same indentation
    awk -v decl="$1" 'index($0, decl) && !on { on = 1; match($0, /^ */); ind = RLENGTH; next }
                      on { match($0, /^ */); if (RLENGTH == ind && $0 ~ /^ *}$/) exit; print }' "$aurral"
  }
  want_method='        switch self {
        case .health, .playlistsStatus, .playlistsJobs, .libraryLookup: "GET"
        case .startFlow: Self.startMethod
        case .login, .logout: Self.sessionMethod
        case .bootstrap, .authMe, .recommendations, .trending, .trendingGenre, .editorialShelf, .editorialLinks,
             .editorialPlaylist, .artistPreview, .releaseGroupTracks, .search, .searchUnified, .playlistJobsById,
             .deezerPreview, .imageProxyFile, .browseShelf, .browseDetail, .browseLinks: "GET"
        case .editorialAdd, .discoverFeedback, .flowDownload, .trackResearch, .browseAdd, .staticTrackResearch: Self.discoverWriteMethod
        case .imageProxy: Self.imageProxyMethod
        case .chartFlowCreate, .staticPlaylistCreate: Self.chartFlowCreateMethod
        case .chartFlowAppend, .staticPlaylistAppend: Self.chartFlowAppendMethod
        case .chartFlowRemoveSongs, .staticPlaylistRemoveSongs: Self.chartFlowRemoveSongsMethod
        case .chartFlowDelete, .staticPlaylistDelete: Self.chartFlowDeleteMethod
        case .recipeFlowCreate: Self.recipeFlowCreateMethod
        case .recipeFlowTurnOn: Self.recipeFlowTurnOnMethod
        case .recipeFlowUpdate: Self.recipeFlowUpdateMethod
        case .recipeFlowDelete: Self.recipeFlowDeleteMethod
        case .jobApprove, .jobDeny: Self.heldSongMethod
        case .aurralAlbumStatus, .aurralRequests: "GET"   // Round 29 E4 (D393)
        case .aurralAlbumRequest: Self.albumRequestMethod
        case .aurralTrackRequest: Self.trackRequestMethod
        case .aurralJobCancel: Self.jobCancelMethod
        case .aurralJobRetry: Self.jobRetryMethod
        case .aurralAlbumCancel: Self.albumCancelMethod
        case .staticPlaylistSync: Self.staticPlaylistSyncMethod   // Round 40 A1 (D586)
        }'
  want_authorised='        switch self {
        case .health, .login, .deezerPreview, .imageProxyFile: false
        default: true
        }'
  want_queries='        switch self {
        case .recommendations: ["limit", "offset"]
        case .search: ["q", "scope", "limit", "offset"]
        case .searchUnified: ["q", "mode", "limit"]
        case .editorialLinks: ["artist", "album", "albumId"]
        case .browseLinks: ["artist", "album", "albumId", "track"]
        case .artistPreview: ["artistName"]
        case .releaseGroupTracks: ["artistMbid", "artistName", "albumTitle", "deezerAlbumId"]
        case .deezerPreview: ["download"]
        default: []
        }'
  # Round 29 A (D353, D354): which contract each renamed route is spelled for, and the contract check, pinned whole.
  want_spelling='        switch self {
        case .editorialShelf, .editorialLinks, .editorialPlaylist, .editorialAdd, .trackResearch, .chartFlowCreate,
             .chartFlowAppend, .chartFlowRemoveSongs, .chartFlowDelete: .v1_213
        case .staticPlaylistCreate, .staticPlaylistAppend, .staticPlaylistRemoveSongs, .staticPlaylistDelete,
             .staticTrackResearch, .browseShelf, .browseDetail, .browseAdd, .browseLinks: .v2_3x
        case .aurralAlbumRequest, .aurralTrackRequest, .aurralAlbumStatus, .aurralRequests, .aurralJobCancel,
             .aurralJobRetry, .aurralAlbumCancel: .v2_3x   // Round 29 E4 (D393): Aurral 3 only
        case .staticPlaylistSync: .v2_3x   // Round 40 A1 (D586): Aurral 3 only
        default: nil
        }'
  want_contract_check='        guard let spelling = route(method: method, path: path)?.spelling else { return isAllowed(method: method, path: path) }
        return spelling == contract'
  [ "$(aurral_block 'var spelling: AurralContract? {')" = "$want_spelling" ] ||
    { echo "G1: $aurral: AurralRoute.spelling changed (a renamed route could go to the other contract)" >&2; bad=1; }
  [ "$(aurral_block 'static func isAllowed(method: String, path: String, contract: AurralContract) -> Bool {')" = "$want_contract_check" ] ||
    { echo "G1: $aurral: the contract guard changed (AurralRoute.isAllowed(method:path:contract:))" >&2; bad=1; }
  [ "$(grep -cF 'AurralRoute.isAllowed(method: method, path: path, contract: contract),' "$aurral")" = 1 ] ||
    { echo "G1: $aurral: the send no longer checks the contract" >&2; bad=1; }
  # Round 29 A (D353): AurralSpelling's whole body (doc comments aside): the only place the renamed paths are spelled,
  # each only for its contract, and never a community provider.
  spelling_src="Packages/MagpieKit/Sources/AurralKit/AurralSpelling.swift"
  want_spelling_body='    public static let browseProviders = ["deezer", "mix", "discovery"]

    public static func sharedPlaylists(contract: AurralContract) -> String {
        contract == .v2_3x ? "static-playlists" : "shared-playlists"
    }

    public static func playlists(contract: AurralContract) -> String {
        "api/playlists/" + sharedPlaylists(contract: contract)
    }

    public static func browseShelf(contract: AurralContract) -> String {
        contract == .v2_3x ? "api/discover/playlists" : "api/discover/editorial"
    }

    public static func browseLinks(contract: AurralContract) -> String {
        contract == .v2_3x ? "api/discover/playlists/links" : "api/discover/editorial/links"
    }

    public static func browseDetail(provider: String, id: String, contract: AurralContract) -> String? {
        guard isBrowseId(provider: provider, id: id) else { return nil }
        if contract == .v2_3x { return "api/discover/playlists/" + provider + "/" + id }
        return provider == "deezer" ? "api/discover/editorial/" + id : nil
    }

    public static func browseAdd(provider: String, id: String, contract: AurralContract) -> String? {
        guard provider == "deezer" else { return nil }
        return browseDetail(provider: provider, id: id, contract: contract).map { $0 + "/library" }
    }

    public static func staticPlaylistSync(id: String, contract: AurralContract) -> String? {
        guard contract == .v2_3x, AurralRoute.isPlainId(Substring(id)) else { return nil }
        return playlists(contract: contract) + "/" + id + "/sync"
    }

    static func isBrowseId(provider: String, id: String) -> Bool {
        guard browseProviders.contains(provider) else { return false }
        return provider == "deezer" ? AurralRoute.isDigits(Substring(id), max: 20) : AurralRoute.isPlainId(Substring(id))
    }'
  got_spelling_body=$(awk 'index($0, "public enum AurralSpelling {") && !on { on = 1; next }
                           on { if ($0 ~ /^}$/) exit; print }' "$spelling_src" | grep -vE '^[[:space:]]*///' || true)
  [ "$got_spelling_body" = "$want_spelling_body" ] ||
    { echo "G1: $spelling_src: AurralSpelling changed (the renamed paths, their contracts or the providers)" >&2; bad=1; }
  [ "$(grep -cvE '^[[:space:]]*(///|$)' "$spelling_src")" = "$(( $(printf '%s\n' "$want_spelling_body" | grep -cvE '^[[:space:]]*$') + 3 ))" ] ||
    { echo "G1: $spelling_src: code outside AurralSpelling's pinned body" >&2; bad=1; }
  # The renamed spellings appear in product code only in AurralSpelling (as literals) and in the route matcher (as
  # path segments); every send builds them through AurralSpelling.
  for f in $(grep -rlE --include='*.swift' 'static-playlists|discover/playlists' "${product[@]}" | sort -u || true); do
    case "$f" in
      "$spelling_src"|"$aurral"|Packages/MagpieKit/Sources/MagpieTestSupport/*) ;;
      *) grep -nE 'static-playlists|discover/playlists' "$f" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q . &&
           { echo "G1: an Aurral 3 spelling outside AurralSpelling: $f" >&2; bad=1; } ;;
    esac
  done
  if grep -nE 'static-playlists|discover/playlists' "$aurral" | grep -vE '^[0-9]+:[[:space:]]*(//|case [0-9] where)' | grep -q .; then
    echo "G1: $aurral: an Aurral 3 path spelled as a literal outside AurralSpelling" >&2; bad=1
  fi
  [ "$(aurral_block 'var method: String {')" = "$want_method" ] ||
    { echo "G1: $aurral: AurralRoute.method changed (each read GET; the writes only the eight POSTs, the four chart flow and four recipe flow writes, approve and deny)" >&2; bad=1; }
  [ "$(aurral_block 'var isAuthorised: Bool {')" = "$want_authorised" ] ||
    { echo "G1: $aurral: AurralRoute.isAuthorised changed" >&2; bad=1; }
  [ "$(aurral_block 'public var queryNames: [String] {')" = "$want_queries" ] ||
    { echo "G1: $aurral: AurralRoute.queryNames changed" >&2; bad=1; }
  for want in '            && isPlainId(rest[4]) && rest[5] == "research": .trackResearch' \
              '            && isPlainId(rest[4]) && rest[5] == "research": .staticTrackResearch' \
              '            && rest[4] == "library": .browseAdd' \
              'return Set(names).count == names.count && names.allSatisfy(route.queryNames.contains)' \
              'static let startMethod = "POST"'; do
    grep -qF -- "$want" "$aurral" || { echo "G1: $aurral: the Aurral allow-list changed (missing: $want)" >&2; bad=1; }
  done
  # Round 14 A1 (D82): the four discover writes are sent only from these four exact lines (each path a literal, no
  # body but the feedback's), and Not for me's action is exactly block_artist.
  writes=$(grep -rnF --include='*.swift' 'AurralRoute.discoverWriteMethod' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  [ "$(printf '%s\n' "$writes" | grep -c .)" = 4 ] || { echo "G1: Aurral's discover writes aren't exactly four sends" >&2; bad=1; }
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    [ "${w%%:*}" = "$aurral_discover" ] || { echo "G1: an Aurral discover write outside $aurral_discover: ${w%%:*}" >&2; bad=1; }
  done <<< "$writes"
  # Round 29 A (D353): Add flow's and Retry's paths come from AurralSpelling (a Deezer id, or plain ids, checked first).
  for want in 'return try AurralEditorialAddResult.decode(try await ok(method: AurralRoute.discoverWriteMethod, path: path))' \
              'let path = AurralSpelling.browseAdd(provider: "deezer", id: id, contract: contract) else {' \
              '_ = try await ok(method: AurralRoute.discoverWriteMethod, path: "api/discover/feedback", body: body)' \
              'try await ok(method: AurralRoute.discoverWriteMethod, path: "api/playlists/flows/" + flowId + "/download"))' \
              'path: AurralSpelling.playlists(contract: contract) + "/" + playlistId + "/tracks/" + jobId + "/research"))' \
              'var o: [String: Any] = ["action": "block_artist", "artistName": name, "sourceContext": "recommended",'; do
    grep -qF -- "$want" "$aurral_discover" || { echo "G1: $aurral_discover: an Aurral write changed (missing: $want)" >&2; bad=1; }
  done
  # Round 22 R22A (D186): Download songs is asked for from exactly two places: the owner's tap
  # (AppModel+DiscoverPlaylists.swift) and a new flow's songs starting by themselves (AppModel+AurralAutoDownload.swift),
  # one call each.
  dl_callers=$(grep -rnF --include='*.swift' '.downloadFlow(' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  [ "$(printf '%s\n' "$dl_callers" | grep -c .)" = 2 ] || { echo "G1: Aurral's Download songs isn't asked for from exactly two calls" >&2; bad=1; }
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    case "${c%%:*}" in
      App/AppModel+DiscoverPlaylists.swift|App/AppModel+AurralAutoDownload.swift) ;;
      *) echo "G1: Aurral's Download songs asked for outside its two callers: ${c%%:*}" >&2; bad=1 ;;
    esac
  done <<< "$dl_callers"
  # Round 23 R23F (D200): Retry a song (the research route) is asked for from exactly three places: a synced playlist's
  # per-song Retry (AppModel+DiscoverPlaylists.swift), "Search again for missing songs" (AppModel+SearchAgain.swift)
  # and, round 24 C (D213), Songs still coming's Search now (AppModel+AurralDownloads.swift), one call each, all on the
  # owner's tap.
  rs_callers=$(grep -rnF --include='*.swift' 'client.retrySong(' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  [ "$(printf '%s\n' "$rs_callers" | grep -c .)" = 3 ] || { echo "G1: Aurral's Retry a song isn't asked for from exactly three calls" >&2; bad=1; }
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    case "${c%%:*}" in
      App/AppModel+DiscoverPlaylists.swift|App/AppModel+SearchAgain.swift|App/AppModel+AurralDownloads.swift) ;;
      *) echo "G1: Aurral's Retry a song asked for outside its three callers: ${c%%:*}" >&2; bad=1 ;;
    esac
  done <<< "$rs_callers"
  # Round 24 C fix round 1 (M6): `retrySong` named exactly so often in each file, whatever the spelling (spaced,
  # backticked, taken as a function): one client call each in Search again and Songs still coming, the model's Retry
  # (its definition and its one client call) and that method's one caller; nowhere else outside the client.
  for f in $(grep -rlwE --include='*.swift' 'retrySong' "${product[@]}" || true); do
    n=$(grep -owE 'retrySong' "$f" | grep -c . || true)
    case "$f" in
      Packages/MagpieKit/Sources/AurralKit/AurralClient+Discover.swift) want=$n ;;
      App/AppModel+SearchAgain.swift|App/AppModel+AurralDownloads.swift|App/Screens/Discover/EditorialViews.swift) want=1 ;;
      App/AppModel+DiscoverPlaylists.swift) want=2 ;;
      *) want=0 ;;
    esac
    [ "$n" = "$want" ] || { echo "G1: Aurral's Retry a song named $n times in $f (allowed $want)" >&2; bad=1; }
  done
  # Round 24 C fix round 1 (B-M1): Aurral 2.13 checks no ownership on approve or deny, so a held song is decided only
  # from `sendHeldDecision` (AppModel+AurralDownloads.swift), one call each, after the status and the item's songs are
  # read fresh and the item is proven the user's on that fresh read and the song still held.
  for name in approveHeldSong denyHeldSong; do
    for f in $(grep -rlwE --include='*.swift' "$name" "${product[@]}" || true); do
      n=$(grep -owE "$name" "$f" | grep -c . || true)
      case "$f" in
        Packages/MagpieKit/Sources/AurralKit/AurralClient+Manage.swift) want=$n ;;
        App/AppModel+AurralDownloads.swift) want=1 ;;
        *) want=0 ;;
      esac
      [ "$n" = "$want" ] || { echo "G1: $name named $n times in $f (allowed $want)" >&2; bad=1; }
    done
  done
  held="App/AppModel+AurralDownloads.swift"
  decide="$(awk '/private func sendHeldDecision\(/,/^    }$/' "$held" || true)"
  last=0
  for want in 'let client = try manageClient(action, row)' 'let fresh = try await client.status()' \
              'let jobs = try await client.playlistJobs(row.item.id) ?? []' \
              'let freshItem = (fresh.flows + fresh.sharedPlaylists).first { $0.id == row.item.id }' \
              'guard let user = discover.bootstrap?.user, let freshItem, freshItem.belongs(to: user) else { throw AurralError.notPermitted }' \
              'guard jobs.contains(where: { $0.id == row.job.id && $0.status?.lowercased() == "blocked" }) else {' \
              'try await client.approveHeldSong(row.job.id)' 'try await client.denyHeldSong(row.job.id)'; do
    at=$(grep -nF -- "$want" <<< "$decide" | head -1 | cut -d: -f1 || true)
    if [ -z "$at" ]; then echo "G1: $held: sendHeldDecision no longer has: $want" >&2; bad=1
    elif [ "$at" -le "$last" ]; then echo "G1: $held: sendHeldDecision out of order at: $want" >&2; bad=1
    else last=$at; fi
  done
  # Round 15 C2 (D131, fix round): the four chart flow writes are sent only from these exact lines in ChartFlows.swift
  # (each path a literal plus a plain id; the create's and append's bodies are built by chartFlowBody only, the
  # removal's is exactly {jobIds}). No PUT to a shared playlist (it left removed songs' files behind).
  chart_flows="Packages/MagpieKit/Sources/AurralKit/ChartFlows.swift"
  for verb in chartFlowCreateMethod chartFlowAppendMethod chartFlowRemoveSongsMethod; do
    sends=$(grep -rnF --include='*.swift' "AurralRoute.$verb" "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
    { [ "$(printf '%s\n' "$sends" | grep -c .)" = 1 ] && [ "${sends%%:*}" = "$chart_flows" ]; } ||
      { echo "G1: the Aurral chart flow write $verb isn't exactly one send in $chart_flows" >&2; bad=1; }
  done
  # Round 29 A (D353): each path is AurralSpelling's shared (2.13) or static (3.x) playlists plus a plain id.
  for want in 'try await ok(method: AurralRoute.chartFlowCreateMethod, path: AurralSpelling.playlists(contract: contract), body: body))' \
              'return try AurralQueued.decode(try await ok(method: AurralRoute.chartFlowAppendMethod,' \
              'path: AurralSpelling.playlists(contract: contract) + "/" + playlistId + "/tracks", body: body))' \
              'data = try await ok(method: AurralRoute.chartFlowRemoveSongsMethod,' \
              'path: AurralSpelling.playlists(contract: contract) + "/" + playlistId + "/track-removals", body: body)' \
              'let body = try? JSONSerialization.data(withJSONObject: ["jobIds": jobIds], options: [.sortedKeys]) else {' \
              'jobIds.allSatisfy({ AurralRoute.isPlainId(Substring($0)) }),' \
              '_ = try await deleteSharedPlaylist(playlistId)   // round 24 B (D208): the one send, in AurralClient+Manage.swift' \
              'guard AurralRoute.isPlainId(Substring(playlistId)), Self.validChartFlowSongs(tracks),' \
              'guard AurralRoute.isPlainId(Substring(playlistId)) else { throw AurralError.forbidden("chart flow \(playlistId.count) chars") }' \
              'var o: [String: Any] = ["tracks": tracks.map(\.json)]'; do
    grep -qF -- "$want" "$chart_flows" || { echo "G1: $chart_flows: a chart flow write changed (missing: $want)" >&2; bad=1; }
  done
  # Round 16: the four recipe flow writes are sent only from these exact lines in RecipeFlows.swift (each path a
  # literal plus a plain id); the turn-on body is exactly {enabled: true} (never off).
  recipe_flows="Packages/MagpieKit/Sources/AurralKit/RecipeFlows.swift"
  for verb in recipeFlowCreateMethod recipeFlowTurnOnMethod recipeFlowUpdateMethod; do
    sends=$(grep -rnF --include='*.swift' "AurralRoute.$verb" "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
    { [ "$(printf '%s\n' "$sends" | grep -c .)" = 1 ] && [ "${sends%%:*}" = "$recipe_flows" ]; } ||
      { echo "G1: the Aurral recipe flow write $verb isn't exactly one send in $recipe_flows" >&2; bad=1; }
  done
  for want in 'let data = try await ok(method: AurralRoute.recipeFlowCreateMethod, path: "api/playlists/flows", body: body)' \
              '_ = try await ok(method: AurralRoute.recipeFlowTurnOnMethod, path: "api/playlists/flows/" + flowId + "/enabled", body: body)' \
              'let body = Self.recipeFlowBody(["enabled": true]) else { throw AurralError.forbidden("turn on \(flowId.count) chars") }' \
              '_ = try await ok(method: AurralRoute.recipeFlowUpdateMethod, path: "api/playlists/flows/" + flowId, body: body)' \
              '_ = try await deleteFlow(flowId)   // round 24 B (D208): the one send, in AurralClient+Manage.swift'; do
    grep -qF -- "$want" "$recipe_flows" || { echo "G1: $recipe_flows: a recipe flow write changed (missing: $want)" >&2; bad=1; }
  done
  if grep -nE '"enabled": *false|enabled: *false' "$recipe_flows" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: $recipe_flows: a flow is turned off" >&2; bad=1
  fi
  # Round 24 B (D207–D209): the two deletes (any own flow or shared playlist) and a held song's approve and deny are
  # sent only from these exact lines in AurralClient+Manage.swift (each path a literal plus a plain id, checked first;
  # no body, no query). Aurral's retry, cancel, manual search and research-missing are never named.
  for verb in recipeFlowDeleteMethod chartFlowDeleteMethod; do
    sends=$(grep -rnF --include='*.swift' "AurralRoute.$verb" "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
    { [ "$(printf '%s\n' "$sends" | grep -c .)" = 1 ] && [ "${sends%%:*}" = "$aurral_manage" ]; } ||
      { echo "G1: the Aurral delete $verb isn't exactly one send in $aurral_manage" >&2; bad=1; }
  done
  sends=$(grep -rnF --include='*.swift' 'AurralRoute.heldSongMethod' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  [ "$(printf '%s\n' "$sends" | grep -c .)" = 2 ] || { echo "G1: Aurral's held-song decisions aren't exactly two sends" >&2; bad=1; }
  while IFS= read -r w; do
    [ -n "$w" ] || continue
    [ "${w%%:*}" = "$aurral_manage" ] || { echo "G1: an Aurral held-song decision outside $aurral_manage: ${w%%:*}" >&2; bad=1; }
  done <<< "$sends"
  for want in 'guard AurralRoute.isPlainId(Substring(flowId)) else { throw AurralError.forbidden("delete flow \(flowId.count) chars") }' \
              'let data = try await ok(method: AurralRoute.recipeFlowDeleteMethod, path: "api/playlists/flows/" + flowId)' \
              'guard AurralRoute.isPlainId(Substring(playlistId)) else {' \
              'let data = try await ok(method: AurralRoute.chartFlowDeleteMethod, path: AurralSpelling.playlists(contract: contract) + "/" + playlistId)' \
              'guard AurralRoute.isPlainId(Substring(jobId)) else { throw AurralError.forbidden("approve \(jobId.count) chars") }' \
              '_ = try await ok(method: AurralRoute.heldSongMethod, path: "api/playlists/jobs/" + jobId + "/approve")' \
              'guard AurralRoute.isPlainId(Substring(jobId)) else { throw AurralError.forbidden("deny \(jobId.count) chars") }' \
              '_ = try await ok(method: AurralRoute.heldSongMethod, path: "api/playlists/jobs/" + jobId + "/deny")'; do
    grep -qF -- "$want" "$aurral_manage" || { echo "G1: $aurral_manage: an Aurral manage write changed (missing: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE 'try await ok\(' "$aurral_manage")" = 4 ] || { echo "G1: $aurral_manage: not exactly the four manage sends" >&2; bad=1; }
  if grep -nE 'body:' "$aurral_manage" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: $aurral_manage: a manage write carries a body" >&2; bad=1
  fi
  # Round 29 E4 (D393): a song's stop and try again and an album's stop only on their three pinned lines in AurralClient+Requests.swift.
  if grep -rnE --include='*.swift' 'jobs/[^"]*"[^"]*"/(retry|cancel)|"/(retry|cancel)"|manual-search|research-missing' "${product[@]}" |
       grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -v '^Packages/MagpieKit/Sources/MagpieTestSupport/' |
       grep -vxF -e "$aurral_requests:$(grep -nF 'path: "api/playlists/jobs/" + jobId + "/cancel") }' "$aurral_requests" | head -1)" \
                  -e "$aurral_requests:$(grep -nF 'path: "api/playlists/jobs/" + jobId + "/retry") }' "$aurral_requests" | head -1)" \
                  -e "$aurral_requests:$(grep -nF 'path: "api/library/albums/" + albumId + "/cancel") }' "$aurral_requests" | head -1)" |
       grep -q .; then
    echo "G1: Aurral's retry, cancel, manual search or research-missing is named in product code" >&2; bad=1
  fi
  for f in $(grep -rlE --include='*.swift' 'api/playlists/jobs' "${product[@]}" | sort -u || true); do
    case "$f" in
      "$aurral"|"$aurral_discover"|"$aurral_manage"|"$aurral_requests"|Packages/MagpieKit/Sources/MagpieTestSupport/*) ;;
      *) grep -nE 'api/playlists/jobs' "$f" | grep -vE '^[0-9]+:[[:space:]]*(//|/\*|\*)' | grep -q . &&
           { echo "G1: an Aurral jobs route named outside the Aurral client: $f" >&2; bad=1; } ;;
    esac
  done
  # Fix round 1 M1: no route case's verb is read off the case (`AurralRoute.<case>.method`), which would get round the
  # one-send pins above (the client reads `route.method` on a route it matched, never a named case); approve's and
  # deny's cases and path tails are named only in the Aurral client and its manage file.
  if grep -rnE --include='*.swift' 'AurralRoute\.[A-Za-z]+\.method' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' |
       grep -v '^Packages/MagpieKit/Sources/MagpieTestSupport/' | grep -q .; then
    echo "G1: an Aurral route's verb is read off its case (AurralRoute.<case>.method)" >&2; bad=1
  fi
  for f in $(grep -rlE --include='*.swift' '\.jobApprove|\.jobDeny|"/approve"|"/deny"' "${product[@]}" | sort -u || true); do
    case "$f" in
      "$aurral"|"$aurral_manage"|Packages/MagpieKit/Sources/MagpieTestSupport/*) ;;
      *) grep -nE '\.jobApprove|\.jobDeny|"/approve"|"/deny"' "$f" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q . &&
           { echo "G1: a held song's approve or deny named outside the Aurral client: $f" >&2; bad=1; } ;;
    esac
  done
  # Round 14 A1 (D83), A7 (D110): the preview resolver sends no login or cookie, asks Aurral for the clip itself
  # (`?download`), follows no redirect (any 3xx refused) and takes the answer only from the configured Aurral host.
  # Its open transport (also the image proxy's pictures, D111) keeps no cookie or cache and never follows a redirect.
  for f in "$preview_resolver" "$open_transport"; do
    if grep -nE 'Authorization|Bearer|X-Api-Key|Cookie"|session\.token|currentToken' "$f" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q .; then
      echo "G1: $f: the open Aurral fetch names a login" >&2; bad=1
    fi
  done
  for want in 'request.httpShouldHandleCookies = false' 'guard AurralRoute.isAllowed(method: "GET", path: preview.path, query: AurralPreview.downloadQuery),' \
              'if let landed = response.url, !landed.isSameOrigin(as: url) { throw PreviewError.refused }' \
              'guard type.hasPrefix("audio/"), !data.isEmpty, data.count <= Self.maxBytes else { throw PreviewError.refused }' \
              'default: throw PreviewError.refused   // every 3xx included: never followed' \
              'public static func defaultTransport() -> HTTPTransport { AurralOpenTransport() }'; do
    grep -qF -- "$want" "$preview_resolver" || { echo "G1: $preview_resolver: the preview's safety changed (missing: $want)" >&2; bad=1; }
  done
  for want in 'config.httpCookieStorage = nil' 'config.urlCache = nil' 'config.httpCookieAcceptPolicy = .never' \
              'newRequest request: URLRequest) async -> URLRequest? { nil }' \
              'static let session = URLSession(configuration: sessionConfiguration(), delegate: NoRedirects.shared, delegateQueue: nil)'; do
    grep -qF -- "$want" "$open_transport" || { echo "G1: $open_transport: the open transport's safety changed (missing: $want)" >&2; bad=1; }
  done
  [ "$(grep -cF 'newRequest request: URLRequest) async -> URLRequest? { nil }' "$open_transport")" = 2 ] ||
    { echo "G1: $open_transport: a redirect may be followed" >&2; bad=1; }
  grep -qF 'public static let downloadQuery = [URLQueryItem(name: "download", value: nil)]' Packages/MagpieKit/Sources/AurralKit/AurralPreview.swift ||
    { echo "G1: AurralPreview: the preview is no longer asked with ?download" >&2; bad=1; }
  # Round 14 A7 (D111): the image proxy's one POST, from this exact line, with exactly `{"src": <url>}`, only for a
  # link an Aurral answer named this session; its pictures are fetched from the Aurral host only, through the open
  # transport, without the token.
  image_proxy="Packages/MagpieKit/Sources/AurralKit/AurralImageProxy.swift"
  proxies=$(grep -rnF --include='*.swift' 'AurralRoute.imageProxyMethod' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  [ "$(printf '%s\n' "$proxies" | grep -c .)" = 1 ] && [ "${proxies%%:*}" = "$image_proxy" ] ||
    { echo "G1: the Aurral image proxy isn't exactly one send in $image_proxy" >&2; bad=1; }
  for want in 'let data = try await ok(method: AurralRoute.imageProxyMethod, path: "api/image-proxy", body: body)' \
              'let body = try JSONSerialization.data(withJSONObject: ["src": image.raw], options: [.withoutEscapingSlashes])' \
              'guard AurralImageProxy.isLink(image.raw), await session.knowsImageSource(image.raw) else {' \
              'if let landed = response.url, !landed.isSameOrigin(as: url) { throw AurralError.forbidden("image-proxy: moved") }' \
              'request.httpShouldHandleCookies = false' \
              'public init(base: URL, directory: URL?, openTransport: HTTPTransport) {   // Round 28 O1 fix round 2 (SN2): no default; the app passes its gated transport' \
              'public static let maxConcurrent = 4'; do
    grep -qF -- "$want" "$image_proxy" || { echo "G1: $image_proxy: the image proxy's safety changed (missing: $want)" >&2; bad=1; }
  done
  if grep -nE 'Authorization|Bearer|currentToken' "$image_proxy" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: $image_proxy: the picture fetch names a login" >&2; bad=1
  fi
  grep -qF 'if method == "GET" { await session.noteImageSources(AurralImageProxy.pictureLinks(in: data)) }' "$aurral" ||
    { echo "G1: $aurral: the picture links are no longer learnt from Aurral's reads only" >&2; bad=1; }
  # S14 L5 (D119): the parts the allow-list leans on are pinned whole too: the id validators' bodies (a looser one
  # would let an id name another route), Not for me's whole body (only Aurral's own fields), the picture fetch's own
  # allow-list check, and (S14 M1, D115) every Aurral answer read through the 8 MB cap.
  block_of() {   # the body of `<decl> {` in file $2 up to its closing brace at the same indentation
    awk -v decl="$1" 'index($0, decl) && !on { on = 1; match($0, /^ */); ind = RLENGTH; next }
                      on { match($0, /^ */); if (RLENGTH == ind && $0 ~ /^ *}$/) exit; print }' "$2"
  }
  want_image_key='        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2, parts[0].count == 64,
              parts[0].unicodeScalars.allSatisfy({ ("0"..."9").contains($0) || ("a"..."f").contains($0) }) else { return false }
        guard parts.count == 2 else { return true }
        return (1...5).contains(parts[1].count)
            && parts[1].unicodeScalars.allSatisfy { ("a"..."z").contains($0) || ("0"..."9").contains($0) }'
  want_plain_id='        !s.isEmpty && s.count <= 100 && s.unicodeScalars.allSatisfy {
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "-" || $0 == "_"
        }'
  want_digits='        !s.isEmpty && s.count <= max && s.unicodeScalars.allSatisfy { ("0"..."9").contains($0) }'
  want_preview_file='        s.hasSuffix(".mp3") && isDigits(s.dropLast(4), max: 20)'
  want_feedback='        guard let name = queryText(artist.name) else { return nil }
        var o: [String: Any] = ["action": "block_artist", "artistName": name, "sourceContext": "recommended",
                                "tagContext": Array(artist.matchedTags.prefix(8)),
                                "seedContext": Array(artist.supportingSeeds.prefix(8))]
        if let mbid = artist.mbid { o["artistId"] = mbid.rawValue }
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])'
  [ "$(block_of 'static func isImageProxyKey(_ s: Substring) -> Bool {' "$aurral")" = "$want_image_key" ] ||
    { echo "G1: $aurral: isImageProxyKey changed" >&2; bad=1; }
  [ "$(block_of 'static func isPlainId(_ s: Substring) -> Bool {' "$aurral")" = "$want_plain_id" ] ||
    { echo "G1: $aurral: isPlainId changed" >&2; bad=1; }
  [ "$(block_of 'static func isDigits(_ s: Substring, max: Int) -> Bool {' "$aurral")" = "$want_digits" ] ||
    { echo "G1: $aurral: isDigits changed" >&2; bad=1; }
  [ "$(block_of 'static func isPreviewFile(_ s: Substring) -> Bool {' "$aurral")" = "$want_preview_file" ] ||
    { echo "G1: $aurral: isPreviewFile changed" >&2; bad=1; }
  [ "$(block_of 'static func feedbackBody(_ artist: AurralRecommendedArtist) -> Data? {' "$aurral_discover")" = "$want_feedback" ] ||
    { echo "G1: $aurral_discover: Not for me's body changed" >&2; bad=1; }
  [ "$(grep -cF 'static func isMBID(_ s: Substring) -> Bool { MBID(String(s)) != nil && UUID(uuidString: String(s)) != nil }' "$aurral")" = 1 ] ||
    { echo "G1: $aurral: isMBID changed" >&2; bad=1; }
  for want in 'guard AurralRoute.isAllowed(method: "GET", path: path, query: []),' \
              'let url = ServerEndpoint(bases: [base]).url(base, path: path) else { throw AurralError.forbidden("image-proxy") }'; do
    grep -qF -- "$want" "$image_proxy" || { echo "G1: $image_proxy: the picture fetch's allow-list check changed (missing: $want)" >&2; bad=1; }
  done
  for want in 'return try await transport.send(request, maxBytes: maxResponseBytes)' \
              'public static let maxResponseBytes = 8 * 1024 * 1024'; do
    grep -qF -- "$want" "$aurral" || { echo "G1: $aurral: Aurral's answers are no longer capped (missing: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE 'transport\.send\(' "$aurral")" = 1 ] ||
    { echo "G1: $aurral: an Aurral call is sent other than through the one capped send" >&2; bad=1; }
  # Round 13 (D70): the API key is gone. No product code sends an X-Api-Key to Aurral, and only the Aurral client sends
  # its Bearer token.
  if grep -nE 'X-Api-Key|apiKey' "$aurral" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: $aurral: the Aurral client names an API key again" >&2; bad=1
  fi
  # Nobody names Aurral's settings, key, users, admin Discover, blocked-tags, add, download or track-delete routes (the
  # stub for tests aside).
  # Round 29 E4 (D393): the album and song requests and an album's status and stop, only on their pinned lines in
  # AurralClient+Requests.swift (`api/library/artists`, every other album and download route stay banned).
  e4_library_lines=$(grep -nE '"api/library/(albums/request|downloads/track|albums/)"' "$aurral_requests" |
                     grep -E 'path: "api/library/albums/request", body: body\)\)$|path: "api/library/downloads/track", body: body\)\)$|path: "api/library/albums/" \+ albumId \+ "/(status|cancel)"\)' |
                     sed "s|^|$aurral_requests:|" || true)
  [ "$(printf '%s\n' "$e4_library_lines" | grep -c .)" = 4 ] || { echo "G1: $aurral_requests: the album and song request lines changed" >&2; bad=1; }
  if grep -rnE --include='*.swift' 'api/settings|api/auth/api-key|api/auth/oidc|api/users|api/discover/refresh|api/discover/clear|blocked-tags|api/library/tracks|api/library/artists|api/library/albums|api/library/downloads|lidarr-import-list' \
       "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -v '^Packages/MagpieKit/Sources/MagpieTestSupport/' |
       grep -vxF -f <(printf '%s\n' "$e4_library_lines" | grep . || echo '#none#') | grep -q .; then
    echo "G1: a forbidden Aurral route is named in product code" >&2; bad=1
  fi
  # Round 29 A (owner, 2026-11-23, D355): Aurral 3's routes Magpie doesn't use are banned too: community playlists and
  # hub links (aurral.org, other servers), people, blends, pairing codes and device pairing, sessions, playlist
  # members, plugins and their actions, MCP, the play queue, radio, track and album requests, the user's API key and
  # the JSON library list. Any string literal naming one as a path (the stub for tests aside); in AurralKit, also as
  # a bare segment, and the members key only where the status reads it. Fix round 1 (security L1): case-insensitive
  # (Aurral's router matches `api/MCP` too), and friends added. A bare `api/requests` is not banned: Aurral 3 has none
  # Magpie avoids, and build 32's E4 will name it legitimately.
  # Round 29 E4 (D393): the album and song requests are lifted off this list (pinned above, Aurral 3 only); every
  # other album or download route, the plugin list (it answers Lidarr's key, D392) and the rest stay banned.
  aurral3_banned='community|hub-link|people|friends|blends?|pairing-codes|auth/pair|auth/sessions|members|plugins|mcp|play-queue|library/radio|users/me/api-key'
  if grep -rniE --include='*.swift' "\"[^\"]*api/[^\"]*($aurral3_banned)([/?\"]|[^\"]*\")" "${product[@]}" |
       grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -v '^Packages/MagpieKit/Sources/MagpieTestSupport/' | grep -q .; then
    echo "G1: a banned Aurral 3 route is named in product code" >&2; bad=1
  fi
  aurral_kit="Packages/MagpieKit/Sources/AurralKit"
  if grep -rniE --include='*.swift' "\"($aurral3_banned|pair|sessions|radio|api-key)\"" "$aurral_kit" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' |
       grep -vE "^$aurral_kit/AurralModels\.swift:[0-9]+:"'                flow\.memberUserIds = f\.objects\("members", cap: 100\)\.compactMap \{ \$0\.int\("id"\) \}$' |
       grep -q .; then
    echo "G1: a banned Aurral 3 route segment is named in AurralKit" >&2; bad=1
  fi
  [ "$(grep -rnF --include='*.swift' '"members"' "$aurral_kit" | grep -c .)" = 1 ] ||
    { echo "G1: AurralKit names Aurral's playlist members other than where the status reads them" >&2; bad=1; }
  if grep -rniE --include='*.swift' '"api/library\??"|"api/library/?\?' "$aurral_kit" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: Aurral's JSON library list is named in AurralKit" >&2; bad=1
  fi
  # Round 14 A4 fix round 1, A7 (owner, 2026-11-04, plan decision 11): the app never contacts Deezer or Apple itself:
  # APIs, feeds, previews and pictures all go through the Aurral server. No product code names their hosts, comments
  # included, except the one refusal list (pinned exactly below; outside art refuses them) and the stub for tests,
  # which plays Aurral handing them out.
  refused_hosts="Packages/MagpieKit/Sources/MagpieCore/RefusedMediaHosts.swift"
  if grep -rniE --include='*.swift' 'deezer\.com|dzcdn|mzstatic|apple\.com|applemarketingtools|itunes\.' \
       "${product[@]}" | grep -v '^Packages/MagpieKit/Sources/MagpieTestSupport/' | grep -v "^$refused_hosts:" | grep -q .; then
    echo "G1: a Deezer or Apple host is named in product code (only $refused_hosts may)" >&2; bad=1
  fi
  # A7 fix round 1: the refusal list is exactly Deezer's and Apple's four domains, named on this one line only, and
  # outside art refuses them (first request and every redirect).
  want_hosts='    public static let domains = ["deezer.com", "dzcdn.net", "mzstatic.com", "apple.com"]'
  host_lines=$(grep -niE 'deezer|dzcdn|mzstatic|apple\.com' "$refused_hosts" | grep -vE '^[0-9]+:[[:space:]]*///?' || true)
  { [ "$(printf '%s\n' "$host_lines" | grep -c .)" = 1 ] && [ "${host_lines#*:}" = "$want_hosts" ]; } ||
    { echo "G1: $refused_hosts: the refused Deezer/Apple host list changed" >&2; bad=1; }
  grep -qF 'return domains.contains { name == $0 || name.hasSuffix("." + $0) }' "$refused_hosts" ||
    { echo "G1: $refused_hosts: the refusal no longer covers subdomains" >&2; bad=1; }
  grep -qF 'let host = url.host()?.lowercased(), !host.isEmpty, !RefusedMediaHosts.refuses(host: host) else { return nil }' \
       Packages/MagpieKit/Sources/MagpieCore/OutsideArt.swift ||
    { echo "G1: OutsideArt.swift: outside art no longer refuses Deezer's and Apple's hosts" >&2; bad=1; }
  # Round 27 L (owner, 2026-11-14, Q1 yes; D311): Find lyrics online is the one direct call to LRCLIB. Its host is named
  # only in MagpieCore/LrcLib.swift (comments included, anywhere else in product code), on exactly one line (the https
  # `GET /api/get` URL); that file names no other URL, sends only through the one capped send, sets only the plain
  # User-Agent, turns cookies off, refuses a built URL that isn't that scheme, host and path, and keeps the 512 KB cap.
  # Round 43 I1 (D656): or the Magpie server's one route to it, `<hub>/hub/ext/lrclib/api/get` (http or https, the
  # hub's own scheme, host and port), built only by `getURL(hubBase:)`; today's route is the default. Fix round 1 (M6):
  # the builder that takes a route is internal; the public one is today's route only.
  # Known limit (L fix round 1, LM1 #6): a host spelled in pieces ("lrc" + "lib.net") in another file isn't caught by
  # a grep; review catches that (D312).
  lrclib_src="Packages/MagpieKit/Sources/MagpieCore/LrcLib.swift"
  if grep -rniE --include='*.swift' 'lrclib\.(net|org|com|io|app|dev)' "${product[@]}" | grep -v "^$lrclib_src:" | grep -q .; then
    echo "G1: LRCLIB's host is named in product code outside $lrclib_src" >&2; bad=1
  fi
  if [ -f "$lrclib_src" ]; then
    want_lrclib='    public static let getURL = URL(string: "https://lrclib.net/api/get")!'
    lrclib_lines=$(grep -niE 'lrclib\.(net|org|com|io|app|dev)' "$lrclib_src" | grep -vE '^[0-9]+:[[:space:]]*///?' || true)
    { [ "$(printf '%s\n' "$lrclib_lines" | grep -c .)" = 1 ] && [ "${lrclib_lines#*:}" = "$want_lrclib" ]; } ||
      { echo "G1: $lrclib_src: LRCLIB's one https GET /api/get URL changed or is named twice" >&2; bad=1; }
    # Counted per occurrence, not per line (two on one line are two).
    [ "$(grep -vE '^[[:space:]]*///?' "$lrclib_src" | grep -oE '[A-Za-z][A-Za-z0-9+.-]*://' | grep -c .)" = 1 ] ||
      { echo "G1: $lrclib_src: a URL other than LRCLIB's one route" >&2; bad=1; }
    # L fix round 1 (LM1): every count below reads the file without its comment lines, per occurrence, with any space
    # before a bracket. `.send` as a word (a send taken as a value counts too).
    lrclib_code=$(grep -vE '^[[:space:]]*//' "$lrclib_src")
    lcount() { printf '%s\n' "$lrclib_code" | grep -oE "$1" | grep -c . || true; }
    [ "$(lcount '\.send([^A-Za-z0-9_]|$)')" = 1 ] &&
      grep -qxF '            (data, response) = try await transport.send(request, maxBytes: Self.maxResponseBytes)' "$lrclib_src" ||
      { echo "G1: $lrclib_src: LRCLIB is sent other than through the one capped send" >&2; bad=1; }
    for want in '    public static let maxResponseBytes = 512 * 1024' \
                '    public static func userAgent(version: String) -> String { "Magpie/\(version)" }' \
                '        request.httpMethod = "GET"' \
                '        request.httpShouldHandleCookies = false' \
                '        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")' \
                '        request.setValue("en", forHTTPHeaderField: "Accept-Language")' \
                '        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")' \
                '        guard let object = JSONNesting.object(with: data) as? [String: Any] else { return nil }' \
                '        guard let url = components.url, let scheme = url.scheme, scheme == "https" || scheme == "http", scheme == getURL.scheme,' \
                '              url.host() == getURL.host(), url.port == getURL.port, url.path == getURL.path else {' \
                '        guard let scheme = hubBase.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }' \
                '        return ServerEndpoint(bases: [hubBase]).url(hubBase, path: "hub/ext/lrclib/api/get")' \
                '        self.routeURL = hubBase.map { Self.getURL(hubBase: $0) } ?? Self.getURL' \
                '                        userAgent: String, getURL: URL) -> URLRequest? {' \
                '        request(title: title, artist: artist, album: album, duration: duration, userAgent: userAgent, getURL: Self.getURL)'; do
      grep -qxF -- "$want" "$lrclib_src" || { echo "G1: $lrclib_src: LRCLIB's request rules changed (missing: $want)" >&2; bad=1; }
    done
    [ "$(lcount '(setValue|addValue|allHTTPHeaderFields|httpAdditionalHeaders|httpMethod)([^A-Za-z0-9_]|$)')" = 3 ] ||
      { echo "G1: $lrclib_src: LRCLIB's request sets another header or verb" >&2; bad=1; }
    { [ "$(lcount 'httpShouldHandleCookies')" = 1 ] && [ "$(lcount 'URLRequest[[:space:]]*\(')" = 1 ] &&
      [ "$(lcount '\.queryItems[[:space:]]*=')" = 1 ] && [ "$(lcount 'percentEncodedQuery(Items)?[[:space:]]*=[^=]')" = 1 ]; } ||
      { echo "G1: $lrclib_src: LRCLIB's request is built more than once, or its cookies or query set twice" >&2; bad=1; }
    # Only the four query names, each a literal.
    { [ "$(lcount 'URLQueryItem[[:space:]]*\(')" = 4 ] &&
      [ "$(lcount 'URLQueryItem\(name: "(track_name|artist_name|album_name|duration)"')" = 4 ]; } ||
      { echo "G1: $lrclib_src: LRCLIB's query has a name other than track_name, artist_name, album_name, duration" >&2; bad=1; }
    if printf '%s\n' "$lrclib_code" | grep -qE 'URLSession|\.url[[:space:]]*=[^=]|\.data[[:space:]]*\([[:space:]]*for|JSONSerialization'; then
      echo "G1: $lrclib_src: a session, a re-pointed request, or an unmeasured JSON parse in LRCLIB's client" >&2; bad=1
    fi
  fi
  # L fix round 1 (LL1): the app makes LRCLIB's client only with its own transport, which never follows a redirect
  # and keeps no cookie.
  # Round 28 O1 (D328): wrapped in the offline gate.
  # Fix round 2 (N2): every construction counted (`LrcLib(`, `LrcLib.init(`, several on a line): exactly one, the
  # pinned one.
  lrclib_makes=$(grep -rnE --include='*.swift' 'LrcLib(\.init)?[[:space:]]*\(' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  { [ "$(printf '%s\n' "$lrclib_makes" | grep -oE 'LrcLib(\.init)?[[:space:]]*\(' | grep -c . || true)" = 1 ] &&
    printf '%s\n' "$lrclib_makes" | grep -qF 'LrcLib(transport: GatedTransport(lrclibHubTransport, gate: offlineGate, role: .outside), userAgent:' &&
    # Round 43 I2 (D660): the transport is LRCLIB's own no-redirect one, bound to the Magpie server, made once.
    [ "$(grep -rhcE --include='*.swift' 'HubTransport\(LrcLibTransport\(\)' App | paste -sd+ - | bc)" = 1 ] &&
    grep -qxF '        let bound = HubTransport(LrcLibTransport(), credential: hub.transports.first?.credential, onSignedOut: hubSignedOutHandler)' App/Hub/AppModel+Hub.swift; } ||
    { echo "G1: LRCLIB's client made other than once, with its no-redirect transport" >&2; bad=1; }
  lrclib_transport="Packages/MagpieKit/Sources/MagpieCore/LrcLibTransport.swift"
  if [ -f "$lrclib_src" ]; then
    { [ "$(grep -cxF '                        newRequest request: URLRequest) async -> URLRequest? { nil }' "$lrclib_transport")" = 2 ] &&
      grep -qxF '    static let session = URLSession(configuration: sessionConfiguration(), delegate: NoRedirects.shared, delegateQueue: nil)' "$lrclib_transport" &&
      grep -qxF '        config.httpCookieStorage = nil' "$lrclib_transport" &&
      grep -qxF '            let task = session.dataTask(with: request)' "$lrclib_transport" &&
      ! grep -vE '^[[:space:]]*//' "$lrclib_transport" | grep -qE 'SameOriginRedirects|URLSession\.shared|lrclib\.' &&
      # Fix round 2 (N3): one session, one cookie setting, one data task, one delegate argument.
      ( for want in 'URLSession[[:space:]]*\(' 'httpCookieStorage' 'dataTask[[:space:]]*\(' 'delegate:'; do
        [ "$(grep -vE '^[[:space:]]*//' "$lrclib_transport" | grep -oE "$want" | grep -c . || true)" = 1 ] || exit 1
      done ); } ||
      { echo "G1: $lrclib_transport: LRCLIB's transport may follow a redirect or keep cookies" >&2; bad=1; }
  fi
  # Round 14 A1 (D81): `api/discover` only as one of the allowed spellings, and the flow write routes only in the
  # Aurral client (the stub for tests aside).
  discover_names=$(grep -rnoE --include='*.swift' 'api/discover[A-Za-z0-9/_.?&=-]*' "${product[@]}" |
                   grep -v '^Packages/MagpieKit/Sources/MagpieTestSupport/' || true)
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    file="${d%%:*}" rest="${d#*:}" line="${rest%%:*}" name="${rest#*:}"
    sed -n "${line}p" "$file" | grep -qE '^[[:space:]]*//' && continue
    case "$name" in
      api/discover|api/discover/trending|api/discover/trending/genres/|api/discover/editorial|api/discover/editorial/|\
      api/discover/editorial/links|api/discover/feedback) ;;
      # Round 29 A (D353): Aurral 3's browse playlists, spelled only in AurralSpelling.
      api/discover/playlists|api/discover/playlists/|api/discover/playlists/links)
        [ "$file" = "$spelling_src" ] || { echo "G1: an Aurral 3 Discover route outside AurralSpelling: $file:$line: $name" >&2; bad=1; } ;;
      *) echo "G1: an Aurral Discover route outside the allow-list: $file:$line: $name" >&2; bad=1 ;;
    esac
  done <<< "$discover_names"
  for f in $(grep -rlE --include='*.swift' 'api/playlists/flows|shared-playlists|api/deezer/preview' "${product[@]}" | sort -u || true); do
    case "$f" in
      "$aurral_discover"|"$aurral"|"$aurral_manage"|"$chart_flows"|"$recipe_flows"|"$spelling_src"|Packages/MagpieKit/Sources/AurralKit/AurralPreview.swift|Packages/MagpieKit/Sources/MagpieTestSupport/*) ;;
      *) grep -nE 'api/playlists/flows|shared-playlists|api/deezer/preview' "$f" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q . &&
           { echo "G1: an Aurral flow or preview route named outside AurralKit: $f" >&2; bad=1; } ;;
    esac
  done
  # Playlist writes (X3's checked path) are sent only from the owner's playlist edits and Y6's "Use your library's
  # copy" (AppModel+DiscoverSwap.swift: the whole list rewritten in place, after X3's ownership check, never on a
  # Discover playlist). Both go through `ownPlaylist`, which refuses Discover's (Aurral's) playlists.
  for hit in $(grep -rnE --include='*.swift' '(\$0|client)\.(updatePlaylist|deletePlaylist|createPlaylist)\(' "${product[@]}" |
               grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | cut -d: -f1 | sort -u || true); do
    case "$hit" in
      App/AppModel+Playlists.swift|App/AppModel+DiscoverSwap.swift) ;;
      # Round 22 (D173): a kept single's song swapped for the album's copy in the owner's own playlists, in place, after
      # X3's ownership check (pinned below), as the swap above.
      App/AppModel+KeptSingle.swift) ;;
      *) echo "G1: a playlist write outside X3's checked path: $hit" >&2; bad=1 ;;
    esac
  done
  grep -qF 'let (fresh, songs) = try await ownPlaylist(list)' App/AppModel+KeptSingle.swift ||
    { echo "G1: App/AppModel+KeptSingle.swift: the repoint no longer goes through ownPlaylist" >&2; bad=1; }
  grep -qF 'guard Self.isOwn(fresh, by: user), !isDiscoverPlaylist(fresh) else { throw PlaylistEditError.notYours }' App/AppModel+Playlists.swift ||
    { echo "G1: App/AppModel+Playlists.swift: ownPlaylist no longer refuses Discover's playlists" >&2; bad=1; }
  grep -qF 'let (fresh, songs) = try await ownPlaylist(playlist)' App/AppModel+DiscoverSwap.swift ||
    { echo "G1: App/AppModel+DiscoverSwap.swift: the swap no longer goes through ownPlaylist" >&2; bad=1; }
  # Round 15 C3 (D137): a rejected find's songs leave the owner's playlists only through `removeEverywhere` (X3's
  # checked path: ownership read fresh by `ownPlaylist`, the listing matching its count, positions highest first, sent
  # once), and only the clean-up (AppModel+FindCleanup.swift) calls it.
  pl="App/AppModel+Playlists.swift"
  removal="$(awk '/func removeEverywhere\(/,/^    }$/' "$pl" || true)"
  for want in 'let (fresh, songs) = try await ownPlaylist(playlist)' 'guard fresh.songCount == list.count else { return nil }' \
              'let indexes = FindCleanups.indexesToRemove(songIds, in: list)' \
              'try await $0.updatePlaylist(id: id, name: nil, adding: [], removingIndexes: indexes)'; do
    grep -qF -- "$want" <<< "$removal" ||
      { echo "G1: $pl: removeEverywhere no longer has: $want" >&2; bad=1; }
  done
  grep -qF 'list.indices.filter { songIds.contains(list[$0]) }.sorted(by: >)' Packages/MagpieKit/Sources/Requests/FindCleanup.swift ||
    { echo "G1: FindCleanup.swift: the clean-up's positions are no longer highest first" >&2; bad=1; }
  for hit in $(grep -rnE --include='*.swift' 'removeEverywhere\(' "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' |
               grep -v 'func removeEverywhere(' | cut -d: -f1 | sort -u || true); do
    case "$hit" in
      App/AppModel+FindCleanup.swift) ;;
      *) echo "G1: removeEverywhere called outside the rejected-find clean-up: $hit" >&2; bad=1 ;;
    esac
  done
  # Only the Lidarr gate and the Aurral client name an API-key header or parameter (the redactor and the test stub aside).
  for f in $(grep -rlE --include='*.swift' '[Xx]-[Aa]pi-[Kk]ey"|"api_key' "${product[@]}" | sort -u || true); do
    case "$f" in
      "$aurral"|Packages/MagpieKit/Sources/LidarrKit/WriteGate.swift|Packages/MagpieKit/Sources/MagpieTestSupport/StubAurral.swift|Packages/MagpieKit/Sources/MagpieCore/Redactor.swift|Packages/MagpieKit/Sources/MagpieCore/RedirectPolicy.swift) ;;
      # Round 43 I1 (D653, D657): the Magpie server's transport names the key only to strip it; its stub injects the
      # admin's key into the Lidarr and slskd stubs, as the server does.
      Packages/MagpieKit/Sources/HubKit/HubTransport.swift|Packages/MagpieKit/Sources/MagpieTestSupport/StubHub.swift) ;;
      *) echo "G1: an API-key request built outside the Lidarr gate and the Aurral client: $f" >&2; bad=1 ;;
    esac
  done
fi
# Round 29 D — Aurral library (owner, 2026-11-23; D369–D374). Its own block, apart from the Aurral JSON API block above.
if [ -z "${G1_SRC:-}" ]; then
  # In Aurral only, Magpie's Subsonic client talks to Aurral 3's `/rest`. Every method it may send is one
  # `AurralLibraryMethod` case (24 reads, 6 writes), pinned whole with the allow-list's body; every `/rest` URL is built
  # on one of the pinned lines below, each behind the allow-list in Aurral; `subsonic(_:)`, `streamURL` and
  # `coverArtURL` refuse before a URL exists; Aurral's refusals never re-sign in; no product code builds a `p` or `apiKey`
  # item; edits and deletes take only a `shared:` id; every native method refuses first; the picture rebuild and the
  # cover's redirect rule are pinned whole; `sig` is redacted.
  nk="Packages/MagpieKit/Sources/NavidromeKit"
  lm="$nk/AurralLibraryMethod.swift" nc="$nk/NavidromeClient.swift" lf="$nk/LibraryFlavour.swift" la="$nk/LibraryArtOrigin.swift"
  d29_block() {   # $1 file, $2 a declaration: its body up to the closing brace at the same indentation
    awk -v decl="$2" 'index($0, decl) && !on { on = 1; match($0, /^ */); ind = RLENGTH; next }
                      on { match($0, /^ */); if (RLENGTH == ind && $0 ~ /^ *}$/) exit; print }' "$1"
  }
  d29_same() {   # $1 what, $2 have, $3 want
    [ "$2" = "$3" ] || { echo "G1: $1 changed (D374): $(diff <(printf '%s\n' "$3") <(printf '%s\n' "$2") | grep -E '^[<>]' | head -2 | tr '\n' ' ')" >&2; bad=1; }
  }
  d29_same "$lm: AurralLibraryMethod's cases" "$(grep -E '^    case [a-z]' "$lm")" \
'    case ping, getUser, getMusicFolders, getScanStatus, getOpenSubsonicExtensions, getArtists, getArtist, getArtistInfo2
    case getAlbum, getAlbumList2, getSong, getRandomSongs, getGenres, getSongsByGenre, search3, getPlaylists, getPlaylist
    case getStarred2, getTopSongs, getSimilarSongs2, getLyricsBySongId, getCoverArt, stream, download
    case scrobble, star, unstar, createPlaylist, updatePlaylist, deletePlaylist'
  d29_same "$lm: AurralLibraryMethod.allows" "$(d29_block "$lm" 'public static func allows(method: String, query: [URLQueryItem]) -> Bool {')" \
'        guard let known = AurralLibraryMethod(rawValue: method) else { return false }
        guard !query.contains(where: { refusedNames.contains($0.name.lowercased()) }) else { return false }
        guard query.allSatisfy({ !idNames.contains($0.name) || ($0.value ?? "").utf8.count <= maxIdBytes }) else { return false }
        switch known {
        case .deletePlaylist: return onlyStaticPlaylist(query, named: "id")
        case .updatePlaylist: return onlyStaticPlaylist(query, named: "playlistId")
        default: return true
        }'
  d29_same "$lm: the edit and delete id rule" "$(d29_block "$lm" 'private static func onlyStaticPlaylist(_ query: [URLQueryItem], named name: String) -> Bool {')" \
'        let ids = query.filter { $0.name == "id" || $0.name == "playlistId" }
        guard ids.count == 1, ids[0].name == name, let id = ids[0].value else { return false }
        return id.hasPrefix(editablePrefix) && id.count > editablePrefix.count'
  for want in '    static let refusedNames: Set<String> = ["p", "apikey"]' \
              '    static let idNames: Set<String> = ["id", "albumId", "artistId", "songId", "songIdToAdd", "playlistId"]' \
              '    static let editablePrefix = "shared:"' '    public static let maxIdBytes = 1_024'; do
    [ "$(grep -cxF -- "$want" "$lm")" = 1 ] || { echo "G1: $lm: the allow-list changed (not exactly once: $want)" >&2; bad=1; }
  done
  # The `/rest` URL builders in NavidromeKit, exactly these lines; the Aurral ones each behind the allow-list.
  d29_same "a /rest URL built in NavidromeKit off its pinned lines" \
    "$(grep -rnE --include='*.swift' 'path: "rest/' "$nk" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | sed -E 's/^([^:]+):[0-9]+:[[:space:]]*/\1|/' | sort)" \
    "$(printf '%s\n' \
      "$nc|guard let url = endpoint.url(candidate, path: \"rest/ping\", query: [" \
      "$nc|return endpoint.url(base, path: \"rest/\\(method)\", query: auth + extra)" \
      "$lf|guard let url = endpoint.url(base, path: \"rest/\\(method)\", query: query) else { throw URLError(.badURL) }" \
      "$la|return ServerEndpoint(bases: [base]).url(base, path: \"rest/artistImage\"," | sort)"
  for want in '        if flavour.isAurral, !AurralLibraryMethod.allows(method: method, query: auth + extra) { return nil }' \
              '        if flavour.isAurral, !AurralLibraryMethod.allows(method: method, query: extra) { throw NavidromeError.notOnThisServer }' \
              '        }, isExpired: aurral ? { _, _ in false } : Self.subsonicAuthFailure)' \
              '        if flavour.isAurral { return try await performAurralConnect() }   // Round 29 D (D369): no auth/login' \
              '        if flavour.isAurral { throw NavidromeError.notOnThisServer }'; do
    [ "$(grep -cxF -- "$want" "$nc")" = 1 ] || { echo "G1: $nc: the Aurral refusal changed (not exactly once: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE 'clientName: clientName, flavour: flavour\)$' "$nc")" = 3 ] ||
    { echo "G1: $nc: a /rest URL (subsonic, stream, cover) built without the flavour's allow-list" >&2; bad=1; }
  # Aurral's connect builds its URLs only through `aurralConnectURL` (its one `endpoint.url`), behind the allow-list.
  [ "$(grep -cxF -- '        guard AurralLibraryMethod.allows(method: method, query: query) else { throw NavidromeError.notOnThisServer }' "$lf")" = 1 ] &&
    [ "$(grep -cE 'endpoint\.url\(' "$lf")" = 1 ] && [ "$(grep -cE 'aurralConnectURL\(' "$lf")" = 3 ] ||
    { echo "G1: $lf: Aurral's connect builds a URL off the allow-list" >&2; bad=1; }
  # Never a `p` or `apiKey` item in product code (the stub for tests aside); in NavidromeKit only the refusal names them.
  if grep -rniE --include='*.swift' 'URLQueryItem\([[:space:]]*name:[[:space:]]*"(p|apikey)"' "${product[@]}" |
       grep -v '^Packages/MagpieKit/Sources/MagpieTestSupport/' | grep -q .; then
    echo "G1: a p (password) or apiKey query item is built in product code (D370)" >&2; bad=1
  fi
  if grep -rniE --include='*.swift' '"(p|apikey)"' "$nk" | sed -E 's/^([^:]+):[0-9]+:/\1|/' |
       grep -vxF "$lm|    static let refusedNames: Set<String> = [\"p\", \"apikey\"]" | grep -q .; then
    echo "G1: NavidromeKit names a p (password) or apiKey parameter outside the allow-list's refusal (D370)" >&2; bad=1
  fi
  # Every native method refuses first in Aurral (D369): the line after each signature is the refusal.
  for sig in 'public func startScan(target: String?) async throws {' 'public func startScan(targets: [String]) async throws {' \
             'libraries: LibraryFilter = .scoped) async throws -> (songs: [Song], total: Int) {' \
             'public func songTitle(at offset: Int) async throws -> SongTitleRow {' \
             'public func songs(inLibrary libraryId: Int, pageSize: Int = 500, maxPages: Int = 200) async throws -> LibrarySongs {' \
             'public func songs(recordingMBID: MBID, excludingLibrary: Int?) async throws -> [Song] {' \
             'public func songs(recordingMBID: MBID, inLibrary libraryId: Int, under folder: String) async throws -> [Song] {' \
             '-> [(song: Song, path: String)] {' 'private func recordingRows(_ recording: MBID) async throws -> [NativeSong] {' \
             'public func allArtists(pageSize: Int = 500, maxPages: Int = 200) async throws -> [Artist] {' \
             'public func albumsPage(_ query: GenreAlbumQuery, genreIds: [String], start: Int, end: Int) async throws -> GenreAlbumPage {' \
             'public func genreIds() async throws -> [String: String] {' 'public func libraries() async throws -> [NavidromeLibrary] {' \
             'private func starredIds(_ path: String) async throws -> Set<String> {' \
             'func native(_ path: String, _ query: [URLQueryItem]) async throws -> (Data, HTTPURLResponse) {'; do
    next=$(awk -v s="$sig" 'found { print; exit } index($0, s) { found = 1 }' "$nc")
    [ "$next" = '        try refuseNative()' ] || { echo "G1: $nc: a native method no longer refuses first in Aurral: $sig" >&2; bad=1; }
  done
  # The picture rebuild and the cover's redirect rule (D373), whole.
  d29_same "$la: LibraryArtOrigin.rebuild" "$(d29_block "$la" 'public static func rebuild(_ raw: String, on base: URL) -> URL? {')" \
'        guard let parts = URLComponents(string: raw), parts.user == nil, parts.password == nil, parts.fragment == nil,
              !RefusedMediaHosts.refuses(base) else { return nil }
        if let scheme = parts.scheme?.lowercased() {
            guard scheme == "http" || scheme == "https", let host = parts.host, !host.isEmpty,
                  !RefusedMediaHosts.refuses(host: host) else { return nil }
        } else if parts.host != nil {
            return nil   // `//host/…`: a host without a scheme
        }
        let basePath = URLComponents(url: base, resolvingAgainstBaseURL: false)?.path ?? ""
        let trimmed = basePath.hasSuffix("/") ? String(basePath.dropLast()) : basePath
        guard parts.path == artistImagePath || (!trimmed.isEmpty && parts.path == trimmed + artistImagePath) else { return nil }
        let items = parts.queryItems ?? []
        guard items.count == 2, Set(items.map(\.name)) == ["id", "sig"],
              let id = items.first(where: { $0.name == "id" })?.value, !id.isEmpty, LibraryIds.fits(id),
              let sig = items.first(where: { $0.name == "sig" })?.value, !sig.isEmpty, sig.utf8.count <= maxSigBytes
        else { return nil }
        return ServerEndpoint(bases: [base]).url(base, path: "rest/artistImage",
                                                 query: [URLQueryItem(name: "id", value: id), URLQueryItem(name: "sig", value: sig)])'
  d29_same "$la: LibraryArtRedirects.allows (the cover's redirect rule)" "$(d29_block "$la" 'public static func allows(from base: URL, to target: URL) -> Bool {')" \
'        guard target.user == nil, target.password == nil else { return false }
        guard !RefusedMediaHosts.refuses(base), !RefusedMediaHosts.refuses(target) else { return false }
        return SameOriginRedirects.allows(from: base, to: target)'
  for want in '            guard LibraryArtRedirects.allows(from: base, to: target) else { throw Refused() }' \
              '            request.httpShouldHandleCookies = false' \
              '            let (data, response) = try await transport.send(request, maxBytes: maxBytes)' \
              '            if let landed = response.url, !LibraryArtRedirects.allows(from: base, to: landed) { throw Refused() }' \
              '        for _ in 0...maxHops {' '    public static let maxHops = 3'; do
    [ "$(grep -cxF -- "$want" "$la")" = 1 ] || { echo "G1: $la: the cover fetch's safety changed (not exactly once: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE 'transport\.send\(' "$la")" = 1 ] || { echo "G1: $la: a cover sent other than through its one checked send" >&2; bad=1; }
  if grep -nE 'Authorization|Bearer|Cookie"|X-ND' "$la" | grep -vE '^[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: $la: the cover fetch names a login or a cookie" >&2; bad=1
  fi
  grep -qF '    static let queryKeys: Set<String> = ["u", "t", "s", "p", "apikey", "token", "password", "sig"]' \
       Packages/MagpieKit/Sources/MagpieCore/Redactor.swift || { echo "G1: Redactor.swift: sig is no longer redacted (D373)" >&2; bad=1; }
fi
if [ -z "${G1_SRC:-}" ]; then
  # Round 12 security L1: the pins above match exact spellings. The gate lower-cases and fully decodes the path, so
  # every `gate.send(` is also checked normalised: lower case, `%XX` and `\u{X}` decoded, leading `/` and `api/v1/`
  # dropped, `//` collapsed. Its verb and path must both be literals on the line (Provisioner's profile/tag create
  # aside: POST only, a path from its own constants), and then:
  #   - DELETE trackfile… only from Not for me and the MP3 rule;
  #   - DELETE queue… only with the one allowed query (`?\(Self.queueRemoval)`), from Stall and the restarter;
  #   - POST command only naming AlbumSearch (runner, Lossless, Bring in more, restarter), RefreshArtist (Lossless)
  #     or ArtistSearch (ArtistLidarr).
  # `removeCounting(…, restartAny: true)` (the queueRestartAny shape) only from the restarter.
  rq="Packages/MagpieKit/Sources/Requests"
  # R24H fix round 2: the line without its trailing comment, and every `gate.send(` on it (one per line is enforced
  # above, but each is checked in case).
  sends=$(ngrep 'gate\.send[[:space:]]*\(' | grep -v "^$gate:" | clean_lines || true)
  while IFS= read -r s0; do
    [ -n "$s0" ] || continue
    file="${s0%%:*}" rest="${s0#*:}"; line="${rest%%:*}" text0="${rest#*:}"
    count=$(printf '%s\n' "$text0" | perl -ne 'my $n = () = /gate\.send\s*\(/g; print $n')
    for ((k = 0; k < count; k++)); do
    text=$(printf '%s\n' "$text0" | perl -ne 'my @p = split /(?=gate\.send\s*\()/; my @s = grep { /^gate\.send/ } @p; print $s['"$k"']')
    s="$file:$line:$text"
    parsed=$(printf '%s\n' "$text" | perl -ne '
      s/\\u\{([0-9a-fA-F]+)\}/chr(hex($1))/ge; s/%([0-9a-fA-F]{2})/chr(hex($1))/ge; $_ = lc;
      if (/^gate\.send\(\s*"([a-z]+)"\s*,\s*"([^"]*)"/) {
        my ($v, $p) = ($1, $2); $p =~ s#/{2,}#/#g; $p =~ s#^/##; $p =~ s#^api/v1/##; $p =~ s#^/##;
        print "$v $p\n";
      } else { print "-\n"; }')
    if [ "$parsed" = "-" ]; then
      case "$file|$text" in
        "Packages/MagpieKit/Sources/LidarrKit/Provisioner.swift|"*'gate.send("POST", path, body: body)'*) ;;
        *) echo "L1: gate.send without a literal verb and path: $file:$line" >&2; bad=1 ;;
      esac
      continue
    fi
    verb="${parsed%% *}" path="${parsed#* }"
    case "$verb $path" in
      "delete trackfile"*)
        case "$file" in
          "$rq/RequestRunner+NotForMe.swift"|"$rq/RequestRunner+Lossless.swift"|"$rq/RequestRunner+Trial.swift"|"$rq/RequestRunner+OnlyTheSong.swift"|"$rq/RequestRunner+KeptSingle.swift") ;;
          *) echo "L1: track file delete outside Not for me and the MP3 rule: $file:$line" >&2; bad=1 ;;
        esac ;;
      "delete blocklist"*)
        # Round 23 (D191): only the clean slate's one bulk delete (named blocklistCleanup, pinned above).
        case "$file|$path" in
          "$rq/RequestRunner+CleanSlate.swift|blocklist/bulk") ;;
          *) echo "L1: a blocklist delete outside the clean slate: $file:$line" >&2; bad=1 ;;
        esac ;;
      "delete queue"*)
        case "$file" in
          "$rq/RequestRunner+Stall.swift"|"$rq/DownloadsInLidarr.swift") ;;
          *) echo "L1: queue delete outside Stall and the restarter: $file:$line" >&2; bad=1 ;;
        esac
        case "$path" in
          *'?\(self.queueremoval)') ;;
          *) echo "L1: queue delete without the one allowed query: $file:$line" >&2; bad=1 ;;
        esac ;;
      "post command"*)
        name=$(printf '%s\n' "$text" | perl -ne 'print lc($1) if /name:\s*"([^"]*)"/')
        case "$name|$file" in
          "albumsearch|$rq/RequestRunner.swift"|"albumsearch|$rq/RequestRunner+Lossless.swift"|\
          "albumsearch|$rq/RequestRunner+BringInMore.swift"|"albumsearch|$rq/DownloadsInLidarr.swift"|\
          "refreshartist|$rq/RequestRunner+Lossless.swift"|"artistsearch|$rq/ArtistLidarr.swift"|\
          "refreshartist|$rq/SinglesSwitch.swift"|"artistsearch|$rq/RequestRunner+LibraryAdds.swift") ;;
          # Round 27 R (D289, D293): the whole-library MissingAlbumSearch; its body is `MissingAlbumSearch.Body()` (no
          # literal name on the line), sent only from its one pinned line (checked whole above).
          "|App/AppModel+MissingAlbums.swift")
            [ "$text0" = '_ = try await gate.send("POST", "command", body: MissingAlbumSearch.Body(), confinedAs: .missingAlbumSearch)' ] ||
              { echo "L1: a Lidarr command (no literal name) outside its pinned callers: $file:$line" >&2; bad=1; } ;;
          # Round 15 C3: RefreshArtist after "Include singles" (D146, any artist, confirmed) and the discography's
          # ArtistSearch after Add to library's own release (D135); the gate confines both to Magpie's artists.
          *) echo "L1: a Lidarr command (${name:-no literal name}) outside its pinned callers: $file:$line" >&2; bad=1 ;;
        esac ;;
    esac
    done
  done <<< "$sends"
  for f in $(grep -rlE --include='*.swift' 'restartAny:[[:space:]]*true' "${product[@]}" | sort -u || true); do
    [ "$f" = "Packages/MagpieKit/Sources/Requests/DownloadsInLidarr.swift" ] ||
      { echo "L1: removeCounting(restartAny: true) outside the restarter: $f" >&2; bad=1; }
  done
fi
if [ -z "${G1_SRC:-}" ]; then
  # Round 23 (D192, D193): slskd. Its route allow-list is exactly five calls, their paths and verbs pinned whole, every
  # name one level inside slskd's downloads folder; its writes go only through `SlskdWriteGate.perform`, called only by
  # the clean slate; the channel's send only from the gate; the gate made only by the app's slskd connection; the
  # `X-API-Key` header only in the slskd client (and the stub that checks it).
  # Round 24 (D216-D218): seven calls: the server state read (`GET /api/v0/server`) and the reconnect (`PUT`, no body,
  # the gate's `connect` shape, its one caller `SlskdKeepConnected.check`); never `DELETE /api/v0/server`.
  slroute="Packages/MagpieKit/Sources/SlskdKit/SlskdRoute.swift"
  slclient="Packages/MagpieKit/Sources/SlskdKit/SlskdClient.swift"
  slgatef="Packages/MagpieKit/Sources/SlskdKit/SlskdWriteGate.swift"
  for want in '    case downloads' '    case downloadsFolder(String)' '    case removeTransfer(username: String, id: UUID)' \
              '    case deleteFile(folder: String, file: String)' '    case deleteFolder(String)' \
              '        case .removeTransfer, .deleteFile, .deleteFolder: Self.deleteMethod' \
              '            return ["transfers", "downloads"]' \
              '            return ["files", "downloads", "directories", Self.base64(folder)]' \
              '            return ["transfers", "downloads", username, id.uuidString.lowercased()]' \
              '            return ["files", "downloads", "files", Self.base64(folder + "/" + file)]' \
              '        if case .removeTransfer = self { return [URLQueryItem(name: "remove", value: "true")] }' \
              '        guard !s.isEmpty, s != ".", s != "..", s.utf8.count <= 255, s.trimmingCharacters(in: .whitespaces) == s else {' \
              '        return !s.unicodeScalars.contains { $0 == "/" || $0 == "\\" || $0 == ":" || CharacterSet.controlCharacters.contains($0) }' \
              '        components.percentEncodedPath = prefix + "/api/v0/" + segments.map(Self.encode).joined(separator: "/")' \
              '    case serverState' '    case connect' \
              '        case .downloads, .downloadsFolder, .serverState: "GET"' \
              '        case .connect: Self.connectMethod' \
              '    static let connectMethod = "PUT"'; do
    grep -qF -- "$want" "$slroute" || { echo "G1: $slroute: the slskd allow-list changed (missing: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE '^    case ' "$slroute")" = 7 ] || { echo "G1: $slroute: the slskd allow-list isn't exactly 7 routes" >&2; bad=1; }
  [ "$(grep -cE '^            return \[' "$slroute")" = 7 ] || { echo "G1: $slroute: the slskd paths changed" >&2; bad=1; }
  # Round 24: the server routes are exactly `server` (never a deeper or another path), and the only PUT is the connect.
  [ "$(grep -cxF '            return ["server"]' "$slroute")" = 2 ] || { echo "G1: $slroute: the slskd server path changed" >&2; bad=1; }
  [ "$(grep -cE '"(PUT|POST|PATCH)"' "$slroute")" = 1 ] || { echo "G1: $slroute: an slskd write verb besides the connect" >&2; bad=1; }
  for want in '        guard route.method == "GET" else { throw SlskdError.forbidden }' \
              '        guard let url = route.url(base: base) else { throw SlskdError.forbidden }' \
              '    func send(_ route: SlskdRoute, pass: SlskdGatePass) async throws -> (Data, HTTPURLResponse) {'; do
    grep -qF -- "$want" "$slclient" || { echo "G1: $slclient: the slskd channel changed (missing: $want)" >&2; bad=1; }
  done
  # Round 24 fix round 2 (R1): the gate in its own file, the only one that can make the pass the channel's writes need.
  for want in '        guard enabled else { throw SlskdGateError.disabled }' \
              'struct SlskdGatePass: Sendable {' '    private let token: UInt8' '    fileprivate init() { token = 0x5D }' \
              '        if write == .connect { return try await connect() }   // Round 24 (D218): its own switch and proofs, below' \
              '        guard keepConnected else { throw SlskdGateError.refused("Keep Soulseek connected is off for this slskd") }' \
              '        guard mayAskToConnect() else { throw SlskdGateError.refused("asked less than a minute ago") }' \
              '        guard state.condition == .down else { throw SlskdGateError.refused("slskd isn'"'"'t disconnected now") }' \
              '        defaults.set(now(), forKey: Self.lastConnectKey(scope: client.instanceScope))' \
              '        let (_, response) = try await client.connection.send(.connect, pass: SlskdGatePass())'; do
    grep -qF -- "$want" "$slgatef" || { echo "G1: $slgatef: the slskd gate changed (missing: $want)" >&2; bad=1; }
  done
  slkeep="Packages/MagpieKit/Sources/SlskdKit/SlskdServerState.swift"
  slhits=$(grep -rnE --include='*.swift' 'gate\.perform\(|perform\(\.(removeTransfer|deleteFile|deleteFolder|connect)|SlskdWriteGate\(|connection\.send\(|X-API-Key' \
             "${product[@]}" | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    file="${s%%:*}" text="${s#*:*:}"
    case "$text" in
      *'X-API-Key'*)
        # Round 43 I1 (D657): the stub Magpie server injects the admin's key into FakeSlskd, as the server does.
        case "$file" in "$slclient"|Packages/MagpieKit/Sources/MagpieTestSupport/FakeSlskd.swift|Packages/MagpieKit/Sources/MagpieTestSupport/StubHub.swift) ;;
          *) echo "G1: the slskd key header outside the slskd client: $file" >&2; bad=1 ;; esac ;;
      *'connection.send('*)
        case "$file" in "$slgatef"|Packages/MagpieKit/Sources/LidarrKit/WriteGate.swift) ;;
          *) echo "G1: a connection's send outside its gate: $file" >&2; bad=1 ;; esac ;;
      *'SlskdWriteGate('*)
        case "$file" in App/AppModel+Slskd.swift) ;;
          *) echo "G1: an slskd write gate made outside the app's slskd connection: $file" >&2; bad=1 ;; esac ;;
      *'perform(.connect)'*)
        case "$file" in "$slkeep"|"$slgatef") ;;
          *) echo "G1: an slskd reconnect outside the keep-connected check: $file" >&2; bad=1 ;; esac ;;
      *)
        case "$file" in "$cleanslatefile") ;;
          *) echo "G1: an slskd write outside the clean slate: $file" >&2; bad=1 ;; esac ;;
    esac
  done <<< "$slhits"
  # Fix round 1 M4: the slskd gate itself is named only in SlskdKit, the clean slate and the app's slskd connection, so it
  # can't be taken under another name (`let g = slskd.gate`) and used elsewhere.
  slgate=$(grep -rnE --include='*.swift' 'slskd[A-Za-z]*\??\.gate\b|\bSlskdWriteGate\b|\bSlskdWrite\b' "${product[@]}" |
           grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | cut -d: -f1 | sort -u || true)
  for f in $slgate; do
    case "$f" in
      Packages/MagpieKit/Sources/SlskdKit/*|"$cleanslatefile"|App/AppModel+Slskd.swift) ;;
      *) echo "G1: the slskd gate named outside its owners: $f" >&2; bad=1 ;;
    esac
  done
  [ "$(grep -cE 'slskd\.gate\.perform\(\.(removeTransfer|deleteFile|deleteFolder)\(' "$cleanslatefile")" = 3 ] ||
    { echo "G1: $cleanslatefile: the slskd writes aren't exactly its three" >&2; bad=1; }
  # Round 24 (D218): the reconnect is sent from exactly one place, the keep-connected check, and nowhere names it but
  # SlskdKit (the clean slate never reconnects).
  [ "$(grep -cE '^            try await gate\.perform\(\.connect\)   // Round 24 \(D218\): the one caller of the connect shape$' "$slkeep")" = 1 ] ||
    { echo "G1: $slkeep: the slskd reconnect isn't its one caller" >&2; bad=1; }
  # Fix round 1 I1: counted, whatever the spelling. Every `send(` in the slskd client is one of its five known lines;
  # its request's verb is the route's own, set in one place; the keep-connected check performs exactly once; the clean
  # slate performs exactly its three; the app's slskd connection makes exactly its two gates and performs nothing; and
  # no product code takes another route's verb.
  slnc() { grep -nE "$1" "$2" | grep -vE '^[0-9]+:[[:space:]]*//' || true; }
  [ "$(slnc 'httpMethod' "$slclient" | cut -d: -f2-)" = '        request.httpMethod = route.method' ] ||
    { echo "G1: $slclient: the slskd request's verb isn't exactly its route's" >&2; bad=1; }
  # Fix round 2 (R1): occurrences, not lines, of the bare words, so a backticked (`send`), spaced (`send (`) or
  # function-reference (`let s = connection.send`) spelling, or a second call on an existing line, counts too. The
  # channel's writes also need the gate's pass, which only the gate's file can make (the compiler holds the rest).
  slocc() { grep -vE '^[[:space:]]*//' "$2" | grep -oE "$1" | wc -l | tr -d ' '; }
  for want in "send|$slclient|2" "exchange|$slclient|3" "SlskdGatePass|$slclient|1" \
              "send|$slgatef|2" "perform|$slgatef|1" "SlskdGatePass|$slgatef|3" \
              "perform|$slkeep|1" "perform|$cleanslatefile|3" "perform|App/AppModel+Slskd.swift|0"; do
    word="${want%%|*}" rest="${want#*|}"
    file="${rest%%|*}" count="${rest#*|}"
    [ "$(slocc "\\b$word\\b" "$file")" = "$count" ] ||
      { echo "G1: $file: \`$word\` isn't named exactly $count times" >&2; bad=1; }
  done
  # Fix round 3 (R2): the channel (internal to SlskdKit) is sent from the client and the gate only: `send` is never named
  # in any other SlskdKit file, whatever its spelling (spaced, backticked, a function reference, spaces round the dot).
  # And nothing in SlskdKit makes a value by reinterpreting memory (a pass made without naming it).
  slkit="Packages/MagpieKit/Sources/SlskdKit"
  for f in $(find "$slkit" -name '*.swift' | sort); do
    case "$f" in "$slclient"|"$slgatef") continue ;; esac
    [ "$(slocc '\bsend\b' "$f")" = 0 ] || { echo "G1: $f: names the slskd channel's send" >&2; bad=1; }
  done
  if grep -rnE --include='*.swift' 'unsafeBitCast|unsafeDowncast|Unsafe[A-Za-z]*Pointer|withUnsafe' "$slkit" |
       grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' | grep -q .; then
    echo "G1: $slkit: reinterprets memory (unsafe casts or pointers)" >&2; bad=1
  fi
  for f in $(grep -rlE --include='*.swift' 'SlskdGatePass' "${product[@]}" | sort -u || true); do
    case "$f" in "$slclient"|"$slgatef") ;;
      *) [ "$(slocc 'SlskdGatePass' "$f")" = 0 ] || { echo "G1: the slskd gate's pass named outside the gate: $f" >&2; bad=1; } ;; esac
  done
  # `.connect` (the reconnect shape and route, not a `.connect()` call) only on its pinned lines, once each: the route's
  # two, the gate's four, the check's one; nowhere else in product code.
  slconn='\.connect([^A-Za-z0-9_(]|$)'
  want_conn=$(printf '%s\n' \
    "$slroute|        case .connect: Self.connectMethod" \
    "$slroute|        case .connect:" \
    "$slgatef|        if write == .connect { return try await connect() }   // Round 24 (D218): its own switch and proofs, below" \
    "$slgatef|        case .connect: throw SlskdGateError.refused(\"not a clean-up\")" \
    "$slgatef|        case .connect:" \
    "$slgatef|        let (_, response) = try await client.connection.send(.connect, pass: SlskdGatePass())" \
    "$slkeep|            try await gate.perform(.connect)   // Round 24 (D218): the one caller of the connect shape" | sort)
  have_conn=""
  conn_occ=0
  for f in $(grep -rlE --include='*.swift' "$slconn" "${product[@]}" | sort -u || true); do
    lines=$(slnc "$slconn" "$f" | cut -d: -f2- | sed "s|^|$f\||")
    [ -n "$lines" ] && have_conn="$have_conn$lines"$'\n'
    conn_occ=$((conn_occ + $(slocc "$slconn" "$f")))
  done
  [ "$(printf '%s' "$have_conn" | sed '/^$/d' | sort)" = "$want_conn" ] ||
    { echo "G1: the slskd reconnect (.connect) named off its pinned lines" >&2; bad=1; }
  [ "$conn_occ" = 7 ] || { echo "G1: the slskd reconnect (.connect) named $conn_occ times, not 7" >&2; bad=1; }
  slapp="App/AppModel+Slskd.swift"
  [ -z "$(slnc 'perform\(' "$slapp")" ] || { echo "G1: $slapp: performs an slskd write itself" >&2; bad=1; }
  want_gates=$(printf '%s\n' \
    '        return RequestRunner.SlskdAccess(client: client, gate: SlskdWriteGate(client: client, defaultsSuite: gateDefaultsSuite))' \
    '        let gate = SlskdWriteGate(client: client, defaultsSuite: gateDefaultsSuite, now: slskdKeep.clock)' | sort)
  [ "$(slnc 'SlskdWriteGate\(' "$slapp" | cut -d: -f2- | sort)" = "$want_gates" ] ||
    { echo "G1: $slapp: the slskd gates made aren't exactly its two" >&2; bad=1; }
  for f in $(grep -rlE --include='*.swift' 'SlskdRoute\.[A-Za-z]+\.method' "${product[@]}" | sort -u || true); do
    [ -n "$(slnc 'SlskdRoute\.[A-Za-z]+\.method' "$f")" ] && { echo "G1: another slskd route's verb taken: $f" >&2; bad=1; }
  done
  for f in $(grep -rlE --include='*.swift' '\bSlskdWrite\.connect\b|perform\(\.connect\)|send\(\.connect\)' "${product[@]}" | sort -u || true); do
    case "$f" in "$slkeep"|"$slgatef") ;;
      *) echo "G1: the slskd reconnect named outside SlskdKit: $f" >&2; bad=1 ;; esac
  done
fi
if [ -z "${G1_SRC:-}" ]; then
  # Round 28 O1 (owner, 2026-11-15, D328; fix rounds 1–3, security M4, SN1–SN16): everything the app sends goes
  # through the offline gate. Accepted exceptions: the playing stream (AVPlayer's), the download fetchers (no task
  # offline, pinned by tests) and the Local Network prober (`NWBrowserLocalNetworkProber`, a TCP connect to a home
  # address, no request). Every check reads a copy of the tree made by one tokenising pass: `//` comments and string
  # literals (plain, multi-line, raw) first, then nested `/* */` by depth; trailing spaces dropped; a line starting with
  # `.` or `:` joined to the one before with nothing between. Known limit (controller ruling, fix round 3): a grep pin
  # catches honest mistakes and plain regressions, not deliberately obfuscated code (backtick-escaped names,
  # `Optional<URLSession>.some(.init…)`, `(URLSession)(…)`, `.self.init`, names split by a comment).
  og_model="App/AppModel.swift"
  og_gate="Packages/MagpieKit/Sources/MagpieCore/OfflineGate.swift"
  og_art="App/Screens/Shared/Artwork.swift"
  og_root=$(mktemp -d "${TMPDIR:-/tmp}/check-writes-og.XXXXXX")   # removed by cleanup_norm (trap EXIT)
  cat > "$og_root/strip.pl" <<'OGPL'
#!/usr/bin/perl
# Round 28 O1 fix round 3 (security SN8–SN10): one tokenising pass over a Swift file. `//` comments and string literals
# (plain, multi-line, raw) first, then nested `/* */` by depth; strings become "". Then trailing spaces go and a line
# starting with `.` or `:` joins the one before with nothing between (`URLSessionTransport\n    .init()` reads as one).
use strict; use warnings;
local $/; my $s = <STDIN>; $s = '' unless defined $s; pos($s) = 0;
my $o = ''; my $d = 0; my $n = length $s;
while (pos($s) < $n) {
  if ($d) {
    if    ($s =~ /\G\/\*/gc) { $d++ }
    elsif ($s =~ /\G\*\//gc) { $d-- }
    elsif ($s =~ /\G\n/gc)   { $o .= "\n" }
    else  { $s =~ /\G(?:[^\/*\n]+|.)/gcs }
    next;
  }
  if    ($s =~ /\G\/\/[^\n]*/gc)           { }
  elsif ($s =~ /\G\/\*/gc)                 { $d = 1 }
  elsif ($s =~ /\G(#+)"""/gc)              { my $h = $1; $s =~ /\G.*?"""\Q$h\E/gcs or pos($s) = $n; $o .= '""' }
  elsif ($s =~ /\G(#+)"/gc)                { my $h = $1; $s =~ /\G.*?"\Q$h\E/gcs or pos($s) = $n; $o .= '""' }
  elsif ($s =~ /\G"""/gc)                  { $s =~ /\G.*?"""/gcs or pos($s) = $n; $o .= '""' }
  elsif ($s =~ /\G"(?:\\.|[^"\\\n])*"?/gc) { $o .= '""' }
  elsif ($s =~ /\G([^\/"#]+|.)/gcs)        { $o .= $1 }
}
$o =~ s/[ \t]+$//mg;
$o =~ s/\n[ \t]*(?=[.:])//g;
print $o;
OGPL
  while IFS= read -r f; do
    mkdir -p "$og_root/$(dirname "$f")"
    perl "$og_root/strip.pl" < "$f" > "$og_root/$f"
  done < <(find App Packages/MagpieKit/Sources -name '*.swift')
  og_lines() { (cd "$og_root" && grep -rnE --include='*.swift' "$1" "${@:2}") | sed -E 's/^([^:]+):[0-9]+:[[:space:]]*/\1|/' | sort || true; }
  og_once() { [ "$(grep -cxF -- "$2" "$og_root/$1")" = 1 ]; }   # SN8: each required line exactly once
  og_same() {   # $1 what, $2 have, $3 want
    [ "$2" = "$3" ] || { echo "G1: $1 (D328): $(diff <(printf '%s\n' "$3") <(printf '%s\n' "$2") | grep -E '^[<>]' | head -3 | tr '\n' ' ')" >&2; bad=1; }
  }
  # SN8, SN9: nothing in the gate's file can hide a line (no block comment, multi-line or raw string, `#if false`), and
  # no `#if false` anywhere in the product (there is none).
  if grep -qE '/\*|"""|#"|#if[[:space:]]+false' "$og_gate"; then
    echo "G1: $og_gate: a block comment, a multi-line or raw string, or #if false (D328)" >&2; bad=1
  fi
  if grep -rlE --include='*.swift' '#if[[:space:]]+false' App Packages/MagpieKit/Sources | grep -q .; then
    echo "G1: #if false in product code (D328)" >&2; bad=1
  fi
  # SN10: every mention of URLSession, or of a …Transport or …Fetcher type, in App/ is one of these exact lines (a
  # construction, a parameter or a type), so a new session or transport, however it is spelt (`.init`, `.shared`, a
  # return value), shows up.
  cat > "$og_root/og_want_mention" <<'OGEOF'
App/AppModel.swift|@ObservationIgnored let previewTransport: HTTPTransport
App/AppModel.swift|@ObservationIgnored let transport: HTTPTransport
App/AppModel.swift|@ObservationIgnored private let probeTransport: HTTPTransport
App/AppModel.swift|let gatedTransport = GatedTransport(mainHub, gate: offlineGate, role: .main)
App/AppModel.swift|@ObservationIgnored let injectedTransportForTesting: HTTPTransport
App/AppModel.swift|previewTransport: HTTPTransport? = nil,
App/AppModel.swift|private func songPages(for s: Session) -> MatchIndexStore.PageFetcher {
App/AppModel.swift|probeTransport: HTTPTransport = URLSessionTransport(timeout: 6),
App/AppModel.swift|self.audioFetcher = audioFetcher ?? URLSessionAudioFetcher()
App/AppModel.swift|self.backgroundAudioFetcher = backgroundAudioFetcher ?? (Self.isHostedTest ? nil : BackgroundAudioFetcher.shared)
App/AppModel.swift|let mainHub = HubTransport(transport), probeHub = HubTransport(probeTransport)
App/AppModel.swift|let previewHub = HubTransport(previewTransport ?? PreviewResolver.defaultTransport())
App/AppModel.swift|self.previewTransport = GatedTransport(previewHub, gate: offlineGate, role: .outside)
App/AppModel.swift|self.probeTransport = GatedTransport(probeHub, gate: offlineGate, role: .probe)
App/AppModel.swift|transport: HTTPTransport = URLSessionTransport(),
App/AppModel+AurralFeeds.swift|static func proxy(for base: URL, dataDirectory: URL, transport: HTTPTransport) -> AurralImageProxy {
App/AppModel+Downloads.swift|(backgroundAudioFetcher as? BackgroundAudioFetcher)?.onEventsFinished = { @MainActor [weak self] in
App/AppModel+Lyrics.swift|lrclib: LrcLib(transport: GatedTransport(lrclibHubTransport, gate: offlineGate, role: .outside), userAgent: LrcLib.userAgent(version: Self.marketingVersion), hubBase: hubBase))
App/AppModel+OutsideArt.swift|var transport = GatedTransport(outside, gate: offlineGate, role: .outside)
App/Hub/AppModel+Hub.swift|@ObservationIgnored private(set) var transports: [HubTransport] = []
App/Hub/AppModel+Hub.swift|@ObservationIgnored var lrclib: HubTransport?
App/Hub/AppModel+Hub.swift|func bind(_ transport: HubTransport) { transports.append(transport) }
App/Hub/AppModel+Hub.swift|var lrclibHubTransport: HubTransport {
App/Hub/AppModel+Hub.swift|let bound = HubTransport(LrcLibTransport(), credential: hub.transports.first?.credential, onSignedOut: hubSignedOutHandler)
App/Hub/AppModel+HubMove.swift|let client = HubClient(base: base, transport: HubTransport(transport, credential: HubCredential(base: base, token: credential.deviceToken)),
App/Hub/AppModel+HubMove.swift|let proofTransport = HubTransport(transport, credential: HubCredential(base: address, token: signIn.credential.deviceToken))
App/AppModel+OutsideArt.swift|if hubRoute != nil { transport = GatedTransport(self.transport, gate: offlineGate, role: .outside) }
App/AppModel+OutsideArt.swift|static var outsideArtTransportForTesting: HTTPTransport?
App/AppModel+OutsideArt.swift|var outside: HTTPTransport = OutsideArtTransport()
App/Downloads/AudioFetcher.swift|func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
App/Downloads/DownloadManager.swift|if case BackgroundAudioFetcher.FetchError.status(429)? = error as? BackgroundAudioFetcher.FetchError { return 60 }
App/Downloads/AudioFetcher.swift|func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
App/Downloads/AudioFetcher.swift|init(session: URLSession = SameOriginRedirects.session(configuration: URLSessionTransport.defaultConfiguration())) {
App/Downloads/AudioFetcher.swift|private let session: URLSession
App/Downloads/AudioFetcher.swift|struct URLSessionAudioFetcher: AudioFetching {
App/Downloads/BackgroundAudioFetcher.swift|configuration.httpMaximumConnectionsPerHost = BackgroundAudioFetcher.maxConnections
App/Downloads/BackgroundAudioFetcher.swift|extension URLSession: DownloadSessioning {
App/Downloads/BackgroundAudioFetcher.swift|final class BackgroundAudioFetcher: NSObject, ResumableAudioFetching, URLSessionDownloadDelegate, @unchecked Sendable {
App/Downloads/BackgroundAudioFetcher.swift|func urlSession(_ session: URLSession, didBecomeInvalidWithError error: (any Error)?) {
App/Downloads/BackgroundAudioFetcher.swift|func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
App/Downloads/BackgroundAudioFetcher.swift|func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
App/Downloads/BackgroundAudioFetcher.swift|func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
App/Downloads/BackgroundAudioFetcher.swift|func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
App/Downloads/BackgroundAudioFetcher.swift|func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
App/Downloads/BackgroundAudioFetcher.swift|if let last = waiter.lastReport, now - last < URLSessionAudioFetcher.progressInterval { return nil }
App/Downloads/BackgroundAudioFetcher.swift|let configuration = URLSessionConfiguration.background(withIdentifier: BackgroundAudioFetcher.identifier)
App/Downloads/BackgroundAudioFetcher.swift|return URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
App/Downloads/BackgroundAudioFetcher.swift|static let shared = BackgroundAudioFetcher(
App/MagpieApp.swift|BackgroundAudioFetcher.shared.handleEvents { completion() }
App/MagpieApp.swift|guard identifier == BackgroundAudioFetcher.identifier else { return completionHandler() }
App/Screens/Shared/Artwork.swift|private func gatedTransport(_ gate: OfflineGate) -> HTTPTransport {
App/Screens/Shared/Artwork.swift|private nonisolated static let transport: HTTPTransport =
App/Screens/Shared/Artwork.swift|return GatedTransport(raw, gate: gate, role: .main)
App/Screens/Shared/Artwork.swift|URLSessionTransport(timeout: 20, session: SameOriginRedirects.session(configuration: sessionConfiguration))
App/Screens/Shared/Artwork.swift|var transportForTesting: HTTPTransport?
OGEOF
  og_want_mention=$(sort "$og_root/og_want_mention")
  og_same "a session, transport or fetcher named in App/ off the offline gate's pinned lines" \
    "$(og_lines '(^|[^A-Za-z0-9_])(URLSession|[A-Z][A-Za-z0-9_]*(Transport|Fetcher))([^A-Za-z0-9_]|$)|SameOriginRedirects[[:space:]]*\.[[:space:]]*session' App)" "$og_want_mention"
  # The same for constructions in the package.
  cat > "$og_root/og_want_make" <<'OGEOF'
Packages/MagpieKit/Sources/AurralKit/AurralOpenTransport.swift|static let session = URLSession(configuration: sessionConfiguration(), delegate: NoRedirects.shared, delegateQueue: nil)
Packages/MagpieKit/Sources/AurralKit/PreviewResolver.swift|public static func defaultTransport() -> HTTPTransport { AurralOpenTransport() }
Packages/MagpieKit/Sources/MagpieCore/HTTPTransport.swift|session: URLSession = SameOriginRedirects.session(configuration: URLSessionTransport.defaultConfiguration())) {
Packages/MagpieKit/Sources/MagpieCore/LrcLibTransport.swift|static let session = URLSession(configuration: sessionConfiguration(), delegate: NoRedirects.shared, delegateQueue: nil)
Packages/MagpieKit/Sources/MagpieCore/OutsideArt.swift|private static let shared = URLSession(configuration: configuration, delegate: OutsideArtRedirects.shared,
Packages/MagpieKit/Sources/MagpieCore/OutsideArt.swift|session = URLSession(configuration: configuration, delegate: OutsideArtRedirects.shared, delegateQueue: nil)
Packages/MagpieKit/Sources/MagpieCore/RedirectPolicy.swift|URLSession(configuration: configuration, delegate: shared, delegateQueue: nil)
Packages/MagpieKit/Sources/MagpieTestSupport/SharedLoginTransport.swift|public init(inner: HTTPTransport = URLSessionTransport(), lifetime: TimeInterval = 10 * 60,
OGEOF
  og_want_make=$(sort "$og_root/og_want_make")
  og_same "a transport or session made in the package off its pinned lines" \
    "$(og_lines '(^|[^A-Za-z0-9_])([A-Z][A-Za-z0-9_]*(Transport|Fetcher)|URLSession)([[:space:]]*\.init)?[[:space:]]*\(|defaultTransport[[:space:]]*\(|URLSession[[:space:]]*\.shared|SameOriginRedirects[[:space:]]*\.session[[:space:]]*\(' Packages/MagpieKit/Sources)" "$og_want_make"
  # SN11: the other ways out (images, media, web, sockets, reflection, contents-of reads), with or without `.init`,
  # pinned in App/ and in the package (Playback's player lines are the package's exception).
  og_ways='(AsyncImage|AVURLAsset|AVAsset|AV[A-Za-z]*Player|AVPlayerItem|NWConnection|SFSafariViewController|Mirror|WKWebView)([[:space:]]*\.init)?[[:space:]]*\(|WKWebView|(Data|String|NSData)([[:space:]]*\.init)?[[:space:]]*\([[:space:]]*contentsOf:'
  cat > "$og_root/og_want_ways_app" <<'OGEOF'
App/AppModel+AurralFeeds.swift|guard let url = fileURL, let data = try? Data(contentsOf: url), data.count <= Self.maxBytes,
App/Hub/AppModel+HubMove.swift|guard let data = try? Data(contentsOf: url), data.count <= 4 * 1024 * 1024,
App/Hub/HubConnectionStore.swift|var customMirror: Mirror { Mirror(self, children: ["": Redactor.sanitize(base), "": username]) }
App/AppModel+AurralFeeds.swift|let data = try? Data(contentsOf: url), data.count < 64 * 1024,
App/AppModel+AurralFeeds.swift|let data = try? Data(contentsOf: url), data.count < 64 * 1024,
App/Artwork/ArtworkDiskCache.swift|return try? Data(contentsOf: url)
App/AudioMuseConnectionStore.swift|var customMirror: Mirror { Mirror(self, children: [:]) }
App/AurralConnectionStore.swift|var customMirror: Mirror { Mirror(self, children: ["": Redactor.sanitize(base), "": username]) }
App/Downloads/DownloadManager.swift|let data = try Data(contentsOf: fetched.file)
App/Downloads/DownloadManager.swift|try await AVURLAsset(url: $0).load(.isPlayable)
App/Downloads/DownloadManager+Removal.swift|data = try Data(contentsOf: url)
App/LibrarySwitchJournal.swift|do { data = try Data(contentsOf: url) } catch {
App/LidarrConnectionStore.swift|var customMirror: Mirror { Mirror(self, children: ["": Redactor.sanitize(base)]) }
App/Network/NWBrowserLocalNetworkProber.swift|let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
App/Playback/RecentSongMemory.swift|guard let data = try? Data(contentsOf: url), data.count <= HomeShelfCache.maxBytes,
App/Screens/Artist/LidarrTopSongs.swift|guard let data = try? Data(contentsOf: url), data.count <= Self.maxBytes,
App/Screens/Artist/PopularSongs.swift|guard let data = try? Data(contentsOf: url), data.count <= Self.maxBytes,
App/Screens/Discover/DiscoverSnapshotStore.swift|guard let data = try? Data(contentsOf: url) else { return nil }
App/Screens/Home/FlowPlaysStore.swift|guard let data = try? Data(contentsOf: url), data.count <= HomeShelfCache.maxBytes,
App/Screens/Home/HomeShelfCache.swift|guard let data = try? Data(contentsOf: url), data.count <= Self.maxBytes,
App/Screens/Home/QuickAccess.swift|guard let data = try? Data(contentsOf: url), data.count <= HomeShelfCache.maxBytes,
App/SlskdConnectionStore.swift|var customMirror: Mirror { Mirror(self, children: ["": Redactor.sanitize(base)]) }
OGEOF
  og_want_ways_app=$(sort "$og_root/og_want_ways_app")
  cat > "$og_root/og_want_ways_pkg" <<'OGEOF'
Packages/MagpieKit/Sources/AudioMuseKit/AudioMuseClient.swift|public var customMirror: Mirror { Mirror(self, children: [:]) }
Packages/MagpieKit/Sources/AudioMuseKit/AudioMuseSession.swift|nonisolated var customMirror: Mirror { Mirror(self, children: [:]) }
Packages/MagpieKit/Sources/AurralKit/AurralClient.swift|public var customMirror: Mirror { Mirror(self, children: ["": Redactor.sanitize(base)]) }
Packages/MagpieKit/Sources/HubKit/HubContract.swift|public var customMirror: Mirror { Mirror(self, children: ["": deviceId]) }
Packages/MagpieKit/Sources/HubKit/HubTransport.swift|public var customMirror: Mirror { Mirror(self, children: ["": Redactor.sanitize(base)]) }
Packages/MagpieKit/Sources/AurralKit/AurralImageProxy.swift|guard let file, let data = try? Data(contentsOf: file), data.count <= 4 * 1024 * 1024,
Packages/MagpieKit/Sources/AurralKit/AurralSession.swift|public var customMirror: Mirror { Mirror(self, children: ["": user.username]) }
Packages/MagpieKit/Sources/LidarrKit/LocalFile.swift|read: (URL) throws -> Data = { try Data(contentsOf: $0) }) throws -> T {
Packages/MagpieKit/Sources/MagpieCore/AtomicFile.swift|return try JSONDecoder().decode(type, from: Data(contentsOf: url))
Packages/MagpieKit/Sources/MagpieCore/OutsideArtCache.swift|guard let data = try? Data(contentsOf: file), !data.isEmpty, data.count <= OutsideArtPolicy.maxBytes else { return nil }
Packages/MagpieKit/Sources/MagpieCore/OutsideArt.swift|guard let url = tableURL, let data = try? Data(contentsOf: url), data.count <= 16 * 1024,
Packages/MagpieKit/Sources/MagpieTestSupport/SharedLoginTransport.swift|guard let salt = try? Data(contentsOf: file), salt.count == 32 else { throw URLError(.cannotOpenFile) }
Packages/MagpieKit/Sources/MagpieTestSupport/SharedLoginTransport.swift|if let salt = try? Data(contentsOf: file), salt.count == 32 { return salt }
Packages/MagpieKit/Sources/MagpieTestSupport/SharedLoginTransport.swift|let kept = try? Data(contentsOf: file) {
Packages/MagpieKit/Sources/Playback/AVQueueEngine.swift|let item = AVPlayerItem(url: entry.url)
Packages/MagpieKit/Sources/Playback/AVQueueEngine.swift|player = AVQueuePlayer()
Packages/MagpieKit/Sources/Playback/AVQueueEngine.swift|private(set) var player = AVQueuePlayer()
Packages/MagpieKit/Sources/Playback/Preview/AVPreviewEngine.swift|let player = try AVAudioPlayer(data: data)
Packages/MagpieKit/Sources/Playback/ScrobbleQueue.swift|return try Data(contentsOf: url)
Packages/MagpieKit/Sources/Playback/Storage/AudioStore.swift|read: { try Data(contentsOf: $0) })
Packages/MagpieKit/Sources/Playback/Storage/PartialDownloads.swift|guard let data = try? Data(contentsOf: url(key, "")) else { return nil }
Packages/MagpieKit/Sources/Playback/Storage/PartialDownloads.swift|public func resumeData(_ key: String) -> Data? { try? Data(contentsOf: url(key, "")) }
Packages/MagpieKit/Sources/Requests/FindCleanup.swift|do { data = try Data(contentsOf: fileURL) } catch { throw RequestStoreError.unavailable }
Packages/MagpieKit/Sources/Requests/PendingPlaylistAdd.swift|do { data = try Data(contentsOf: fileURL) } catch { throw RequestStoreError.unavailable }
Packages/MagpieKit/Sources/Requests/RequestStore.swift|do { data = try Data(contentsOf: fileURL) } catch { throw RequestStoreError.unavailable }
Packages/MagpieKit/Sources/Requests/RunnerState.swift|do { data = try Data(contentsOf: url) } catch {
Packages/MagpieKit/Sources/Requests/SinglesSwitch.swift|do { data = try Data(contentsOf: fileURL) } catch { throw RequestStoreError.unavailable }
Packages/MagpieKit/Sources/Requests/SinglesSwitch.swift|guard let url = lostURL, let data = try? Data(contentsOf: url),
Packages/MagpieKit/Sources/TVCore/Discover/TVSavedAurral.swift|public var customMirror: Mirror { Mirror(self, children: ["": Redactor.sanitize(base), "": username]) }
OGEOF
  og_want_ways_pkg=$(sort "$og_root/og_want_ways_pkg")
  og_same "a media, web, socket, reflection or contents-of read in App/ off its pinned lines" "$(og_lines "$og_ways" App)" "$og_want_ways_app"
  og_same "a media, web, socket, reflection or contents-of read in the package off its pinned lines" \
    "$(og_lines "$og_ways" Packages/MagpieKit/Sources)" "$og_want_ways_pkg"
  # SN14: no transport type (protocols too), even with its conformance on the next line, and no alias, in App/.
  og_join=$(cd "$og_root" && find App -name '*.swift' -exec perl -0777 -pe 's/([:,])\n[ \t]*/$1 /g' {} + |
            grep -E '(^|[[:space:]])(struct|class|actor|enum|extension|protocol)[[:space:]][^{]*HTTPTransport' || true)
  og_same "an HTTP transport type declared in App/" "$og_join" ""
  og_same "a transport, session or fetcher aliased in App/" "$(og_lines 'typealias[^=]*=.*(Transport|URLSession[^A-Za-z]|URLSession$|Fetcher)' App)" ""
  # SN12: Artwork's session is private, reached only through its gated accessor.
  og_once "$og_art" '    private nonisolated static let transport: HTTPTransport =' &&
    og_once "$og_art" '        return GatedTransport(raw, gate: gate, role: .main)' ||
    { echo "G1: $og_art: the artwork session isn't private behind its gated accessor" >&2; bad=1; }
  og_same "ArtworkCache's session named from outside it" \
    "$(og_lines 'ArtworkCache([[:space:]]*\.[[:space:]]*self)?[[:space:]]*\.[[:space:]]*transport([^A-Za-z0-9_]|$)' App)" ""
  og_same "ArtworkCache's session used off its gated accessor" \
    "$(og_lines '(Self|self)[[:space:]]*\.[[:space:]]*transport([^A-Za-z0-9_]|$)' "$og_art")" "$og_art|var raw = Self.transport"
  # SN2: a default transport parameter, under any name and as `any HTTPTransport`, only on these lines.
  cat > "$og_root/og_want_defaults" <<'OGEOF'
App/AppModel.swift|previewTransport: HTTPTransport? = nil,
App/AppModel.swift|probeTransport: HTTPTransport = URLSessionTransport(timeout: 6),
App/AppModel.swift|transport: HTTPTransport = URLSessionTransport(),
App/AppModel+OutsideArt.swift|var outside: HTTPTransport = OutsideArtTransport()
Packages/MagpieKit/Sources/MagpieTestSupport/SharedLoginTransport.swift|public init(inner: HTTPTransport = URLSessionTransport(), lifetime: TimeInterval = 10 * 60,
OGEOF
  og_want_defaults=$(sort "$og_root/og_want_defaults")
  og_same "a default transport parameter in product code" \
    "$(og_lines '(^|[(,])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*:[[:space:]]*(any[[:space:]]+)?HTTPTransport\??[[:space:]]*=' App Packages/MagpieKit/Sources)" "$og_want_defaults"
  # One gate, set in one place (SN13: a reference to setMode counts too); reconnects hold it in balanced pairs.
  og_same "an offline gate made elsewhere" "$(og_lines 'OfflineGate[[:space:]]*(\.init)?[[:space:]]*\(' App Packages/MagpieKit/Sources)" \
    "$og_model|@ObservationIgnored let offlineGate = OfflineGate()"
  og_same "the offline gate's mode set elsewhere" "$(og_lines '\.[[:space:]]*setMode([^A-Za-z0-9_]|$)' App)" \
    "App/AppModel+Offline.swift|offlineGate.setMode(forced ? .manual : offline ? .automatic : .open)"
  og_once App/AppModel+Offline.swift '        offlineGate.setMode(forced ? .manual : offline ? .automatic : .open)' ||
    { echo "G1: App/AppModel+Offline.swift: the offline gate's wiring changed" >&2; bad=1; }
  [ "$(og_lines 'beginReconnect[[:space:]]*\(' App | grep -c .)" = "$(og_lines 'endReconnect[[:space:]]*\(' App | grep -c .)" ] ||
    { echo "G1: the offline gate's reconnect hold isn't balanced (beginReconnect vs endReconnect)" >&2; bad=1; }
  og_same "the offline gate's reconnect hold off its pinned lines" "$(og_lines '(begin|end)Reconnect([^A-Za-z0-9_]|$)' App)" \
    "$(printf '%s\n' "App/AppModel+Offline.swift|gate.beginReconnect()" "App/AppModel+Offline.swift|gate.beginReconnect()" \
      "App/AppModel+Offline.swift|gate.endReconnect()" "App/AppModel+Offline.swift|gate.endReconnect()" | sort)"
  # The kept transports are assigned once each; in `init` the parameters are named only on these lines.
  { [ "$(grep -cE '^[[:space:]]*self\.(transport|probeTransport|previewTransport)[[:space:]]*=' "$og_root/$og_model")" = 3 ] &&
    og_once "$og_model" '        self.transport = gatedTransport'; } ||
    { echo "G1: $og_model: a kept transport assigned other than once, from the gate" >&2; bad=1; }
  og_same "$og_model: init names an ungated transport" \
    "$(awk '/^    init\(store: any SessionStoring/,/^    isolated deinit/' "$og_root/$og_model" |
       grep -E '(^|[^.A-Za-z0-9_])(transport|probeTransport|previewTransport)([^A-Za-z0-9_]|$)' | sed -E 's/^[[:space:]]+//' | sort)" \
    "$(printf '%s\n' \
      'transport: HTTPTransport = URLSessionTransport(),' \
      'probeTransport: HTTPTransport = URLSessionTransport(timeout: 6),' \
      'previewTransport: HTTPTransport? = nil,' \
      'let mainHub = HubTransport(transport), probeHub = HubTransport(probeTransport)' \
      'self.injectedTransportForTesting = transport' \
      'listenBrainz: { [tokenStore, transport = gatedTransport, listenBrainzLimiter, hubBox] in' \
      'tokenStore.load().map { ListenBrainzClient(transport: transport, token: $0, limiter: listenBrainzLimiter,' \
      'let previewHub = HubTransport(previewTransport ?? PreviewResolver.defaultTransport())' | sort)"
  # The gate itself: `inner` private (its test peek Debug-only, used by no product code), asked before both sends, sent
  # only those two ways, manual refuses everything, and automatic's rule is exactly these lines, each once.
  for want in '    private let inner: HTTPTransport' '        case .manual: return false' \
              '            guard role != .outside, let url = request.url else { return false }' \
              '            if isBarePing(request, url: url) { return true }' \
              '            return role == .main && reconnecting && url == loginURL && isLogin(request, url: url)' \
              '            if ok, s.mode == .automatic, let url = request.url, url == s.loginURL { s.loginURL = nil }' \
              '    public var innerForTesting: HTTPTransport { inner }'; do
    og_once "$og_gate" "$want" || { echo "G1: $og_gate: the gate's rule changed (not exactly once: $want)" >&2; bad=1; }
  done
  [ "$(grep -cE '(^|[^A-Za-z0-9_])inner([^A-Za-z0-9_]|$)' "$og_root/$og_gate")" = 6 ] ||
    { echo "G1: $og_gate: the inner transport is named off its six lines" >&2; bad=1; }
  awk '/^    #if DEBUG$/{d=1} /^    #endif$/{d=0} /innerForTesting/ && !d {exit 1}' "$og_root/$og_gate" ||
    { echo "G1: $og_gate: the test peek at the inner transport outside #if DEBUG" >&2; bad=1; }
  og_same "the gate's inner transport peeked at by product code" "$(og_lines 'innerForTesting' App Packages/MagpieKit/Sources | grep -v "^$og_gate|" || true)" ""
  [ "$(grep -cxF '        guard gate.admit(request, role: role) else { throw URLError(.notConnectedToInternet) }' "$og_root/$og_gate")" = 2 ] ||
    { echo "G1: $og_gate: a gated send no longer asks the gate first" >&2; bad=1; }
  [ "$(grep -cE 'inner[[:space:]]*\.[[:space:]]*send[[:space:]]*\(' "$og_root/$og_gate")" = 2 ] ||
    { echo "G1: $og_gate: the inner transport is sent more than its two ways" >&2; bad=1; }
  # Round 29 E1 (owner, 2026-11-23, D381): the gate's allowances name the active library's addresses, set in one place
  # from the session (never a fixed address), and Aurral only's connect is let out only while its reconnect runs.
  for want in '            if let libraryBases, !libraryBases.contains(where: { isOnLibrary(url, base: $0) }) { return false }' \
              '            if role == .main, reconnecting, aurralConnect, isAurralConnect(request, url: url) { return true }' \
              '            if $0.reconnects == 0 { $0.loginURL = nil; $0.aurralConnect = false }'; do
    og_once "$og_gate" "$want" || { echo "G1: $og_gate: the library-address rule changed (D381; not exactly once: $want)" >&2; bad=1; }
  done
  og_same "the offline gate's library addresses set off the session (D381)" "$(og_lines 'setLibraryBases[[:space:]]*\(' App)" \
    "$og_model|offlineGate.setLibraryBases(session.map { \$0.endpoint.bases })"
  og_same "Aurral only's connect allowance off the reconnect's login (D381)" "$(og_lines 'permitAurralConnect[[:space:]]*\(' App)" \
    "App/AppModel+Offline.swift|if client.flavour.isAurral { offlineGate.permitAurralConnect() }"
  # Round 29 E1 (D379; fix round 1): a library switch deletes only after its journal was saved. The journal is saved on
  # one line (`saveLibrarySwitchJournal`); the per-scope erase is called once, in the switch's finish; the finish only
  # from `runLibrarySwitch`; that only from a switch (after its journal's save succeeded: a library switch, an Aurral
  # account switch), the launch's resume (a journal read back) and Try Again (the failed or read-back journal).
  e1_switch="App/AppModel+LibrarySwitch.swift"
  e1_source="App/AppModel+LibrarySource.swift"
  og_same "the switch journal saved off its one line (D379)" "$(og_lines 'journal[[:space:]]*\.[[:space:]]*save[[:space:]]*\(' App)" \
    "$e1_switch|try librarySource.journal.save(journal)"
  og_same "a scope's downloads erased off the switch's finish (D379)" "$(og_lines 'AudioStore[[:space:]]*\.[[:space:]]*eraseScope[[:space:]]*\(' App)" \
    "$e1_switch|try await Task.detached { try AudioStore.eraseScope(root: root, scope: scope) }.value"
  og_same "the switch's finish called off its one line (D379)" "$(og_lines 'finishLibrarySwitch[[:space:]]*\(' App | grep -v '|func finishLibrarySwitch(')" \
    "$e1_switch|try await finishLibrarySwitch(journal)"
  og_same "a switch run off its pinned lines (D379)" "$(og_lines 'runLibrarySwitch[[:space:]]*\(' App | grep -v '|func runLibrarySwitch(')" \
    "$(printf '%s\n' "$e1_switch|return await runLibrarySwitch(journal, kind: .changing)" \
      "$e1_source|return await runLibrarySwitch(journal, kind: .changing)" \
      "$e1_switch|_ = await self.runLibrarySwitch(journal, kind: .resuming)" \
      "$e1_switch|_ = await runLibrarySwitch(journal, kind: librarySource.finishingKind)" | sort)"
  for e1_fn in "$e1_switch|switchLibrary" "$e1_source|switchAurralAccount"; do
    e1_order=$(awk -v fn="^    func ${e1_fn#*|}\\\\(" '$0 ~ fn {f=1} f && /guard saveLibrarySwitchJournal\(journal\) else/{print "save"} f && /runLibrarySwitch\(journal/{print "run"; exit}' "$og_root/${e1_fn%%|*}" | tr '\n' ' ')
    [ "$e1_order" = "save run " ] || { echo "G1: ${e1_fn%%|*}: ${e1_fn#*|} deletes before its journal is saved (D379): $e1_order" >&2; bad=1; }
  done
  e1_resume=$(awk '/^    func resumeLibrarySwitchIfNeeded\(/{f=1} f && /case \.journal\(let journal\):/{print "read"} f && /runLibrarySwitch\(journal/{print "run"; exit}' "$og_root/$e1_switch" | tr '\n' ' ')
  [ "$e1_resume" = "read run " ] || { echo "G1: $e1_switch: the launch finishes a switch without its journal (D379): $e1_resume" >&2; bad=1; }
fi

if [ -z "${G1_SRC:-}" ]; then
  # Round 29 E3 (owner, 2026-11-23, Q4; D389, D380): in Aurral only, Navidrome hears only the favourite mirror (its
  # lookups and its star or unstar). Read on the stripped copy of the tree made above (comments and strings removed):
  #   - the mirror's Navidrome client (`mirrorNavidromeClient`, the only Navidrome client in Aurral only) is named only
  #     where E1 makes it and on the mirror's one line;
  #   - a star or unstar is sent only on six lines: the library session's three in AppModel+Favourites.swift (through
  #     `request`: Aurral's `/rest` in Aurral only, Navidrome in Navidrome (with Aurral)) and the mirror's three in
  #     AppModel+FavouriteMirror.swift;
  #   - the mirror's send is called once, after the pair (marked "sending") was saved (M6's rule).
  e3_mirror="App/AppModel+FavouriteMirror.swift" e3_fav="App/AppModel+Favourites.swift"
  e3_same() {   # $1 what, $2 have, $3 want
    [ "$2" = "$3" ] || { echo "G1: $1 (D389): $(diff <(printf '%s\n' "$3") <(printf '%s\n' "$2") | grep -E '^[<>]' | head -3 | tr '\n' ' ')" >&2; bad=1; }
  }
  e3_same "the mirror's Navidrome client named off its two lines" \
    "$(og_lines 'mirrorNavidromeClient' App Packages/MagpieKit/Sources)" \
    "$(printf '%s\n' "App/AppModel+LibrarySource.swift|var mirrorNavidromeClient: NavidromeClient? {" \
      "$e3_mirror|guard favouriteMirrorCurrent(generation, scope: scope, account: account), let client = mirrorNavidromeClient" | sort)"
  e3_star=("$e3_fav|case .song(let id): on ? try await client.star(id: id) : try await client.unstar(id: id)"
           "$e3_fav|case .album(let id): on ? try await client.star(albumId: id) : try await client.unstar(albumId: id)"
           "$e3_fav|case .artist(let id): on ? try await client.star(artistId: id) : try await client.unstar(artistId: id)"
           "$e3_mirror|case .song: on ? try await client.star(id: id) : try await client.unstar(id: id)"
           "$e3_mirror|case .album: on ? try await client.star(albumId: id) : try await client.unstar(albumId: id)"
           "$e3_mirror|case .artist: on ? try await client.star(artistId: id) : try await client.unstar(artistId: id)")
  e3_same "a star or unstar sent off its six lines (Navidrome hears only the mirror in Aurral only)" \
    "$(og_lines '\.[[:space:]]*(un)?star[[:space:]]*\(' App Packages/MagpieKit/Sources | grep -v '^Packages/MagpieKit/Sources/MagpieTestSupport/')" \
    "$(printf '%s\n' "${e3_star[@]}" | sort)"
  e3_same "the mirror's send called off its one line" \
    "$(og_lines 'sendMirrorStar[[:space:]]*\(' App Packages/MagpieKit/Sources | grep -v '|private nonisolated static func sendMirrorStar(')" \
    "$e3_mirror|try await Self.sendMirrorStar(client, key.kind, target, wants)"
  e3_order=$(awk '/^    private func mirrorOne\(/{f=1} f && /guard current\(\), saveMirrorLedger\(\) else/{print "save"} f && /sendMirrorStar\(client/{print "send"; exit}' "$og_root/$e3_mirror" | tr '\n' ' ')
  [ "$e3_order" = "save send " ] || { echo "G1: $e3_mirror: the mirror sends to Navidrome before its pair is saved (D389): $e3_order" >&2; bad=1; }
fi

if [ -z "${G1_SRC:-}" ]; then
  # Round 32 C1 (owner, 2026-12-06, Q1; D429): iCloud's key-value store holds the settings snapshot only, and one file
  # touches it: MagpieTransfer/SettingsCloud.swift. Every other file, product or test, reaches it through the
  # `SettingsCloud` protocol (tests through `FakeSettingsCloud` or `MemorySettingsCloud`, never real iCloud). Read on the
  # raw files, so a mention in a string (`NSClassFromString`) or a comment counts too. Fix round 1 (security L3): any
  # `Ubiquitous` (a split string such as "NSUbiquitous" + "KeyValueStore" too) appears only in SettingsCloud.swift and
  # SettingsTransfer.swift, and the iCloud store is made on one line: SettingsTransfer.makeLaunchCloud's.
  c1_kvs="Packages/MagpieKit/Sources/MagpieTransfer/SettingsCloud.swift"
  c1_launch="App/Transfer/SettingsTransfer.swift"
  # Round 32 T4 fix round 1 (I3; D481): the Apple TV reads snapshots (never writes them); it makes the iCloud store on
  # one line of its own, TVSettingsModel.standardSnapshots, wrapped read-only in TVSettingsCloudSource.
  c1_tv="TV/Setup/TVSettingsOffer.swift"
  c1_tv_line="return TVSettingsCloudSource(cloud: UbiquitousSettingsCloud())   // Round 32 T4 (D481): read-only on the TV"
  # R32T01 fix round 1 (controller): the Apple TV's sources (TV/) are read too; the TV reaches iCloud only through
  # MagpieTransfer like the phone. `c1_roots` drops a root that isn't there (a selftest copy without one).
  c1_roots=()
  for d in App TV Packages/MagpieKit/Sources Packages/MagpieKit/Tests Tests; do [ -d "$d" ] && c1_roots+=("$d"); done
  c1_hits=$(grep -rlE --include='*.swift' 'NSUbiquitous|ubiquitousKeyValue' "${c1_roots[@]}" | sort -u || true)
  [ "$c1_hits" = "$c1_kvs" ] || {
    echo "G1: iCloud's key-value store named outside $c1_kvs (D429): $(echo $c1_hits)" >&2; bad=1; }
  c1_any=$(grep -rliE --include='*.swift' 'Ubiquitous' "${c1_roots[@]}" | sort -u || true)
  # The TV's file is expected only where the copy has it (a selftest copy without TV/).
  c1_tv_any=(); c1_tv_made=()
  [ -f "$c1_tv" ] && { c1_tv_any=("$c1_tv"); c1_tv_made=("$c1_tv|$c1_tv_line"); }
  [ "$c1_any" = "$(printf '%s\n' "$c1_launch" "$c1_kvs" ${c1_tv_any[@]+"${c1_tv_any[@]}"} | sort)" ] || {
    echo "G1: Ubiquitous named outside $c1_kvs, $c1_launch and $c1_tv (D429): $(echo $c1_any)" >&2; bad=1; }
  c1_made=$(grep -rnE --include='*.swift' 'UbiquitousSettingsCloud[[:space:]]*(\(|\.init)' \
    "${c1_roots[@]}" | sed -E 's/^([^:]+):[0-9]+:[[:space:]]*/\1|/' | sort || true)
  [ "$c1_made" = "$(printf '%s\n' "$c1_launch|case .iCloud: return UbiquitousSettingsCloud()" ${c1_tv_made[@]+"${c1_tv_made[@]}"} | sort)" ] || {
    echo "G1: the iCloud store is made off SettingsTransfer.makeLaunchCloud's and the TV's one line (D429): $(echo $c1_made)" >&2; bad=1; }
  # Round 32 T4 fix round 1 (I3; D481): a TV never publishes: nothing under TV/ publishes, withdraws or removes a
  # snapshot on a shelf, or writes to a settings store.
  if [ -d TV ]; then
    c1_tv_writes=$(grep -rnE --include='*.swift' '\.(publish|withdraw)\(|setData\(|[Ss]helf.*\.remove\(' TV || true)
    [ -z "$c1_tv_writes" ] || {
      echo "G1: the Apple TV writes a settings snapshot (D481): $(echo $c1_tv_writes)" >&2; bad=1; }
  fi
  grep -q 'store = NSUbiquitousKeyValueStore.default' "$c1_kvs" 2>/dev/null \
    || { echo "G1: $c1_kvs no longer holds the one key-value store (D429)" >&2; bad=1; }
  # Round 32 T0 (owner, 2026-12-06, PD10; D454): the Apple TV is never a writer. Nothing the TV app builds links a
  # write-capable or discovery module: LidarrKit, SlskdKit, Requests, MatchIndex, Search, ListenBrainzKit or CarPlayUI.
  # Round 33 A1 (owner, 2026-12-08, R4; D519): PD10 amended for Aurral alone: the TV links AurralKit, read only (its
  # Discover shows the user's flows and Aurral playlists), held to the read pin below (`a1_*`).
  # R32T01 fix round 1 (I1, M8, M9): pinned over everything the TV links, not just its own modules:
  #   - project.yml's MagpieTV target links only the modules on `pd10_modules` (a product off the list fails, so a new
  #     one is added here, and checked, on purpose) and names no forbidden product, target, framework or package (a
  #     trailing `# comment` too);
  #   - in Package.swift each listed module depends only on modules on the list, so nothing forbidden arrives
  #     transitively; each target's `dependencies: [ … ]` is read to its matching `]`, `.product(…)` entries included;
  #   - no file under TV/, Tests/MagpieTVTests, Tests/MagpieTVUITests, the Sources of each listed module, or any path
  #     in MagpieTV's `sources:` (the shared App files) imports a forbidden module (any spelling: `@testable`,
  #     `@_exported`, `import struct X.Y`).
  pd10_forbidden='LidarrKit|SlskdKit|Requests|MatchIndex|Search|ListenBrainzKit|CarPlayUI'
  # Round 43 I1 (D650): HubKit (MagpieCore only; it sends only the device's own sign-in and sign-out, pinned in R43 I1).
  pd10_modules='MagpieCore NavidromeKit Playback DesignSystem Browse TVCore MagpieTransfer AurralKit HubKit'
  pd10_import="^[[:space:]]*(@[_a-zA-Z]+[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|func|var|let|typealias)[[:space:]]+)?($pd10_forbidden)([[:space:].;]|$)"
  pd10_pkg="Packages/MagpieKit/Package.swift"
  # One target's dependency names: comments and `package: "…"` dropped, every quoted name inside the bracket-matched
  # `dependencies: [ … ]` of `.target(name: "<module>"` (up to the next target); MISSING when there is no such target.
  pd10_deps_of() {
    M="$1" perl -0777 -ne '
      s{//[^\n]*}{}g;
      my $m = $ENV{M};
      if (!/\.target\(\s*name:\s*"\Q$m\E"(.*?)(?=\.(?:testT|t)arget\(|\z)/s) { print "MISSING\n"; exit }
      my $body = $1;
      exit unless $body =~ /dependencies:\s*\[/g;
      my ($depth, $start, $list) = (1, pos($body), undef);
      while ($body =~ /([\[\]])/g) {
        $depth += $1 eq "[" ? 1 : -1;
        if ($depth == 0) { $list = substr($body, $start, pos($body) - 1 - $start); last }
      }
      $list = substr($body, $start) unless defined $list;
      $list =~ s/package:\s*"[^"]*"//g;
      print "$1\n" while $list =~ /"([^"]+)"/g;' "$pd10_pkg" 2>/dev/null || echo MISSING
  }
  pd10_dirs=()
  for d in TV Tests/MagpieTVTests Tests/MagpieTVUITests; do [ -d "$d" ] && pd10_dirs+=("$d"); done
  for m in $pd10_modules; do
    [ -d "Packages/MagpieKit/Sources/$m" ] && pd10_dirs+=("Packages/MagpieKit/Sources/$m")
    pd10_deps=$(pd10_deps_of "$m")
    if [ "$pd10_deps" = MISSING ]; then
      echo "G1: $pd10_pkg: no $m target to check (PD10)" >&2; bad=1; continue
    fi
    for dep in $pd10_deps; do
      if grep -qxE "$pd10_forbidden" <<< "$dep"; then
        echo "G1: $pd10_pkg: the $m target depends on a write-capable or discovery module (PD10): $dep" >&2; bad=1
      elif ! grep -qw -- "$dep" <<< "$pd10_modules"; then
        echo "G1: $pd10_pkg: the $m target depends on $dep, which isn't on the TV's module list in $0 (PD10)" >&2; bad=1
      fi
    done
  done
  if [ -f project.yml ] && grep -qE '^  MagpieTV:' project.yml; then
    # The MagpieTV target's block: from its line to the next two-space key (another target) or a top-level key.
    pd10_block=$(awk '/^  MagpieTV:/{f=1; next} f && (/^  [A-Za-z]/ || /^[A-Za-z]/){exit} f' project.yml)
    pd10_yml=$(grep -nE "(product|target|framework|package):[[:space:]]*\"?($pd10_forbidden)\"?[[:space:]]*(#.*)?$" <<< "$pd10_block" || true)
    [ -z "$pd10_yml" ] || { echo "G1: project.yml: the MagpieTV target links a write-capable or discovery module (PD10): $(tr '\n' ' ' <<< "$pd10_yml")" >&2; bad=1; }
    pd10_products=$(sed -nE 's/^[[:space:]]*(-[[:space:]]+)?product:[[:space:]]*"?([A-Za-z0-9_]+)"?[[:space:]]*(#.*)?$/\2/p' <<< "$pd10_block")
    [ -n "$pd10_products" ] || { echo "G1: project.yml: no MagpieTV product to check (PD10)" >&2; bad=1; }
    for p in $pd10_products; do
      grep -qw -- "$p" <<< "$pd10_modules" || {
        echo "G1: project.yml: the MagpieTV target links $p, which isn't on the TV's module list in $0 (PD10)" >&2; bad=1; }
    done
    # Every path MagpieTV compiles (`- path: X` or `- X` under `sources:`), so the shared App files are read too.
    pd10_srcs=$(awk '/^    sources:/{f=1; next} f && /^    [A-Za-z]/{exit} f' <<< "$pd10_block" \
      | sed -nE 's/^      -[[:space:]]+(path:[[:space:]]*)?"?([^"#[:space:]]+)"?.*$/\2/p')
    [ -n "$pd10_srcs" ] || { echo "G1: project.yml: no MagpieTV sources to check (PD10)" >&2; bad=1; }
    for src in $pd10_srcs; do
      if [ -e "$src" ]; then pd10_dirs+=("$src")
      else echo "G1: project.yml: the MagpieTV source $src isn't there to check (PD10)" >&2; bad=1; fi
    done
  fi
  if [ "${#pd10_dirs[@]}" -gt 0 ]; then
    pd10_hits=$(grep -rnE --include='*.swift' "$pd10_import" "${pd10_dirs[@]}" | sort -u || true)
    [ -z "$pd10_hits" ] || { echo "G1: the TV links a write-capable or discovery module (PD10): $(head -3 <<< "$pd10_hits" | tr '\n' ' ')" >&2; bad=1; }
  fi
  # Round 32 TV security fix round (H1, M2; D454): what the TV compiles never calls NavidromeKit's writes, and its
  # cover URLs (which carry the sign-in) never reach the disk.
  #   - TV/, Tests/MagpieTVTests, Tests/MagpieTVUITests, TVCore's and Browse's Sources and MagpieTV's `sources:` App
  #     files call none of star, unstar, createPlaylist, updatePlaylist, deletePlaylist, startScan, setRating,
  #     savePlayQueue or createShare;
  #   - a play is counted only by T4's counting (PD17): `.scrobble(` (product code) and `scrobble(songId:` (tests too,
  #     NavidromeKit's own write) only in TV/TVScrobbling.swift and TVCore's Plays/; a `func scrobble(` declaration
  #     (a Scrobbler conformance or fake) isn't a call;
  #   - no `AsyncImage(` and no `URLSession.shared` under TV/ (covers go through TVArtworkLoader: memory only, an
  #     ephemeral session with no URL cache or cookies).
  pd10_tv=()
  for d in TV Tests/MagpieTVTests Tests/MagpieTVUITests Packages/MagpieKit/Sources/TVCore Packages/MagpieKit/Sources/Browse; do
    [ -e "$d" ] && pd10_tv+=("$d")
  done
  for src in ${pd10_srcs:-}; do [ -e "$src" ] && pd10_tv+=("$src"); done
  if [ "${#pd10_tv[@]}" -gt 0 ]; then
    pd10_writes=$(grep -rnE --include='*.swift' '\.(star|unstar|createPlaylist|updatePlaylist|deletePlaylist|startScan|setRating|savePlayQueue|createShare)\(' "${pd10_tv[@]}" | sort -u || true)
    [ -z "$pd10_writes" ] || { echo "G1: the TV calls a music-server write (PD10): $(head -3 <<< "$pd10_writes" | tr '\n' ' ')" >&2; bad=1; }
    pd10_scrobbles=$( { grep -rnE --include='*.swift' 'scrobble\(songId:' "${pd10_tv[@]}" || true
                        grep -rnE --include='*.swift' '\.scrobble\(' "${pd10_tv[@]}" | grep -vE '^Tests/' || true; } \
      | grep -vE '^(TV/TVScrobbling\.swift|Packages/MagpieKit/Sources/TVCore/Plays/)' \
      | grep -vE '^[^:]+:[0-9]+:[[:space:]]*((public|private|fileprivate|internal|nonisolated)[[:space:]]+)*func[[:space:]]+scrobble\(' \
      | sort -u || true)
    [ -z "$pd10_scrobbles" ] || { echo "G1: the TV counts a play outside TV/TVScrobbling.swift and TVCore's Plays/ (PD10, PD17): $(head -3 <<< "$pd10_scrobbles" | tr '\n' ' ')" >&2; bad=1; }
  fi
  if [ -d TV ]; then
    pd10_disk=$(grep -rnE --include='*.swift' 'AsyncImage\(|URLSession\.shared' TV | sort -u || true)
    [ -z "$pd10_disk" ] || { echo "G1: a TV cover could reach the disk: AsyncImage or URLSession.shared under TV/ (PD10, PD12): $(head -3 <<< "$pd10_disk" | tr '\n' ' ')" >&2; bad=1; }
  fi
  # Round 33 A1 (owner, 2026-12-08, R4; D519): AurralKit on the TV is read only. Over everything the TV compiles
  # (`pd10_tv`: TV/, the TV tests, TVCore's and Browse's Sources, MagpieTV's App `sources:`), read as code: string
  # literals emptied but their interpolations `\(…)` / `\#(…)` kept as code, `//` and (nested) `/* */` comments dropped,
  # backticks dropped (A1 fix round 1, security S-M1):
  #   - `AurralClient` and `AurralSession` are named in one file only, TV/Aurral/TVAurral.swift: the one place the TV
  #     makes an Aurral client and calls it;
  #   - no AurralClient member off the read allow-list (`a1_reads`: signing in and out of the session, `health`,
  #     `status`: exactly what the run-time guard lets through; fix round 2, m2) is called or referenced, as `.name` or
  #     `name(`. The members are read from AurralKit's own sources: every func (its name on the next line too), every
  #     `async`/`throws` var and every closure-typed let/var, of `struct AurralClient` and its extensions (also spelt
  #     `AurralKit.AurralClient`) that another module can call (public, or `package`, or plain in a `public extension`;
  #     attributes such as `@available(…)` read past) (fix rounds 1 and 2, S-L2, m1), so one added later is refused on the
  #     TV until it is listed here, on purpose; a subscript there, or a typealias of AurralClient in AurralKit, fails the
  #     pin until it is handled. The internal `ok` is refused as a member everywhere, and
  #     `ok` and `send` dotted or bare in the one Aurral file (fix round 1, S-L1: reachable only with `@testable`, which is refused too);
  #   - no `@testable import AurralKit` (fix round 1, S-L1);
  #   - AurralKit's other senders aren't named at all: `PreviewResolver`, `AurralImageProxy` (no image proxy on the TV:
  #     covers come from the music server, D454) and `AurralOpenTransport`;
  #   - fix round 1 (S-M3): every client the one file makes is given `TVAurralReadOnlyTransport(…)` (no other
  #     `transport:` argument there), whose allowed calls are exactly these pairs and whose two sends both check.
  # Round 34 D1 (owner, 2026-12-08; proposed D527): one more read, `bootstrap` (`GET api/health/bootstrap`: the contract
  # and the user, so the TV tells Aurral's playlists apart as the phone does, D361), on the allow-list and in the guard;
  # and the music server's native playlist list (`nativePlaylists`, read only, D360) is named on the TV in one file only,
  # TV/TVModel.swift, where it is handed to Discover.
  a1_file='TV/Aurral/TVAurral.swift'
  a1_guard='TV/Aurral/TVAurralReadOnlyTransport.swift'
  a1_reads='signIn|logout|health|bootstrap|status'
  a1_native_file='TV/TVModel.swift'
  a1_methods=$(perl -0777 -ne '
    while (/(public\s+extension\s+(?:AurralKit\s*\.\s*)?AurralClient\b|extension\s+(?:AurralKit\s*\.\s*)?AurralClient\b|public\s+struct\s+AurralClient\b)[^{]*\{/g) {
      my ($decl, $depth, $start, $body) = ($1, 1, pos($_), "");
      my $publicExt = $decl =~ /^public\s+extension/ ? 1 : 0;
      while (/([{}])/g) { $depth += $1 eq "{" ? 1 : -1; if ($depth == 0) { $body = substr($_, $start, pos($_) - 1 - $start); last } }
      my $attrs = q{(?:@\w+(?:\([^()\n]*(?:\([^()\n]*\)[^()\n]*)*\))?[ \t]+)*};
      my $mods = q{((?:(?:public|package|private|fileprivate|internal|nonisolated|static|class|mutating|override|final|dynamic)(?:\([^)]*\))?[ \t]+)*)};
      while ($body =~ /^[ \t]*$attrs$mods(?:func\s+(\w+)|var[ \t]+(\w+)[^{\n]*\{\s*get\s+(?:async|throws)|(?:let|var)[ \t]+(\w+)[ \t]*:[^=\n{]*->|(subscript)\b)/mg) {
        my ($m, $name) = ($1, $2 // $3 // $4 // "__subscript__");
        my $visible = $m =~ /\b(public|package)\b/ ? 1 : $m =~ /\b(private|fileprivate|internal)\b/ ? 0 : $publicExt;
        print "$name\n" if $visible;
      }
    }' Packages/MagpieKit/Sources/AurralKit/*.swift 2>/dev/null | sort -u)
  a1_forbidden=$(grep -vxE "$a1_reads|__subscript__" <<< "$a1_methods" | paste -sd '|' - || true)
  if [ -z "$a1_forbidden" ] || ! grep -qx 'downloadFlow' <<< "$a1_methods"; then
    echo "G1: couldn't read AurralClient's methods from AurralKit to pin the TV's Aurral reads (PD10, D519)" >&2; bad=1
  elif grep -qx '__subscript__' <<< "$a1_methods"; then
    echo "G1: AurralClient has a subscript the TV's Aurral pin can't check (PD10, D519)" >&2; bad=1
  elif a1_alias=$(grep -nE 'typealias[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*(<[^>]*>)?[[:space:]]*=[[:space:]]*(AurralKit[[:space:]]*\.[[:space:]]*)?AurralClient\b' \
                    Packages/MagpieKit/Sources/AurralKit/*.swift 2>/dev/null) && [ -n "$a1_alias" ]; then
    echo "G1: a typealias of AurralClient in AurralKit hides its members from the TV's Aurral pin (PD10, D519): $(head -1 <<< "$a1_alias")" >&2; bad=1
  elif [ "${#pd10_tv[@]}" -gt 0 ]; then
    # One Swift file as code, "path:line:code" (strings emptied, interpolations kept, comments and backticks dropped).
    a1_strip='
local $/; my $src = <STDIN>; my $file = $ARGV[0]; my ($out, $i, $n) = ("", 0, length $src);
my @stack = (["code", 0]);
while ($i < $n) {
  my $top = $stack[-1]; my $c = substr($src, $i, 1);
  if ($top->[0] eq "code") {
    if (substr($src, $i, 2) eq "//") { my $j = index($src, "\n", $i); $i = $j < 0 ? $n : $j; next }
    if (substr($src, $i, 2) eq "/*") {
      my $d = 1; $i += 2;
      while ($i < $n && $d > 0) {
        if (substr($src, $i, 2) eq "/*") { $d++; $i += 2; next }
        if (substr($src, $i, 2) eq "*/") { $d--; $i += 2; next }
        $out .= "\n" if substr($src, $i, 1) eq "\n"; $i++;
      }
      next;
    }
    if ($c eq "#" || $c eq "\"") {
      my ($j, $h) = ($i, 0);
      while ($j < $n && substr($src, $j, 1) eq "#") { $h++; $j++ }
      if ($j < $n && substr($src, $j, 1) eq "\"") {
        my $ml = substr($src, $j, 3) eq "\"\"\"" ? 1 : 0;
        $i = $j + ($ml ? 3 : 1); push @stack, ["str", $h, $ml]; $out .= "\"\""; next;
      }
    }
    if ($c eq "(") { $top->[1]++ }
    if ($c eq ")") {
      if ($top->[1] == 0 && @stack > 1) { pop @stack; $i++; $out .= ")"; next }
      $top->[1]--;
    }
    $out .= $c; $i++; next;
  }
  my ($h, $ml) = ($top->[1], $top->[2]);
  my $close = ($ml ? "\"\"\"" : "\"") . ("#" x $h);
  if (substr($src, $i, length $close) eq $close) { pop @stack; $i += length $close; next }
  my $esc = "\\" . ("#" x $h);
  if (substr($src, $i, length $esc) eq $esc) {
    my $k = $i + length $esc;
    if (substr($src, $k, 1) eq "(") { push @stack, ["code", 0]; $out .= " ("; $i = $k + 1; next }
    $i = $k + 1; next;
  }
  $out .= "\n" if $c eq "\n"; $i++;
}
$out =~ tr/\x60//d;
my $ln = 0;
for my $line (split /\n/, $out, -1) { $ln++; print "$file:$ln:$line\n" if $line =~ /\S/ }
'
    a1_code=$(find "${pd10_tv[@]}" -name '*.swift' -type f 2>/dev/null | sort -u | while IFS= read -r f; do
      perl -e "$a1_strip" "$f" < "$f"
    done)
    a1_named=$(grep -E '\bAurral(Client|Session)\b' <<< "$a1_code" | grep -vE "^$a1_file:" || true)
    [ -z "$a1_named" ] || { echo "G1: the TV makes or calls an Aurral client outside $a1_file (PD10, D519): $(head -3 <<< "$a1_named" | tr '\n' ' ')" >&2; bad=1; }
    a1_calls=$( { grep -E "(\.[[:space:]]*($a1_forbidden)\b)|(\b($a1_forbidden)[[:space:]]*\()" <<< "$a1_code" || true
                  grep -E '\.[[:space:]]*ok\b' <<< "$a1_code" | grep -vE '\b[Ss]elf[[:space:]]*\.[[:space:]]*ok\b' || true
                  grep -E "^$a1_file:" <<< "$a1_code" | grep -E '(\.[[:space:]]*(ok|send)\b)|(\b(ok|send)[[:space:]]*\()' || true; } | sort -u)
    [ -z "$a1_calls" ] || { echo "G1: the TV calls an Aurral method off its read allow-list (PD10, D519: $a1_reads): $(head -3 <<< "$a1_calls" | tr '\n' ' ')" >&2; bad=1; }
    # Round 34 D1: the native playlist list (a read) only where TVModel hands it to Discover.
    a1_native=$(grep -E '\bnativePlaylists\b' <<< "$a1_code" | grep -vE "^$a1_native_file:" || true)
    [ -z "$a1_native" ] || { echo "G1: the TV reads the music server's native playlist list outside $a1_native_file (PD10, D519, R34 D1): $(head -3 <<< "$a1_native" | tr '\n' ' ')" >&2; bad=1; }
    # R34D1 fix round 1 (F4, security M1): the TV's bootstrap read never notes a contract in the session (the session
    # spells renamed routes by it): every `bootstrap(` in the one Aurral file passes `notingContract: false`.
    a1_bootstrap=$(grep -E "^$a1_file:" <<< "$a1_code" | grep -E '\bbootstrap[[:space:]]*\(' \
      | grep -vE '\bbootstrap[[:space:]]*\([[:space:]]*notingContract[[:space:]]*:[[:space:]]*false[[:space:]]*\)' \
      | grep -vE 'func[[:space:]]+bootstrap[[:space:]]*\([[:space:]]*\)' || true)
    [ -z "$a1_bootstrap" ] || { echo "G1: the TV reads Aurral's bootstrap without notingContract: false (PD10, D519, R34 D1): $(head -3 <<< "$a1_bootstrap" | tr '\n' ' ')" >&2; bad=1; }
    a1_testable=$(grep -E '@testable[[:space:]]+import[[:space:]]+AurralKit\b' <<< "$a1_code" || true)
    [ -z "$a1_testable" ] || { echo "G1: the TV reaches AurralKit's internals through @testable (PD10, D519): $(head -3 <<< "$a1_testable" | tr '\n' ' ')" >&2; bad=1; }
    a1_senders=$(grep -E '\b(PreviewResolver|AurralImageProx(y|ies)|AurralOpenTransport)\b' <<< "$a1_code" || true)
    [ -z "$a1_senders" ] || { echo "G1: the TV names an Aurral sender other than its read client (PD10, D519): $(head -3 <<< "$a1_senders" | tr '\n' ' ')" >&2; bad=1; }
    # Fix round 2 (N1): no regex literal anywhere the TV compiles (the tokenizer above doesn't read them, and a quote
    # inside one would hide the code after it): `#/…/#`, and a bare `/…/` where an expression starts.
    a1_regex=$(find "${pd10_tv[@]}" -name '*.swift' -type f 2>/dev/null | sort -u | while IFS= read -r f; do
      perl -ne 'next if m~^\s*//~; print "$ARGV:$.:$_" if m~#+/~ || m~(?:^|[=(,:\[{!&|?]|\breturn|\btry|\bawait)\s*/(?![/*\s=])~; close ARGV if eof' "$f"
    done)
    [ -z "$a1_regex" ] || { echo "G1: a regex literal where the TV's Aurral pin reads code (PD10, D519): $(head -3 <<< "$a1_regex" | tr '\n' ' ')" >&2; bad=1; }
    # Fix round 1 (S-M3): the run-time guard.
    # Fix round 2 (N2): each `transport:` on its own: exactly the guard's construction, or a declaration typed
    # `HTTPTransport` (the stored property, the init's parameter); anything else, on any line, is a raw client.
    a1_unguarded=$( { grep -E "^$a1_file:" <<< "$a1_code" | perl -ne 'my $l = $_; while ($l =~ /\btransport\s*:\s*([^\s,)]*)/g) { my $a = $1; print $l unless $a =~ /^TVAurralReadOnlyTransport\(/ || $a eq "HTTPTransport" } '
                      grep -E '\.[[:space:]]*inner\b' <<< "$a1_code" | grep -vE "^$a1_guard:" || true; } | sort -u)
    [ -z "$a1_unguarded" ] || { echo "G1: an Aurral client on the TV without its read-only transport (PD10, D519): $(head -3 <<< "$a1_unguarded" | tr '\n' ' ')" >&2; bad=1; }
    # Fix round 2 (N3): the guard's whole `allowed` literal and its `check` body, comments dropped and whitespace
    # removed, are exactly these (any spelling of an extra entry, or a changed check, fails); `inner` is private.
    a1_guard_shape=$(perl -0777 -ne 's{//[^\n]*}{}g; my ($lit) = /(static\s+let\s+allowed\b.*?\n\s*\])/s;
      my ($chk) = /(func\s+check\(_\s+request:\s+URLRequest\)\s+throws\s*\{.*?\n    \})/s;
      for ($lit, $chk) { $_ //= "MISSING"; s/\s+//g } print "$lit\n$chk\n"' "$a1_guard" 2>/dev/null)
    a1_guard_want='staticletallowed:Set<Pair>=[Pair("GET","api/health"),Pair("GET","api/health/bootstrap"),Pair("GET","api/playlists/status"),Pair("POST","api/auth/login"),Pair("POST","api/auth/logout"),]
funccheck(_request:URLRequest)throws{letmethod=(request.httpMethod??"GET").uppercased()guardleturl=request.url,letparts=URLComponents(url:url,resolvingAgainstBaseURL:false),lethome=URLComponents(url:base,resolvingAgainstBaseURL:false),parts.scheme?.lowercased()==home.scheme?.lowercased(),parts.host?.lowercased()==home.host?.lowercased(),parts.port==home.port,parts.percentEncodedQuery==nil,parts.fragment==nil,parts.user==nil,parts.password==nilelse{throwRefused(method:method,path:"")}letprefix=home.percentEncodedPath.hasSuffix("/")?home.percentEncodedPath:home.percentEncodedPath+"/"letfull=parts.percentEncodedPathguardfull.hasPrefix(prefix)else{throwRefused(method:method,path:"")}letpath=String(full.dropFirst(prefix.count))guardSelf.allowed.contains(Pair(method,path))else{throwRefused(method:method,path:path)}}'
    [ "$a1_guard_shape" = "$a1_guard_want" ] \
      || { echo "G1: $a1_guard's allowed calls or its check aren't exactly the pinned ones (PD10, D519)" >&2; bad=1; }
    [ "$(grep -cE '^[[:space:]]*static[[:space:]]+let[[:space:]]+allowed\b' "$a1_guard" 2>/dev/null)" = 1 ] \
      && ! grep -qE '\ballowed[[:space:]]*(\.(insert|formUnion|update)|=[^=])' <<< "$(grep -vE '^[[:space:]]*static[[:space:]]+let[[:space:]]+allowed\b' "$a1_guard")" \
      && grep -qE '^[[:space:]]*private[[:space:]]+let[[:space:]]+inner[[:space:]]*:[[:space:]]*HTTPTransport$' "$a1_guard" \
      || { echo "G1: $a1_guard: one fixed allowed set, never changed, and a private inner transport (PD10, D519)" >&2; bad=1; }
    [ "$(grep -cE '^[[:space:]]*try check\(request\)$' "$a1_guard" 2>/dev/null)" = 2 ] \
      || { echo "G1: $a1_guard: both sends must check the request first (PD10, D519)" >&2; bad=1; }
  fi
fi

# BEGIN R41 A1: AudioMuse-AI
# Round 41 A1 (owner, 2026-12-16; D600): AudioMuse-AI is asked exactly two calls: `POST auth` (the sign-in) and `GET
# api/similar_tracks` (the same with no query is the probe). Its other routes write, start work or belong to an
# administrator.
#   - `AudioMuseRoute` is compared whole, whole-line comments and spaces dropped: cases, verbs, paths, query names, cap;
#   - the kit has one request, one verb line, one send and one sign-in, all in AudioMuseClient.swift;
#   - no bearer or Authorization header in the kit (AudioMuse-AI's API token is an administrator's key);
#   - the session goes out on one line only, as a `Cookie`, and a request with a `Cookie` is never redirected;
#   - the client (which holds the session and its one renewal) is made once, in the app's and the TV's one file each;
#   - the route's path is named nowhere else in product code (the test stub aside).
if [ -z "${G1_SRC:-}" ]; then
  am_kit="Packages/MagpieKit/Sources/AudioMuseKit"
  am_route="$am_kit/AudioMuseRoute.swift"
  am_client="$am_kit/AudioMuseClient.swift"
  am_want='importFoundationimportMagpieCoreenumAudioMuseRoute:Sendable,Equatable{casesignIncasesimilar(id:String,n:Int,oneCopy:Bool,walk:Bool)caseprobestaticletmaxSongs=200staticletsignInMethod="POST"varmethod:String{switchself{case.signIn:Self.signInMethodcase.similar,.probe:"GET"}}varpath:String{switchself{case.signIn:"auth"case.similar,.probe:"api/similar_tracks"}}varquery:[URLQueryItem]{switchself{case.signIn,.probe:[]case.similar(letid,letn,letoneCopy,letwalk):[URLQueryItem(name:"item_id",value:id),URLQueryItem(name:"n",value:String(min(Self.maxSongs,max(1,n)))),URLQueryItem(name:"eliminate_duplicates",value:oneCopy?"true":"false"),URLQueryItem(name:"radius_similarity",value:walk?"true":"false")]}}funcurl(base:URL)->URL?{ifcase.similar(letid,_,_,_)=self,!Self.isSongId(id){returnnil}returnServerEndpoint(bases:[base]).url(base,path:path,query:query)}staticfuncisSongId(_id:String)->Bool{(1...1_024).contains(id.utf8.count)&&!id.unicodeScalars.contains{$0.properties.generalCategory==.control}}}'
  am_code=$(perl -0777 -pe 's{^[ \t]*//[^\n]*$}{}mg; s/\s+//g' "$am_route" 2>/dev/null || true)
  [ "$am_code" = "$am_want" ] || { echo "G1: $am_route: the AudioMuse-AI allow-list changed (D600)" >&2; bad=1; }
  # One pattern's hits in the kit's code (comment lines dropped, backticks too), as "file:line:text".
  am_hits() { grep -rn --include='*.swift' '' "$am_kit" | tr -d '`' | clean_lines | grep -E "^[^:]+:[0-9]+:.*($1)" || true; }
  # <what> <pattern> <the one line it may be on>
  am_once() {
    local hits; hits=$(am_hits "$2" | sed -E 's/^([^:]+):[0-9]+:/\1|/')
    [ "$hits" = "$am_client|$3" ] || { echo "G1: $am_kit: $1 isn't on its one line (D600): $(head -3 <<< "$hits" | tr '\n' ' ')" >&2; bad=1; }
  }
  am_once "the request" 'URLRequest[[:space:]]*(\(|\.init)|:[[:space:]]*URLRequest[[:space:]]*=' 'var built = URLRequest(url: url)'
  # Fix round 1 (M1): the request's address comes from the allow-list alone, and is never changed afterwards.
  am_once "the request's address" '\b(let|var)[[:space:]]+url\b|\burl[[:space:]]*:[[:space:]]*URL\b|\broute\.url\b|\bURL[[:space:]]*(\(|\.[[:space:]]*init)|URLComponents' \
    'guard let url = route.url(base: base) else { throw AudioMuseError.notAudioMuse }'
  am_moved=$(am_hits '\.[[:space:]]*url[[:space:]]*=([^=]|$)' || true)
  [ -z "$am_moved" ] || { echo "G1: a request's address changed in AudioMuseKit (D600): $(head -3 <<< "$am_moved" | tr '\n' ' ')" >&2; bad=1; }
  am_once "the verb" 'httpMethod' 'built.httpMethod = route.method'
  am_once "the send to the server" '\.[[:space:]]*send\b|URLSession' \
    'let answer = await Deadline.run(Self.timeLimit, sleep: sleep) { try await transport.send(request, maxBytes: maxBytes) }'
  am_once "the sign-in's send" 'send\(\.signIn|send\(AudioMuseRoute' \
    'let (_, response) = try await send(.signIn, maxBytes: Self.maxSignInBytes) { request in'
  am_once "the session's cookie" '"[Cc][Oo][Oo][Kk][Ii][Ee]"' \
    'if let token { request.setValue(AudioMuseSession.cookie(token), forHTTPHeaderField: "Cookie") }'
  am_bearer=$(am_hits '[Bb]earer|[Aa]uthorization|API_TOKEN' || true)
  [ -z "$am_bearer" ] || { echo "G1: a bearer or Authorization header in AudioMuseKit (D600): $(head -3 <<< "$am_bearer" | tr '\n' ' ')" >&2; bad=1; }
  grep -qxF '    static let credentialHeaders = ["x-api-key", "x-nd-authorization", "authorization", "cookie"]' \
    Packages/MagpieKit/Sources/MagpieCore/RedirectPolicy.swift ||
    { echo "G1: RedirectPolicy.swift: a request with a key or a cookie could be redirected (D600)" >&2; bad=1; }
  am_made=$(ngrep 'AudioMuseClient[[:space:]]*(\(|\.[[:space:]]*(init|self)\b|[?!]?[[:space:]]*=[[:space:]]*\.init)' | tr -d '`' | clean_lines |
    grep 'AudioMuseClient' | cut -d: -f1 | sort | uniq -c | awk '{print $1 " " $2}' || true)
  while IFS= read -r m; do
    case "$m" in
      ''|'1 App/AppModel+AudioMuse.swift'|'1 TV/AudioMuse/TVAudioMuse.swift') ;;
      *) echo "G1: an AudioMuse-AI client made outside its one maker (D600): $m" >&2; bad=1 ;;
    esac
  done <<< "$am_made"
  # Fix round 1 (M1): nor by a bare `.init` in anything that answers one (`-> AudioMuseClient { .init(…) }`, on one line or
  # several, with or without `return`): the one maker says `AudioMuseClient(`.
  am_bare=$(find "${product[@]}" -name '*.swift' -exec perl -0777 -ne '
    print "$ARGV " if /\bAudioMuseClient`?\s*[?!]?\s*\{\s*(?:return\s+)?\.\s*`?init\b/' {} + || true)
  [ -z "$am_bare" ] || { echo "G1: an AudioMuse-AI client made by a bare .init (D600): $am_bare" >&2; bad=1; }
  am_named=$(grep -rlE --include='*.swift' 'similar_tracks|audiomuse_jwt' "${product[@]}" | sort | tr '\n' ' ' || true)
  # Round 43 I1 (D657): and the stub Magpie server, which answers AudioMuse-AI's sign-in with the placeholder cookie.
  [ "$am_named" = "$am_route $am_kit/AudioMuseSession.swift Packages/MagpieKit/Sources/MagpieTestSupport/StubAudioMuse.swift Packages/MagpieKit/Sources/MagpieTestSupport/StubHub.swift " ] ||
    { echo "G1: AudioMuse-AI's route or cookie named outside AudioMuseKit (D600): $am_named" >&2; bad=1; }
fi
# END R41 A1

# BEGIN R43 I1: the Magpie server (HubKit)
# Round 43 I1 (owner, 2026-12-18; D652, D653): HubKit sends exactly four calls, all from HubClient.swift: `GET
# hub/api/info` (always first), `POST hub/api/devices` (the device's sign-in), `GET hub/api/me` and `DELETE
# hub/api/devices/current` (its sign-out). Pinned:
#   - the kit's paths are exactly those four literals, in HubClient.swift only;
#   - exactly two write verbs in the kit, each the line under its marker, each on its own path;
#   - one send in HubClient.swift, capped at the contract's 64 KiB; no session made anywhere in the kit;
#   - HubTransport refuses any origin but the server's before sending, strips the clients' credentials, and sends only
#     through its inner transport (both sends prepared first).
if [ -z "${G1_SRC:-}" ]; then
  hub_kit="Packages/MagpieKit/Sources/HubKit"
  hub_client="$hub_kit/HubClient.swift"
  hub_transport="$hub_kit/HubTransport.swift"
  hub_code() { grep -vhE '^[[:space:]]*//' "$@" 2>/dev/null || true; }
  hub_paths=$(grep -rhoE --include='*.swift' '"hub/[^"]*"' "$hub_kit" | sort | tr '\n' ' ')
  [ "$hub_paths" = '"hub/\(kind.rawValue)" "hub/api/devices" "hub/api/devices/current" "hub/api/info" "hub/api/me" ' ] ||
    { echo "G1: HubKit's calls aren't exactly info, devices, me and devices/current (D652): $hub_paths" >&2; bad=1; }
  [ "$(grep -rlE --include='*.swift' '"hub/api/' "$hub_kit" | tr '\n' ' ')" = "$hub_client " ] ||
    { echo "G1: a Magpie server call named outside HubClient.swift (D652)" >&2; bad=1; }
  hub_writes=$(hub_code "$hub_kit"/*.swift | grep -E 'httpMethod[[:space:]]*=[^=]' | grep -vxF '        request.httpMethod = "GET"' | sed -E 's/^[[:space:]]+//' | tr '\n' '|')
  [ "$hub_writes" = 'request.httpMethod = "POST"|request.httpMethod = "DELETE"|' ] ||
    { echo "G1: HubKit's write verbs aren't exactly the sign-in's POST and the sign-out's DELETE (D652): $hub_writes" >&2; bad=1; }
  perl -0777 -ne 'exit 1 unless m{var request = try request\("hub/api/devices"\)\n\s*// G1 allowlist: hub sign-in[^\n]*\n\s*request\.httpMethod = "POST"\n}
                  && m{var request = try request\("hub/api/devices/current"\)\n\s*// G1 allowlist: hub sign-out[^\n]*\n\s*request\.httpMethod = "DELETE"\n}' "$hub_client" ||
    { echo "G1: $hub_client: the sign-in or sign-out isn't its one path, marker and verb (D652)" >&2; bad=1; }
  [ "$(hub_code "$hub_client" | grep -oE '\.send([^A-Za-z0-9_]|$)' | grep -c . || true)" = 1 ] &&
    grep -qxF '        do { return try await transport.send(request, maxBytes: HubContract.maxAnswerBytes) } catch {' "$hub_client" ||
    { echo "G1: $hub_client: sent other than through the one capped send (D652)" >&2; bad=1; }
  if hub_code "$hub_kit"/*.swift | grep -qE 'URLSession|SameOriginRedirects|\.data[[:space:]]*\([[:space:]]*(for|from)'; then
    echo "G1: a session or a direct load in HubKit (D652)" >&2; bad=1
  fi
  for want in '        guard let url = request.url, Self.isSameOrigin(url, credential.base) else { throw HubError.offHub }' \
              '    static let clientCredentialHeaders: Set<String> = ["authorization", "cookie", "x-api-key", "x-nd-authorization",' \
              '                                                       "x-magpie-am-session"]' \
              '        guard let (prepared, credential) = try prepare(request) else { return try await inner.send(request) }' \
              '        guard let (prepared, credential) = try prepare(request) else { return try await inner.send(request, maxBytes: maxBytes) }' \
              '        let answer = try await inner.send(prepared)' \
              '        let answer = try await inner.send(prepared, maxBytes: maxBytes)' \
              '    private let inner: HTTPTransport'; do
    [ "$(grep -cxF -- "$want" "$hub_transport")" = 1 ] ||
      { echo "G1: $hub_transport: the Magpie server's transport rule changed (D653; not exactly once: $want)" >&2; bad=1; }
  done
  [ "$(hub_code "$hub_transport" | grep -oE '\.send([^A-Za-z0-9_]|$)' | grep -c . || true)" = 4 ] ||
    { echo "G1: $hub_transport: sends other than its four pinned ones (D653)" >&2; bad=1; }
fi
# END R43 I1

# BEGIN R43 I2: signing in to a Magpie server, running through it, and the move
# Round 43 I2 (owner, 2026-12-18; owner answer 7; D659–D661, D692): pinned here:
#   - the Lidarr scope override (D692) changes no request: `LidarrConnection` keeps it private, takes it only in today's
#     shape, reads it only in `instanceScope`, and `send` never names it; the app passes it only on its two client lines,
#     from `hubCarriedLidarrScope`, and nowhere else in App/ or TV/;
#   - the Magpie server sign-in item is on this device only (`pinned(to: .local)`) and never among the shared sign-ins;
#   - in Magpie server mode outside pictures are asked of the server only for a listed host, and an answer from any other
#     URL is dropped (D661).
if [ -z "${G1_SRC:-}" ]; then
  i2_gate="Packages/MagpieKit/Sources/LidarrKit/WriteGate.swift"
  for want in '    private let scopeOverride: String?' \
              '        self.scopeOverride = instanceScope.flatMap { Self.isScope($0) ? $0 : nil }' \
              '        if let scopeOverride { return scopeOverride }' \
              '        s.utf8.count == 24 && s.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }'; do
    [ "$(grep -cxF -- "$want" "$i2_gate")" = 1 ] ||
      { echo "G1: $i2_gate: the Lidarr scope override isn't exactly as pinned (D692; not exactly once: $want)" >&2; bad=1; }
  done
  [ "$(grep -vE '^[[:space:]]*//' "$i2_gate" | grep -c 'scopeOverride' || true)" = 3 ] ||
    { echo "G1: $i2_gate: the Lidarr scope override is read other than in instanceScope (D692)" >&2; bad=1; }
  # Not in send: the lines between `fileprivate func send(` and the next `}` at its indentation never name it.
  awk '/^    fileprivate func send\(/{on=1} on && /scopeOverride|instanceScope/{bad=1} on && /^    }$/{on=0} END{exit bad}' "$i2_gate" ||
    { echo "G1: $i2_gate: the Lidarr scope override reaches a request (D692)" >&2; bad=1; }
  # (`instanceScope:` is the last argument of both inits, so a value given is followed by its closing parenthesis.)
  i2_uses=$(grep -rnE --include='*.swift' 'instanceScope:[[:space:]]*[a-z][A-Za-z0-9_.?!]*[[:space:]]*\)' App TV 2>/dev/null | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' |
            sed -E 's/^([^:]+):[0-9]+:[[:space:]]*/\1|/' | sort | tr '\n' '#' || true)
  [ "$i2_uses" = 'App/AppModel.swift|instanceScope: hubCarriedLidarrScope)   // Round 43 I2 (D692): the carried ledger, while proven#App/AppModel.swift|instanceScope: hubCarriedLidarrScope).instanceScope }   // Round 43 I2 (D692)#' ] ||
    { echo "G1: a Lidarr scope override given in App/ or TV/ off its two pinned lines (D692): $i2_uses" >&2; bad=1; }
  grep -qxF '    static let standard = HubConnectionStore(keychain: SessionStore.standard.keychain.pinned(to: .local))' App/Hub/HubConnectionStore.swift ||
    { echo "G1: App/Hub/HubConnectionStore.swift: the Magpie server sign-in isn't kept on this device only (D659)" >&2; bad=1; }
  if grep -nE 'HubConnectionStore\.key|"hub\.connection"' App/Accounts/SignInSharing.swift >/dev/null 2>&1; then
    echo "G1: the Magpie server sign-in is among the shared sign-ins (D659)" >&2; bad=1
  fi
  i2_art="Packages/MagpieKit/Sources/MagpieCore/OutsideArt.swift"
  for want in '                guard let routed = hub.url(for: url) else { return nil }' \
              '        if viaHub { return response.url == nil || response.url == url ? data : nil }' \
              '        guard Self.isListed(outside) else { return nil }'; do
    [ "$(grep -cxF -- "$want" "$i2_art")" = 1 ] ||
      { echo "G1: $i2_art: the Magpie server's picture route isn't exactly as pinned (D661; not exactly once: $want)" >&2; bad=1; }
  done
fi
# END R43 I2

[ "$bad" = 0 ] || { echo "G1 check failed: route Lidarr writes through LidarrWriteGate (or extend the allowlist in $0)" >&2; exit 1; }
echo "G1 check: no write verbs outside LidarrWriteGate in ${product[*]}${tests[*]:+ and ${tests[*]}} (allowlisted: Navidrome auth/login, dev-only IT helpers)"

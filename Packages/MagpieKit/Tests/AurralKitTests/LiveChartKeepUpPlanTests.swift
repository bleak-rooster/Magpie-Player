import Foundation
import MagpieCore
import Testing
@testable import AurralKit

/// Round 40 A1 (owner, 2026-12-15, D585): what a client-kept live chart sends to follow its chart, and when it sends
/// nothing: a short read, more than half its songs leaving at once (unless by hand), unknown songs; repeats go; the
/// playlist is never emptied (the songs coming in go first); at most ten keep-ups per status read, each one a day apart
/// and only with D319's guards.
@Suite struct LiveChartKeepUpPlanTests {
    typealias Plan = LiveChartKeepUpPlan

    static func chart(_ n: Int, from: Int = 1) -> [ChartFlowTrack] {
        (from..<(from + n)).map { ChartFlowTrack(artistName: "Artist \($0)", trackName: "Song \($0)", albumName: nil, durationMs: nil) }
    }

    static func jobs(_ songs: [ChartFlowTrack], firstId: Int = 0) -> [AurralJob] {
        songs.enumerated().map { i, s in
            AurralJob(id: "job-\(firstId + i)", flowId: "c1", artistName: s.artistName, trackName: s.trackName, status: "done")
        }
    }

    @Test func upToDateSendsNothing() {
        let songs = Self.chart(40)
        #expect(Plan.decide(chart: songs, jobs: Self.jobs(songs)) == .upToDate)
    }

    @Test func aFewSongsMoveInAndOut() throws {
        let held = Self.chart(40)
        let now = Self.chart(36) + Self.chart(4, from: 101)
        guard case .send(let sends) = Plan.decide(chart: now, jobs: Self.jobs(held)) else {
            Issue.record("expected a send"); return
        }
        try #require(sends.count == 2)
        #expect(sends[0] == .append(Self.chart(4, from: 101)), "the songs coming in go first: never an empty playlist")
        #expect(sends[1] == .remove(["job-36", "job-37", "job-38", "job-39"]))
    }

    @Test func shortReadSendsNothing() {
        let held = Self.jobs(Self.chart(50))
        #expect(Plan.decide(chart: Self.chart(44), jobs: held) == .shortRead, "fewer than 90% of the 50 held")
        #expect(Plan.decide(chart: Self.chart(45), jobs: held) == .send([.remove((45..<50).map { "job-\($0)" })]),
                "45 is 90%: a real chart change")
        #expect(Plan.decide(chart: Self.chart(9), jobs: Self.jobs(Self.chart(9))) == .shortRead, "fewer than ten songs")
        #expect(Plan.decide(chart: [], jobs: held) == .shortRead)
        #expect(Plan.decide(chart: Self.chart(44), jobs: held, byHand: true) == .shortRead, "by hand too")
        // 150 held (an old whole-chart import): the 100 a chart lists is the most it can read.
        let many = Self.jobs(Self.chart(150))
        #expect(Plan.decide(chart: Self.chart(89), jobs: many) == .shortRead)
        #expect(Plan.decide(chart: Self.chart(90), jobs: many) == .send([.remove((90..<150).map { "job-\($0)" })]),
                "60 of 150 leave: under half")
    }

    @Test func overHalfLeavingWaits() {
        let held = Self.chart(20)
        let now = Self.chart(9) + Self.chart(11, from: 201)
        #expect(Plan.decide(chart: now, jobs: Self.jobs(held)) == .bigChange(leaving: 11, of: 20))
        guard case .send(let sends) = Plan.decide(chart: now, jobs: Self.jobs(held), byHand: true) else {
            Issue.record("Refresh now, after its confirmation, may"); return
        }
        #expect(sends.first == .append(Self.chart(11, from: 201)))
        let half = Self.chart(10) + Self.chart(10, from: 201)
        guard case .send = Plan.decide(chart: half, jobs: Self.jobs(held)) else { Issue.record("exactly half may go"); return }
    }

    @Test func duplicatesAreRemoved() {
        let songs = Self.chart(20)
        var held = Self.jobs(songs)
        // The same song twice (case, accents and spacing folded), as two keep-ups racing can leave it.
        held.append(AurralJob(id: "job-90", flowId: "c1", artistName: "ARTIST  3", trackName: "sóng 3", status: "done"))
        held.append(AurralJob(id: "job-91", flowId: "c1", artistName: "Artist 5", trackName: "Song 5", status: "pending"))
        #expect(Plan.decide(chart: songs, jobs: held) == .send([.remove(["job-90", "job-91"])]))
        // A quality upgrade of a song is never its repeat (re-review M-a).
        var upgrade = AurralJob(id: "job-92", flowId: "c1", artistName: "Artist 7", trackName: "Song 7", status: "done")
        upgrade.upgradeForJobId = "job-6"
        #expect(Plan.decide(chart: songs, jobs: Self.jobs(songs) + [upgrade]) == .upToDate)
        // A repeat in the chart itself is sent once.
        guard case .send(let sends) = Plan.decide(chart: songs + [songs[0]] + Self.chart(1, from: 300), jobs: Self.jobs(songs))
        else { Issue.record("expected a send"); return }
        #expect(sends == [.append(Self.chart(1, from: 300))])
    }

    @Test func unknownSongsSendNothing() {
        #expect(Plan.decide(chart: Self.chart(30), jobs: nil) == .jobsUnknown)
        #expect(Plan.decide(chart: Self.chart(30), jobs: []) == .jobsUnknown, "a flow with no songs read: when in doubt, don't")
    }

    @Test func wholeChartUpToAHundredInBatches() {
        let held = Self.chart(100)
        let now = Self.chart(100, from: 1)   // the same 100: nothing
        #expect(Plan.decide(chart: now + Self.chart(50, from: 500), jobs: Self.jobs(held)) == .upToDate,
                "a chart flow holds at most 100: the chart's first 100")
        var dupes = Self.jobs(held)
        dupes += (0..<120).map { AurralJob(id: "dup-\($0)", flowId: "c1", artistName: "Artist 1", trackName: "Song 1", status: "done") }
        guard case .send(let sends) = Plan.decide(chart: now, jobs: dupes) else { Issue.record("expected a send"); return }
        #expect(sends.count == 2, "removals go 100 at a time")
        if case .remove(let first) = sends[0], case .remove(let second) = sends[1] {
            #expect(first.count == 100 && second.count == 20)
        } else {
            Issue.record("expected two removals")
        }
    }

    // MARK: - When (D319's guards, every client-kept chart after a status read)

    static let now = Date(timeIntervalSince1970: 1_797_000_000)

    static func gate(lastSent: Date? = nil, online: Bool = true, permitted: Bool = true, runActive: Bool = false,
                     sending: Bool = false) -> Plan.Gate {
        Plan.Gate(online: online, permitted: permitted, lastSent: lastSent, runActive: runActive, sending: sending)
    }

    @Test func dueOnlyClientKeptWithEveryGuard() {
        let kept = LiveChartRole.clientKept(chartKey: "genre:116")
        let dayAgo = Self.now.addingTimeInterval(-Plan.interval)
        #expect(Plan.isDue(role: kept, gate: Self.gate(), now: Self.now), "never sent from here")
        #expect(Plan.isDue(role: kept, gate: Self.gate(lastSent: dayAgo), now: Self.now))
        #expect(!Plan.isDue(role: kept, gate: Self.gate(lastSent: dayAgo.addingTimeInterval(1)), now: Self.now))
        #expect(!Plan.isDue(role: kept, gate: Self.gate(online: false), now: Self.now))
        #expect(!Plan.isDue(role: kept, gate: Self.gate(permitted: false), now: Self.now))
        #expect(!Plan.isDue(role: kept, gate: Self.gate(runActive: true), now: Self.now))
        #expect(!Plan.isDue(role: kept, gate: Self.gate(sending: true), now: Self.now))
        #expect(!Plan.isDue(role: .serverKept(chartKey: "country:AU"), gate: Self.gate(), now: Self.now), "Aurral keeps it")
        #expect(!Plan.isDue(role: .oldChartFlow(chartKey: "country:AU"), gate: Self.gate(), now: Self.now), "not live yet")
        #expect(!Plan.isDue(role: nil, gate: Self.gate(), now: Self.now))
        #expect(!Plan.isDue(role: kept, gate: Self.gate(lastSent: Self.now.addingTimeInterval(3_600)), now: Self.now),
                "a send in the future (a clock moved back) waits its day")
    }

    @Test func atMostTenPerReadOldestFirst() {
        let kept = LiveChartRole.clientKept(chartKey: "genre:116")
        var candidates = (0..<14).map { i in
            Plan.Candidate(id: "c\(i)", role: kept, gate: Self.gate(lastSent: Self.now.addingTimeInterval(-Plan.interval - Double(i) * 60)))
        }
        candidates.append(Plan.Candidate(id: "never", role: kept, gate: Self.gate()))
        candidates.append(Plan.Candidate(id: "server", role: .serverKept(chartKey: "worldwide"), gate: Self.gate()))
        candidates.append(Plan.Candidate(id: "recent", role: kept, gate: Self.gate(lastSent: Self.now)))
        let due = Plan.due(candidates, now: Self.now)
        #expect(due.count == Plan.maxPerStatusRead)
        #expect(due == ["never", "c13", "c12", "c11", "c10", "c9", "c8", "c7", "c6", "c5"])
    }
}

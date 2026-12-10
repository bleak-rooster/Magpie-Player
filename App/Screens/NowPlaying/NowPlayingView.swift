import DesignSystem
import MagpieCore
import Playback
import SwiftUI

/// Now Playing sheet: art (or lyrics in its place), title, artist, star, scrubber (rounded numerals, hallmark),
/// transport, Up next, and Lyrics / Sleep timer / Queue. Signature has a "Playing from" top bar; Classic a close button.
/// At standard text sizes it fits one screen and never scrolls: the art takes the height the rest leaves (D43).
/// Lyrics mode (P6) gives the lyrics everything between the top bar and a compact title line above the scrubber; Up
/// next and the playback hint step aside, the transport and bottom row stay, and only the lyrics scroll.
/// At accessibility sizes the page scrolls, text wraps instead of truncating, and the times sit above the hallmark (D15).
/// Round 32 I1 (owner, 2026-12-06; PD3, D443, D444): in a regular-width window (an iPad, full screen) the page is two
/// columns when wider than tall and the phone layout centred, at most 600 pt wide, when taller; compact windows keep
/// the phone layout exactly.
struct NowPlayingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.magpieTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Round 32 I3 (D497): shown full screen (a regular-width iPad window) rather than as the phone's sheet.
    @Environment(\.nowPlayingFullScreen) private var fullScreen
    /// Round 31 (D428): one drag seeks on its end or once the finger rests, never needing a second tap.
    @State private var scrub = ScrubSession()
    @State private var showsQueue = false
    /// Lyrics in the art's place; stays on across songs.
    @State private var showsLyrics = false
    /// The server advertises `songLyrics` (A13), or Find lyrics online is on (round 27 L, D311); the Lyrics button is
    /// hidden until then.
    @State private var lyricsAvailable = false
    /// Tests open Now Playing in lyrics mode as if the server offered them (round 27 L fix round 1: never re-asked).
    private let lyricsPinned: Bool
    /// Measured heights of everything but the art and Up next (D43).
    @State private var partHeights: [String: CGFloat] = [:]
    /// Round 32 I1 fix round 2 (R1): the two columns' own measured heights (top bar and right column), under the same
    /// keys but kept apart from `partHeights`, which the single column writes. Whether the right column fits is decided
    /// from these alone, so the wider single column (whose text wraps less) can't flip the page back to two columns
    /// and loop; after a fallback they keep the last two-column measure until the columns are tried again.
    @State private var columnHeights: [String: CGFloat] = [:]
    /// Up next's last measured height, kept while it is hidden so the plan doesn't flip back and forth.
    /// Seeded with the default-size row (36 pt art + 2 × 8 pt padding) so a small phone doesn't flash it on the first frame.
    @State private var upNextHeight: CGFloat = 52
    /// Round 32 I1 (D444): the right column's "Up next" heading, measured; seeded with its default-size height.
    @State private var upNextHeadingHeight: CGFloat = 18
    /// Where the album and artist names go (R10); recomputed per song and when offline mode changes.
    @State private var links = NowPlayingLinks()
    /// The current tab's stack, which the links push onto (absent in tests: the links do nothing).
    @Environment(TabNavigator.self) private var navigator: TabNavigator?
    /// R21 (D167): where the sound plays when it isn't this iPhone (AirPlay, Bluetooth, the car); nil on the phone.
    @State private var output: OutputRoute.Output?
    private let themed = Themed()

    /// `showingLyrics` opens in lyrics mode, as if the server offered them (tests).
    init(showingLyrics: Bool = false) {
        _showsLyrics = State(initialValue: showingLyrics)
        _lyricsAvailable = State(initialValue: showingLyrics)
        lyricsPinned = showingLyrics
    }

    /// Lyrics in the art's place, laid out to fill the page (P6).
    private var lyricsMode: Bool { showsLyrics && lyricsAvailable }

    var body: some View {
        let player = model.player
        Group {
            if let song = player.queue.current?.song {
                GeometryReader { geo in
                    // Round 32 I1 (PD3, PD4, D443): the window's width picks the arrangement; the phone's is unchanged.
                    let arrangement = NowPlayingLayout.arrangement(for: geo.size)
                    let column = arrangement == .phone ? geo.size.width : min(geo.size.width, NowPlayingLayout.centredMaxWidth)
                    let maxSide = arrangement == .phone ? 360 : NowPlayingLayout.regularMaxSide
                    let width = column - 2 * Tokens.Spacing.xxl
                    // Fix round 1 (M6): a wide window whose right column can't hold its parts scrolls in one column.
                    let overflows = arrangement == .columns && !columnsPlan(player, available: geo.size).fits
                    Group {
                        if typeSize.isAccessibilitySize || overflows {
                            let side = NowPlayingLayout.artSide(available: CGSize(width: width, height: geo.size.height), reserved: 0,
                                                                maxSide: maxSide)
                            ScrollView {
                                stack(song, player, side: side, spacing: Tokens.Spacing.xl, showsUpNext: true)
                                    .centredColumn(arrangement == .phone ? nil : column)
                            }
                            .environment(\.nowPlayingPageScrolls, true)   // R32 I3 fix round 1 (I2): drags scroll, never close
                        } else if arrangement == .columns {
                            columns(song, player, available: geo.size)
                        } else {
                            // One branch for art and lyrics mode, so the toggle cross-fades the slot, not the page (P6).
                            let page = pagePlan(player, available: CGSize(width: width, height: geo.size.height), maxSide: maxSide)
                            stack(song, player, side: page.side, lyricsHeight: page.lyricsHeight, spacing: page.spacing,
                                  showsUpNext: page.showsUpNext, centresVertically: arrangement == .centred)
                                .centredColumn(arrangement == .phone ? nil : column)
                                .opacity(page.measured ? 1 : 0)
                        }
                    }
                    // Fix round 3 (N1): while fallen back, the columns' frozen measures are dropped when the text size,
                    // the song or the window's width changes, so the columns are tried again (live in two columns they
                    // update themselves; clearing them there would blank the page for a frame).
                    .onChange(of: typeSize) { if overflows { columnHeights = [:] } }
                    .onChange(of: song.id) { if overflows { columnHeights = [:] } }
                    .onChange(of: geo.size.width) { if overflows { columnHeights = [:] } }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("now-playing")
            } else {
                ContentUnavailableView("Nothing playing", systemImage: "music.note")
            }
        }
        .foregroundStyle(themed.palette.inkColor)
        .background { ArtBackdrop(coverArtId: model.player.queue.current?.song.coverArtId) }
        // Round 32 I3 (D497): no grabber over a full-screen page (it closes with a swipe down on its top bar or cover).
        .presentationDragIndicator(theme.character == .classic && !fullScreen ? .visible : .hidden)
        // Round 27 L (D311; fix round 1 M5): asked again when Find lyrics online is switched.
        .task(id: model.lyricsKeeper.findOnline) { if !lyricsPinned { lyricsAvailable = await model.lyricsButtonAvailable() } }
        .sheet(isPresented: $showsQueue) { QueueView().tallSheet() }   // Round 32 I3 (D496): page-sized on iPad
        .modifier(OutputRouteTracking(output: $output))   // R21 (D167)
        .task(id: "\(model.player.queue.current?.song.id ?? "")|\(model.offlinePageKey)") { await resolveLinks() }
    }

    private func resolveLinks() async {
        guard let song = model.player.queue.current?.song else { return }
        links = await model.nowPlayingLinks(song)
    }

    /// R10: Now Playing goes away and the page pushes onto the tab the user is on.
    private func open(_ route: Route) {
        dismiss()
        navigator?.push(route)
    }

    private struct PagePlan {
        var side: CGFloat
        var lyricsHeight: CGFloat?
        var spacing: CGFloat
        var showsUpNext: Bool
        /// The always-present parts have measured; until then the page is hidden, so the first frame isn't oversized.
        var measured: Bool
    }

    /// The default-size page: the art takes what the rest leaves (D43); in lyrics mode the lyrics do, full width (P6).
    private func pagePlan(_ player: Player, available: CGSize, maxSide: CGFloat = 360) -> PagePlan {
        if lyricsMode {
            let shown = lyricsParts(player)
            let parts = shown.values.reduce(2 * Tokens.Spacing.l, +)   // vertical padding included
            let height = NowPlayingLayout.lyricsHeight(available: available, parts: parts, gaps: shown.count)
            let measured = ["top", "scrubber", "transport", "bottom"].allSatisfy { partHeights[$0] != nil }
            return PagePlan(side: available.width, lyricsHeight: height, spacing: NowPlayingLayout.lyricsSpacing,
                            showsUpNext: false, measured: measured)
        }
        let shown = partHeights.filter { key, _ in
            key != "metaCompact"
                && (key != "hint" || model.playbackHint != nil) && (key != "error" || player.lastError != nil)
        }
        let parts = shown.values.reduce(2 * Tokens.Spacing.l, +)   // vertical padding included
        let next = player.queue.nextUp?.song
        let plan = NowPlayingLayout.plan(available: available, parts: parts, gaps: shown.count,
                                         upNext: next == nil ? nil : upNextHeight, maxSide: maxSide)
        let measured = ["top", "meta", "scrubber", "transport", "bottom"].allSatisfy { partHeights[$0] != nil }
        return PagePlan(side: plan.side, lyricsHeight: nil, spacing: plan.spacing, showsUpNext: plan.showsUpNext,
                        measured: measured)
    }

    /// Lyrics mode's measured parts (P6). The compact line stands in for the title; until it has measured, the full
    /// title's height stands in for it (taller, so the first frame never overflows).
    private func lyricsParts(_ player: Player) -> [String: CGFloat] {
        var shown = partHeights.filter { key, _ in
            ["top", "scrubber", "transport", "bottom"].contains(key) || (key == "error" && player.lastError != nil)
        }
        shown["metaCompact"] = partHeights["metaCompact"] ?? partHeights["meta"]
        return shown
    }

    /// The top bar, then the art and the rest. Spare height (art capped at 360) goes under the top bar; in a centred
    /// iPad page (Round 32 I1, `centresVertically`) half of it goes below, so the page sits in the middle.
    /// With `lyricsHeight` (lyrics mode, P6), the lyrics are `side` wide and that tall, the compact title line stands
    /// in for the title, and the hint stays out.
    private func stack(_ song: Song, _ player: Player, side: CGFloat, lyricsHeight: CGFloat? = nil, spacing: CGFloat,
                       showsUpNext: Bool, centresVertically: Bool = false) -> some View {
        VStack(spacing: 0) {
            topRow(song)
                .nowPlayingPart("top", into: $partHeights)
                .padding(.bottom, spacing)
            Spacer(minLength: 0)
            VStack(spacing: spacing) {
                artSlot(song, player, side: side, lyricsHeight: lyricsHeight)
                if lyricsHeight != nil {
                    compactMeta(song).nowPlayingPart("metaCompact", into: $partHeights)
                } else {
                    meta(song).nowPlayingPart("meta", into: $partHeights)
                }
                scrubber(song, player).nowPlayingPart("scrubber", into: $partHeights)
                notices(player, showsHint: lyricsHeight == nil, into: $partHeights)
                transport(player).nowPlayingPart("transport", into: $partHeights)
                if showsUpNext, let next = player.queue.nextUp?.song {
                    upNext(next)
                        .fixedSize(horizontal: false, vertical: true)
                        .nowPlayingHeight("upNext", into: $upNextHeight)
                        .nowPlayingProbe("upNext")
                }
                bottomBar.nowPlayingPart("bottom", into: $partHeights)
            }
            if centresVertically { Spacer(minLength: 0) }
        }
        .padding(.horizontal, Tokens.Spacing.xxl)
        .padding(.vertical, Tokens.Spacing.l)
    }

    /// Round 32 I1 (owner, 2026-12-06; PD3, D444): a wide window's two columns. The top bar spans both; the art sits
    /// left; the right column has the title, scrubber, any hint or error, the transport, then Up next (as many songs as
    /// fit) or the lyrics filling the rest, then the bottom row. Nothing scrolls but the lyrics (D43/D47 per column); the
    /// page shows once its parts have measured.
    /// Round 34 I1 (owner, 2026-12-09, D535): the art is the big half, the right column is as tall as the art (the whole
    /// room in lyrics mode), the pair is centred both ways in the room below the top bar, and the top bar is as wide as
    /// the pair, so the close button sits over the art's left edge and the menu over the column's right edge.
    /// Round 35 I2 (owner, 2026-12-11, D550, D551): the views obey the plan exactly: the cover is drawn only inside its
    /// square (`art`), the outer margins are the plan's (matching the gutter), the column matches the art in lyrics mode
    /// too, and Up next is centred in its room, so the height left after whole rows is shared above and below it rather
    /// than left as one band above the bottom row.
    private func columns(_ song: Song, _ player: Player, available size: CGSize) -> some View {
        let plan = columnsPlan(player, available: size)
        let measured = ["top", "meta", "scrubber", "transport", "bottom"].allSatisfy { columnHeights[$0] != nil }
        return VStack(spacing: 0) {
            topRow(song)
                .nowPlayingPart("top", into: $columnHeights)
                .frame(width: plan.pairWidth)
                .padding(.bottom, plan.spacing)
            HStack(alignment: .center, spacing: NowPlayingLayout.columnGap) {
                art(song, player)
                    .frame(width: plan.side, height: plan.side)
                    .nowPlayingProbe("art")
                    .nowPlayingUITestFrame("np-art-frame")   // Round 34 I1: UI tests only
                    .frame(width: plan.leftWidth)
                VStack(spacing: plan.spacing) {
                    meta(song).nowPlayingPart("meta", into: $columnHeights)
                    scrubber(song, player).nowPlayingPart("scrubber", into: $columnHeights)
                    notices(player, showsHint: true, into: $columnHeights)
                    transport(player).nowPlayingPart("transport", into: $columnHeights)
                    columnFiller(player, plan: plan)
                    bottomBar.nowPlayingPart("bottom", into: $columnHeights)
                }
                .frame(width: plan.rightWidth, height: plan.columnHeight)
                .nowPlayingUITestFrame("np-right-column")   // Round 34 I1: UI tests only
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, plan.margin)   // Round 35 I2 (D550)
        .padding(.vertical, Tokens.Spacing.l)
        .opacity(measured ? 1 : 0)
    }

    /// The two columns' plan for a window of `size`, from the right column's own measured parts (D444; fix round 2,
    /// R1: never the single column's). Round 35 I2 (D550): the plan takes the whole page and owns its margins.
    private func columnsPlan(_ player: Player, available size: CGSize) -> NowPlayingLayout.ColumnsPlan {
        let shown = columnHeights.filter { key, _ in
            ["meta", "scrubber", "transport", "bottom"].contains(key)
                || (key == "hint" && model.playbackHint != nil) || (key == "error" && player.lastError != nil)
        }
        return NowPlayingLayout.columnsPlan(page: size, top: columnHeights["top"] ?? Tokens.minHitSize,
                                            rightParts: shown.values.reduce(0, +), rightGaps: shown.count,
                                            rowHeight: upNextHeight, headerHeight: upNextHeadingHeight,
                                            upcoming: player.queue.upcomingCount, lyrics: lyricsMode)
    }

    /// The playback hint (with Dismiss) and the "didn't play" line, each measured for the plan; one builder for the
    /// phone stack and the right column (fix round 1, M4), each measuring into its own `heights` (fix round 2, R1).
    /// Lyrics mode leaves the hint out on the phone (P6).
    private func notices(_ player: Player, showsHint: Bool, into heights: Binding<[String: CGFloat]>) -> some View {
        let p = themed.palette
        return Group {
            if showsHint, let hint = model.playbackHint {
                HStack(alignment: .firstTextBaseline) {
                    Label(hint, systemImage: "info.circle")
                        .font(.footnote).foregroundStyle(p.ink2Color)
                    Spacer(minLength: Tokens.Spacing.s)
                    Button { model.dismissPlaybackHint() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Dismiss")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .nowPlayingPart("hint", into: heights)
            }
            if let error = player.lastError {
                Label("This song didn't play. Try it again, or skip to the next one.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(p.ink2Color)
                    .accessibilityHint(error)
                    .nowPlayingPart("error", into: heights)
            }
        }
    }

    /// The right column's room below the transport: the lyrics in lyrics mode (P6), otherwise Up next. A cross-fade,
    /// none under Reduce Motion (D15).
    private func columnFiller(_ player: Player, plan: NowPlayingLayout.ColumnsPlan) -> some View {
        ZStack(alignment: .top) {
            if lyricsMode {
                LyricsContent { setLyrics(false) }
                    .transition(.opacity)
                    .nowPlayingProbe("lyrics")
            } else if plan.upNextRows > 0 {
                upNextList(player.queue.upcoming(limit: plan.upNextRows), total: player.queue.upcomingCount)
                    .transition(.opacity)
                    .frame(maxHeight: .infinity, alignment: .center)   // Round 35 I2 (D551)
                    .nowPlayingProbe("upNextList")
            }
        }
        .frame(height: plan.fillerHeight)
    }

    /// Round 32 I1 (D444): the songs to come, as many as the right column has room for. One button that opens the
    /// queue, as the phone's single Up next row does; VoiceOver reads the first song and how many follow.
    private func upNextList(_ entries: [QueueEntry], total: Int) -> some View {
        let p = themed.palette
        let first = entries.first?.song
        let more = max(0, total - 1)
        return Button { showsQueue = true } label: {
            VStack(alignment: .leading, spacing: NowPlayingLayout.upNextGap) {
                Text("Up next").font(.footnote.weight(.semibold)).foregroundStyle(p.ink2Color)
                    .nowPlayingHeight("upNextHeading", into: $upNextHeadingHeight)
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    HStack(spacing: Tokens.Spacing.m) {
                        Artwork(entry.song.coverArtId, side: 36) { SleeveArt(image: $0, side: 36) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.song.title).font(.footnote.weight(.semibold)).lineLimit(1)
                            Text(entry.song.artist).font(.caption).foregroundStyle(p.ink2Color).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if index == 0 {
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(p.ink2Color)
                        }
                    }
                    .padding(Tokens.Spacing.s)
                    .background(p.solidSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
                    .modifier(UpNextRowHeight(measures: index == 0, height: $upNextHeight))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(first.map { song in
            "Up next: \(song.title), \(song.artist)" + (more > 0 ? ", then \(more) more" : "")
        } ?? "Up next")
        .accessibilityHint("Opens the queue")
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("np-up-next-list")
    }

    /// The top bar (Signature, Immersive) or the close button and menu (Classic).
    @ViewBuilder
    private func topRow(_ song: Song) -> some View {
        Group {
            if theme.character != .classic {
                topBar(song)
            } else {
                // The grabber alone can't be reached by VoiceOver or Switch Control (H3 M11).
                HStack { closeButton; Spacer(); moreMenu(song) }
            }
        }
        .closesOnSwipeDown { dismiss() }   // Round 32 I3 (D497)
    }

    /// The art, or the lyrics in its place: at the art's size where the page scrolls (accessibility sizes), otherwise
    /// `side` wide and `lyricsHeight` tall (P6). A cross-fade, none under Reduce Motion (D15).
    private func artSlot(_ song: Song, _ player: Player, side: CGFloat, lyricsHeight: CGFloat? = nil) -> some View {
        ZStack {
            if showsLyrics && lyricsAvailable {
                LyricsContent { setLyrics(false) }
                    .transition(.opacity)
            } else {
                art(song, player)
                    .transition(.opacity)
            }
        }
        .frame(width: side, height: lyricsHeight ?? side)
        .nowPlayingProbe(lyricsHeight == nil ? "art" : "lyrics")
        .nowPlayingUITestFrame(lyricsHeight == nil ? "np-art-frame" : "np-lyrics-slot")   // Round 35 I2 review M2: UI tests only
    }

    /// The cover, a little smaller while paused.
    /// Round 35 I2 (owner, 2026-12-11: "The album art is overlapping the content on the right", D551): a cover that
    /// isn't square fills its square and is cropped to it. `SleeveArt` without a side reports the filled picture's own
    /// size (a wide cover came out wider than its square, spilling over the right column in landscape), so it is laid
    /// over a square that takes the slot's proposal and clipped there. A square cover draws exactly as before.
    private func art(_ song: Song, _ player: Player) -> some View {
        Artwork(song.coverArtId, side: 340) { image in
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { SleeveArt(image: image, side: nil) }
                .clipShape(RoundedRectangle(cornerRadius: Tokens.Radius.hero, style: .continuous))
                .nowPlayingUITestFrame("np-art-drawn")   // Round 35 I2: UI tests only, where the cover is drawn
                .artworkTestMarker("np-art-loaded", loaded: image != nil)   // Round 34 I1: UI tests only
        }
        .shadow(color: .black.opacity(0.22), radius: 24, y: 12)
        .scaleEffect(player.isPlaying ? 1 : 0.92)
        .animation(.spring(duration: 0.4), value: player.isPlaying)
        .closesOnSwipeDown { dismiss() }   // Round 32 I3 (D497)
    }

    /// Lyrics mode (P6): the title and artist on one line. The star comes back with the art.
    private func compactMeta(_ song: Song) -> some View {
        let artist = Text(song.artist).font(.subheadline).foregroundStyle(themed.palette.ink2Color)
        return Text("\(Text(song.title).font(.headline))  ·  \(artist)")
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityLabel("\(song.title), \(song.artist)")
            .accessibilityIdentifier("np-title-compact")
    }

    private func setLyrics(_ on: Bool) {
        if reduceMotion { showsLyrics = on }
        else { withAnimation(.easeInOut(duration: 0.25)) { showsLyrics = on } }
    }

    private func topBar(_ song: Song) -> some View {
        HStack {
            closeButton
            Spacer()
            // R10: the album name opens the album.
            Button { if let album = links.album { open(album) } } label: {
                VStack(spacing: 1) {
                    Text("Playing from").font(.caption).foregroundStyle(themed.palette.ink2Color)
                    Text(song.album).font(.footnote.weight(.semibold)).lineLimit(1)
                }
                .frame(minHeight: Tokens.minHitSize)
                .contentShape(Rectangle())
            }
            .disabled(links.album == nil)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the album")
            .accessibilityIdentifier("np-album-link")
            Spacer()
            moreMenu(song)   // R9, in the slot that balanced the close button
        }
        .buttonStyle(.plain)
    }

    private func moreMenu(_ song: Song) -> some View {
        NowPlayingMoreMenu(song: song, lyricsMode: lyricsMode, links: links, open: open)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.down").font(.title3.weight(.semibold))
                .frame(width: Tokens.minHitSize, height: Tokens.minHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)   // Round 32 I1 (PD6): Escape closes it, as on any iPad full-screen page
        .accessibilityLabel("Close Now Playing")
    }

    private func meta(_ song: Song) -> some View {
        let starred = model.isStarred(song)
        let ax = typeSize.isAccessibilitySize
        // The star goes below at accessibility sizes, so a long artist name gets the full width.
        let layout = ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.Spacing.s))
                        : AnyLayout(HStackLayout(alignment: .center, spacing: Tokens.Spacing.m))
        return layout {
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).magpieDisplay(.title2).lineLimit(ax ? nil : 2)
                    .accessibilityIdentifier("np-title")
                // R10: the artist name opens the (primary) artist.
                Button { if let artist = links.artist { open(artist) } } label: {
                    Text(song.artist).font(.title3).foregroundStyle(themed.palette.ink2Color).lineLimit(ax ? nil : 1)
                        .multilineTextAlignment(.leading)
                }
                .buttonStyle(.plain)
                .disabled(links.artist == nil)
                .accessibilityHint("Opens the artist")
                .accessibilityIdentifier("np-artist-link")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { Task { await model.toggleStar(song) } } label: {
                Image(systemName: starred ? "star.fill" : "star")
                    .font(.title3)
                    .foregroundStyle(starred ? themed.palette.accentInkColor : themed.palette.inkColor)
                    .frame(width: Tokens.minHitSize, height: Tokens.minHitSize)
                    .background(themed.palette.solidSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Star")
            .accessibilityAddTraits(starred ? .isSelected : [])
            .sensoryFeedback(.selection, trigger: starred)
        }
    }

    private func scrubber(_ song: Song, _ player: Player) -> some View {
        let duration = max(player.duration ?? song.duration, 1)
        let elapsed = min(scrub.value ?? player.position, duration)
        return VStack(spacing: Tokens.Spacing.xs) {
            Slider(value: Binding(get: { elapsed }, set: { scrub.move(to: $0) { player.seek($0) } }),
                   in: 0...duration) { editing in
                if editing { scrub.begin() } else { scrub.end { player.seek($0) } }
            }
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(DurationText.spoken(elapsed)) of \(DurationText.spoken(duration))")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: player.seek(min(duration, player.position + 15))
                case .decrement: player.seek(max(0, player.position - 15))
                @unknown default: break
                }
            }
            let elapsedText = Text(DurationText.clock(elapsed)).accessibilityHidden(true)   // the slider speaks the time
            let remainingText = Text("-" + DurationText.clock(duration - elapsed)).accessibilityHidden(true)
            // Y3 (item 11): the hallmark follows what plays (none for a transcode), and the line says what you hear.
            let hearing = model.hearing(song)
            let hallmark = hearing.hallmark(model.quality(of: song))   // "Lossless soon" for a kept find (Task 6.2b)
            Group {
                if typeSize.isAccessibilitySize {
                    // Times on their own line, the hallmark below with the full width, so it never hyphenates.
                    VStack(spacing: Tokens.Spacing.xs) {
                        HStack { elapsedText; Spacer(); remainingText }
                        Hallmark(hallmark)
                    }
                } else {
                    HStack {
                        elapsedText
                        Spacer()
                        Hallmark(hallmark)
                        Spacer()
                        remainingText
                    }
                }
            }
            .font(theme.numberFont(.caption))
            .foregroundStyle(themed.palette.ink2Color)
            if let text = hearing.text {
                Text(text)
                    .font(.caption2)
                    .foregroundStyle(themed.palette.ink2Color)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .minimumScaleFactor(typeSize.isAccessibilitySize ? 1 : 0.8)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("now-playing-hearing")
            }
            // R21 (D167): the words that go with the output picker's accent colour (D3).
            if let output {
                Label("Playing on \(output.name)", systemImage: output.symbol)
                    .font(.caption2)
                    .foregroundStyle(themed.palette.ink2Color)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("now-playing-output")
            }
        }
    }

    /// Shuffle | previous | play | next | repeat (R6), spread across the width, so the row's height is unchanged (D43).
    private func transport(_ player: Player) -> some View {
        HStack(spacing: 0) {
            PlayerModeButton(kind: .shuffle)
            Spacer(minLength: 0)
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.title)
                    .frame(width: 60, height: 60)
            }
            .accessibilityLabel("Previous")
            Spacer(minLength: 0)
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 34))
                    .frame(width: 76, height: 76)
                    .background(themed.palette.solidSurfaceColor, in: Circle())
            }
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("np-play-pause")
            Spacer(minLength: 0)
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.title)
                    .frame(width: 60, height: 60)
            }
            .accessibilityLabel("Next")
            Spacer(minLength: 0)
            PlayerModeButton(kind: .repeatMode)
        }
        .frame(maxWidth: .infinity)
        .buttonStyle(.plain)
    }

    private func upNext(_ song: Song) -> some View {
        let ax = typeSize.isAccessibilitySize
        let label = ax ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                       : AnyLayout(HStackLayout(spacing: Tokens.Spacing.m))
        return Button { showsQueue = true } label: {
            HStack(spacing: Tokens.Spacing.m) {
                if !ax { Artwork(song.coverArtId, side: 36) { SleeveArt(image: $0, side: 36) } }
                label {
                    Text("Up next").font(.footnote.weight(.semibold)).foregroundStyle(themed.palette.ink2Color)
                    Text(song.title).font(.footnote).lineLimit(ax ? nil : 1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(themed.palette.ink2Color)
            }
            .padding(Tokens.Spacing.s)
            .background(themed.palette.solidSurfaceColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Up next: \(song.title), \(song.artist)")
        .accessibilityHint("Opens the queue")
        .accessibilityAddTraits(.isButton)
    }

    /// Lyrics | Sleep timer | Play on… | Queue, evenly spaced (R21 added the output picker, D167). The row keeps its
    /// slots while Lyrics is hidden.
    private var bottomBar: some View {
        HStack {
            if lyricsAvailable {
                Button { setLyrics(!showsLyrics) } label: {
                    Image(systemName: showsLyrics ? "quote.bubble.fill" : "quote.bubble")
                        .font(.title3).frame(width: Tokens.minHitSize, height: Tokens.minHitSize)
                }
                .accessibilityLabel("Lyrics")
                .accessibilityAddTraits(showsLyrics ? .isSelected : [])
            } else {
                Color.clear.frame(width: Tokens.minHitSize, height: Tokens.minHitSize).accessibilityHidden(true)
            }
            Spacer()
            SleepTimerMenu()
            Spacer()
            OutputPicker(tint: themed.palette.ink2Color, activeTint: themed.palette.accentInkColor,
                         current: OutputRoute.spoken(output, device: UIDevice.current.model))
                .frame(width: Tokens.minHitSize, height: Tokens.minHitSize)
            Spacer()
            Button { showsQueue = true } label: {
                Image(systemName: "list.bullet").font(.title3).frame(width: Tokens.minHitSize, height: Tokens.minHitSize)
            }
            .accessibilityLabel("Queue")
        }
        .buttonStyle(.plain)
        .foregroundStyle(themed.palette.ink2Color)
    }
}

/// Round 32 I1 (D444): the first Up next row in the right column reports its height, which sets how many rows fit.
private struct UpNextRowHeight: ViewModifier {
    let measures: Bool
    let height: Binding<CGFloat>

    func body(content: Content) -> some View {
        if measures { content.nowPlayingHeight("upNext", into: height) } else { content }
    }
}

private extension View {
    /// Round 32 I1 (PD3): in a regular-width window the page is `width` wide, centred; nil leaves the phone's as it is.
    @ViewBuilder
    func centredColumn(_ width: CGFloat?) -> some View {
        if let width { frame(width: width).frame(maxWidth: .infinity) } else { self }
    }
}

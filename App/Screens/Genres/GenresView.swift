import DesignSystem
import MagpieCore
import Search
import SwiftUI

/// Library › Genres (spec §4, Task 19): Grouped (each group opens to its subgenres) or All genres (A–Z), the choice
/// kept in Preferences. A group's title opens the group page, a subgenre its genre page. Edit renames and hides groups.
/// Round 30 D (D415): New group makes a group of the owner's own (`GenreGroupEditor`).
/// Offline it lists the genres of the songs on the phone.
struct GenresView: View {
    @Environment(AppModel.self) private var model
    @State private var sections: Loadable<[GenreGroupSection]> = .loading
    @State private var genres: Loadable<[Genre]> = .loading
    /// Edit lists every group with genres, hidden ones too.
    @State private var everyGroup: [GenreGroupSection] = []
    @State private var editing = false
    @State private var renaming: GenreGroup?
    @State private var newName = ""
    /// Round 30 D (D415): New group's sheet is up.
    @State private var creatingGroup = false
    /// Round 30 D fix round 1 (I1): the made group Edit's Delete asks about.
    @State private var deleting: GenreGroup?
    /// Round 44 L1 (owner, 2026-12-21; D696): All genres shows one letter alone; nil is every genre.
    @State private var letter: String?
    @Environment(\.dynamicTypeSize) private var typeSize
    private let themed = Themed()

    var body: some View {
        let indexSections = indexSections, indexIds = indexIds   // once per update
        let filtering = model.preferences.genres.mode == .all && !editing
        let activeLetter = filtering ? letter : nil
        let shownGenres = (genres.value ?? []).isEmpty ? [] : LetterFilteredList.shown(genres.value ?? [], letter: activeLetter, sections: indexSections)
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Spacing.l) {
                Picker("Show", selection: mode) {
                    Text("Grouped").tag(GenreViewMode.grouped)
                    Text("All genres").tag(GenreViewMode.all)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Tokens.Spacing.largeTitleMargin)
                .accessibilityIdentifier("genres-mode")
                if model.isOffline {
                    OfflineNotice().padding(.horizontal, Tokens.Spacing.largeTitleMargin)
                }
                if editing {
                    editList
                } else if model.preferences.genres.mode == .grouped {
                    LoadableView(state: sections, retry: load) { sections in
                        if sections.isEmpty { empty } else { GenreGroupRows(sections: sections) }
                    }
                } else {
                    LoadableView(state: genres, retry: load) { genres in
                        if genres.isEmpty { empty } else {
                            if let activeLetter, shownGenres.isEmpty {
                                LetterFilterPlaceholder(kind: .empty, letter: activeLetter, noun: "genres") { letter = nil }
                            }
                            allList(shownGenres, sections: activeLetter == nil ? indexSections : [])
                        }
                    }
                }
            }
            .padding(.vertical, Tokens.Spacing.l)
        }
        // P2: over All genres, or the groups list; not while editing.
        .id(activeLetter ?? "all")
        .letterIndex(available: Set(indexSections.map(\.key)), hidden: editing || indexSections.isEmpty,
                     selected: activeLetter,
                     filter: filtering ? LetterFilterConfig(noun: "genres", count: { shownGenres.count }, clear: { letter = nil }) : nil) { letter in
            if filtering { self.letter = letter; return }   // D696: All genres filters; Grouped keeps its own order
            guard let target = LetterIndex.target(letter, in: indexSections),
                  indexIds.indices.contains(target.range.lowerBound) else { return }
            // Round 24 (D225): All genres has letter headers; a jump lands on the header (grouped has none: the
            // groups keep their own order, not A–Z).
            let headed = model.preferences.genres.mode == .all ? indexSections : []
            withAnimation(nil) {
                proxy.scrollToLetter(index: target.range.lowerBound, sections: headed, itemCount: indexIds.count) {
                    indexIds[$0]
                }
            }
        }
        }
        .refreshable {
            await RefreshSafety.run {   // Round 13 Z2
                if model.isOffline { await model.checkReachability() }
                await load()
            }
        }
        .navigationTitle("Genres")
        .magpieScreen()
        .toolbar {
            if model.preferences.genres.mode == .grouped {
                // Round 30 D (owner, 2026-11-30; D415): a group of the owner's own, named, with the genres they pick.
                if !editing {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(GenreGroupEditorCopy.newGroup, systemImage: "plus") { creatingGroup = true }
                            .accessibilityLabel(GenreGroupEditorCopy.newGroupLabel)
                            .accessibilityIdentifier("genres-new-group")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(editing ? "Done" : "Edit") { editing.toggle() }
                        .accessibilityIdentifier("genres-edit")
                }
            }
        }
        .sheet(isPresented: $creatingGroup) { GenreGroupEditor(editing: nil) }
        .confirmationDialog(GenreGroupEditorCopy.deleteTitle(deleting?.name ?? ""), isPresented: isDeleting,
                            titleVisibility: .visible, presenting: deleting) { group in
            Button(GenreGroupEditorCopy.delete, role: .destructive) { model.deleteGenreGroup(group.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text(GenreGroupEditorCopy.deleteMessage)
        }
        .alert("Rename group", isPresented: isRenaming, presenting: renaming) { group in
            TextField("Name", text: $newName)
            Button("Rename") { model.renameGroup(group.id, to: newName) }
            Button("Cancel", role: .cancel) {}
        } message: { group in
            if let original = GenreGroups.builtIn.first(where: { $0.id == group.id }) {
                Text("Leave it empty to call it \(original.name) again.")
            }
        }
        // Again when offline mode changes, the songs on the phone change, or an override changes the groups.
        .task(id: LoadKey(page: model.offlinePageKey, genres: model.preferences.genres)) { await load() }
    }

    /// The names the letter index runs over (group names in their own order, or genres A–Z) and their row ids.
    private var indexNames: [String] {
        model.preferences.genres.mode == .grouped ? (sections.value ?? []).map(\.group.name) : (genres.value ?? []).map(\.name)
    }
    private var indexIds: [String] {
        model.preferences.genres.mode == .grouped ? (sections.value ?? []).map(\.group.id) : (genres.value ?? []).map(\.name)
    }
    private var indexSections: [LetterIndex.Section] { LetterIndex.sections(indexNames) { $0 } }

    private struct LoadKey: Hashable {
        let page: String
        let genres: GenrePreferences
    }

    private var mode: Binding<GenreViewMode> {
        Binding(get: { model.preferences.genres.mode },
                set: { new in
                    editing = false
                    letter = nil
                    model.updatePreferences { $0.genres.mode = new }
                })
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private var empty: some View {
        ContentUnavailableView("No genres yet", systemImage: "guitars",
                               description: Text(model.isOffline ? GenresCopy.offlineEmpty
                                                                 : "Genres show here once your music is tagged with them."))
            .accessibilityIdentifier("genres-empty")
    }

    /// Round 24 (owner, 2026-11-08): a pinned header per letter past 25 genres, as the other A–Z lists (D225).
    private func allList(_ genres: [Genre], sections: [LetterIndex.Section]) -> some View {
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            LetterSectionedRows(items: genres, sections: sections, id: \.name, pinned: true) { genre in
                GenreRow(genre: genre).id(genre.name)
                Divider().overlay(themed.palette.sepColor).padding(.leading, Tokens.Spacing.margin)
            }
        }
    }

    /// Every group with genres: Rename, and Hide or Show.
    private var editList: some View {
        let p = themed.palette
        let hidden = model.preferences.genres.hidden
        return LazyVStack(spacing: 0) {
            ForEach(everyGroup, id: \.group.id) { section in
                let isHidden = hidden.contains(section.group.id)
                // Stacked at accessibility sizes so the name and both buttons keep their full width (D15).
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: Tokens.Spacing.s))
                    : AnyLayout(HStackLayout(spacing: Tokens.Spacing.m))
                layout {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(section.group.name).font(.body)
                            .foregroundStyle(isHidden ? p.ink2Color : p.inkColor)
                        if isHidden {
                            Label("Hidden", systemImage: "eye.slash").font(.footnote).foregroundStyle(p.ink2Color)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    HStack(spacing: Tokens.Spacing.m) {
                        Button("Rename") {
                            newName = section.group.name
                            renaming = section.group
                        }
                        .frame(minHeight: Tokens.minHitSize)
                        .accessibilityLabel("Rename \(section.group.name)")
                        Button(isHidden ? "Show" : "Hide") { model.setGroupHidden(section.group.id, !isHidden) }
                            .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                            .accessibilityLabel("\(isHidden ? "Show" : "Hide") \(section.group.name)")
                            .accessibilityIdentifier("genre-hide-\(section.group.id)")
                        // Round 30 D fix round 1 (I1, D415): a group made with New group can be deleted here too, even
                        // with none of its genres here now (its page then has nothing to open).
                        if model.isMadeGroup(section.group.id) {
                            Button(GenreGroupEditorCopy.delete, role: .destructive) { deleting = section.group }
                                .frame(minWidth: Tokens.minHitSize, minHeight: Tokens.minHitSize)
                                .accessibilityLabel("\(GenreGroupEditorCopy.delete) \(section.group.name)")
                                .accessibilityIdentifier("genre-delete-\(section.group.id)")
                        }
                    }
                }
                .buttonStyle(.borderless)
                .tint(p.accentInkColor)
                .padding(.horizontal, Tokens.Spacing.margin)
                .frame(minHeight: 52)
                Divider().overlay(p.sepColor).padding(.leading, Tokens.Spacing.margin)
            }
        }
    }

    private func load() async {
        do {
            if editing || model.preferences.genres.mode == .grouped {
                let all = try await model.genreSectionsIncludingHidden()
                everyGroup = all
                let hidden = model.preferences.genres.hidden
                sections = .loaded(all.filter { !hidden.contains($0.group.id) })
            } else {
                genres = .loaded(try await model.allGenres())
            }
        } catch {
            sections = sections.failing(error, noticeTo: model)   // Round 13 Z2: also never for a load cut short
            genres = genres.failing(error)
        }
    }
}

/// Groups that open to their subgenres. The group's title opens the group page; each subgenre opens its genre page.
struct GenreGroupRows: View {
    let sections: [GenreGroupSection]
    @State private var expanded: Set<String> = []
    private let themed = Themed()

    var body: some View {
        let p = themed.palette
        LazyVStack(spacing: 0) {
            ForEach(sections, id: \.group.id) { section in
                DisclosureGroup(isExpanded: isExpanded(section.group.id)) {
                    ForEach(section.genres, id: \.name) { genre in
                        GenreRow(genre: genre).padding(.leading, Tokens.Spacing.l)
                    }
                } label: {
                    NavigationLink(value: Route.genreGroup(id: section.group.id)) {
                        GenreLabel(name: section.group.name, albums: section.albumCount, songs: section.songCount,
                                   font: .title3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("genre-group-\(section.group.id)")
                }
                .tint(p.ink2Color)
                .padding(.horizontal, Tokens.Spacing.margin)
                .id(section.group.id)   // the letter index's target (P2)
                Divider().overlay(p.sepColor).padding(.leading, Tokens.Spacing.margin)
            }
        }
        .foregroundStyle(p.inkColor)
    }

    private func isExpanded(_ id: String) -> Binding<Bool> {
        Binding(get: { expanded.contains(id) },
                set: { if $0 { expanded.insert(id) } else { expanded.remove(id) } })
    }
}

/// A genre that opens its genre page.
struct GenreRow: View {
    let genre: Genre
    private let themed = Themed()

    var body: some View {
        NavigationLink(value: Route.genre(name: genre.name)) {
            GenreLabel(name: genre.name, albums: genre.albumCount, songs: genre.songCount, font: .body,
                       countsKnown: genre.countsKnown)
                .padding(.horizontal, Tokens.Spacing.margin)
        }
        .buttonStyle(.plain)
        .foregroundStyle(themed.palette.inkColor)
        .accessibilityIdentifier("genre-\(genre.name)")
    }
}

/// A name with its album and song counts (in the rounded number face), and a chevron.
struct GenreLabel: View {
    let name: String
    let albums: Int
    let songs: Int
    let font: Font
    /// False when the server gave no counts: none are shown.
    var countsKnown = true
    @Environment(\.magpieTheme) private var theme
    private let themed = Themed()

    var body: some View {
        HStack(spacing: Tokens.Spacing.m) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(font).lineLimit(2)
                if countsKnown {
                    Text(GenreLabel.counts(albums: albums, songs: songs))
                        .font(theme.numberFont(.footnote)).foregroundStyle(themed.palette.ink2Color)
                }
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                .foregroundStyle(themed.palette.ink2Color).accessibilityHidden(true)
        }
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// "1 album, 12 songs".
    static func counts(albums: Int, songs: Int) -> String {
        "\(albums) \(albums == 1 ? "album" : "albums"), \(songs) \(songs == 1 ? "song" : "songs")"
    }
}

/// Round 32 I2 (D450): the empty Genres page offline names the device.
enum GenresCopy {
    static let offlineEmpty = "Genres of the songs on \(DeviceCopy.thisPhone) show here."
}

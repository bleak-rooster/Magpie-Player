import DesignSystem
import MagpieCore
import Search
import SwiftUI

/// Round 30 D (owner, 2026-11-30): "You should be able to create a "custom grouped genre" where you set the name and
/// then select the genres you want to include" (D415). Library › Genres › New group, and the group page's Edit group…:
/// a name, then any number of genres (A–Z, searchable, with album counts). A genre picked stays in its usual group too
/// (Q2). The choice is kept in Preferences (`GenrePreferences.customMembers`); nothing is sent to the server.
struct GenreGroupEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// nil: a new group; otherwise the made group being changed.
    let editing: GenreGroup?
    @State private var name = ""
    /// The picked genres by folded name (`GenreGroups.key`), so one no longer on the server stays picked.
    @State private var picked: Set<String> = []
    @State private var genres: Loadable<[Genre]> = .loading
    @State private var query = ""
    /// Why the last Create or Save couldn't be kept (shown, never dropped silently).
    @State private var refusal: AppModel.GenreGroupRefusal?
    private let themed = Themed()

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField(GenreGroupEditorCopy.name, text: $name, prompt: Text(GenreGroupEditorCopy.namePlaceholder))
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .frame(minHeight: Tokens.minHitSize)
                        .accessibilityLabel(GenreGroupEditorCopy.name)
                        .accessibilityIdentifier("genre-group-name")
                }
                if let message = shownRefusal?.message {
                    Section {
                        Label(message, systemImage: "exclamationmark.circle")
                            .foregroundStyle(themed.palette.inkColor)
                            .accessibilityIdentifier("genre-group-refusal")
                    }
                }
                Section {
                    LoadableView(state: genres, retry: load) { genres in
                        ForEach(shown(genres), id: \.name) { genre in row(genre) }
                    }
                } header: {
                    Text(GenreGroupEditorCopy.genres)
                } footer: {
                    Text(GenreGroupEditorCopy.footer)
                }
            }
            .searchable(text: $query, prompt: GenreGroupEditorCopy.search)
            .navigationTitle(editing == nil ? GenreGroupEditorCopy.newTitle : GenreGroupEditorCopy.editTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? GenreGroupEditorCopy.create : GenreGroupEditorCopy.save, action: confirm)
                        .disabled(!canConfirm)
                        .accessibilityIdentifier("genre-group-confirm")
                }
            }
            .magpieScreen()
        }
        .task {
            if let editing {
                name = editing.name
                picked = model.madeGroupGenres(editing.id)
            }
            await load()
        }
    }

    /// Create (or Save) waits for a name and one genre. Fix round 1 (M4): Create stays off while no more groups fit
    /// (the limit line says why).
    private var canConfirm: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !picked.isEmpty
            && (editing != nil || model.canCreateGroup)
    }

    /// The refusal to show: the last one, or at once when no more groups fit (a new group only).
    private var shownRefusal: AppModel.GenreGroupRefusal? {
        if let refusal { return refusal }
        return editing == nil && !model.canCreateGroup ? .tooManyGroups : nil
    }

    private func shown(_ genres: [Genre]) -> [Genre] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? genres : genres.filter { $0.name.localizedStandardContains(text) }
    }

    private func row(_ genre: Genre) -> some View {
        let key = GenreGroups.key(genre.name)
        let isPicked = picked.contains(key)
        return Button {
            refusal = nil
            if isPicked { picked.remove(key) } else { picked.insert(key) }
        } label: {
            HStack(spacing: Tokens.Spacing.m) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(genre.name).foregroundStyle(themed.palette.inkColor)
                    if genre.countsKnown {
                        Text(GenreGroupEditorCopy.albums(genre.albumCount))
                            .font(.footnote).foregroundStyle(themed.palette.ink2Color)
                    }
                }
                Spacer()
                if isPicked {   // a symbol, and VoiceOver's Selected
                    Image(systemName: "checkmark").font(.body.weight(.semibold))
                        .foregroundStyle(themed.palette.accentInkColor).accessibilityHidden(true)
                }
            }
            .frame(minHeight: Tokens.minHitSize)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("genre-pick-\(genre.name)")
    }

    private func load() async {
        do {
            genres = .loaded(try await model.allGenres())
        } catch {
            genres = genres.failing(error)
        }
    }

    private func confirm() {
        let keys = Array(picked)
        if let editing {
            refusal = model.saveGenreGroup(editing.id, named: name, genres: keys)
        } else {
            switch model.createGenreGroup(named: name, genres: keys) {
            case .success: refusal = nil
            case .failure(let refused): refusal = refused
            }
        }
        if refusal == nil { dismiss() }
    }
}

/// Round 30 D (D415, plan §5.5): the words for genre groups you make.
enum GenreGroupEditorCopy {
    static let newGroup = "New group"
    static let newGroupLabel = "New genre group"
    static let newTitle = "New genre group"
    static let editTitle = "Edit group"
    static let name = "Name"
    static let namePlaceholder = "Late nights"
    static let genres = "Genres"
    static let search = "Search genres"
    static let footer = "A genre you pick stays in its usual group too."
    static let create = "Create"
    static let save = "Save"
    static let editMenu = "Edit group\u{2026}"
    static let deleteMenu = "Delete group\u{2026}"
    static let deleteMessage = "The genres in it stay where they are."
    /// The confirmation's button: the one word check-writes.sh allows as copy (never a request's verb).
    static let delete = AurralDeleteCopy.confirm

    static func deleteTitle(_ name: String) -> String { "Delete \u{201C}\(name)\u{201D}?" }

    /// "1 album", "12 albums".
    static func albums(_ count: Int) -> String { count == 1 ? "1 album" : "\(count) albums" }
}

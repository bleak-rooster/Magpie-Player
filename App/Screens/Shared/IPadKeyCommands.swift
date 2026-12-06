import SwiftUI

/// Round 32 I1 (owner, 2026-12-06: "identical to the ios version without the carplay features"; PD6, D448): the keys an
/// iPad with a keyboard (or an iPhone with one) offers anywhere in the app: Space plays or pauses, ⌘→ and ⌘← skip,
/// ⌘F goes to Search. Holding ⌘ lists them by these titles. The playback keys are greyed and do nothing while nothing
/// is queued (or a preview has the speaker), so none is a dead key; a key typed into a text field stays text.
enum IPadKeyCommand: CaseIterable {
    case playPause, next, previous, search

    var key: KeyEquivalent {
        switch self {
        case .playPause: .space
        case .next: .rightArrow
        case .previous: .leftArrow
        case .search: "f"
        }
    }

    var modifiers: EventModifiers { self == .playPause ? [] : .command }

    /// What the ⌘ overlay lists: plain words, the same as the buttons' VoiceOver labels.
    func title(isPlaying: Bool) -> String {
        switch self {
        case .playPause: isPlaying ? "Pause" : "Play"
        case .next: "Next"
        case .previous: "Previous"
        case .search: "Search"
        }
    }

    /// The playback keys need a song in the queue and no preview playing (a preview has its own Stop, round 14 A2).
    @MainActor func isAvailable(_ model: AppModel) -> Bool {
        switch self {
        case .playPause, .next, .previous: model.player.queue.current != nil && !model.previewPlayer.isActive
        case .search: true
        }
    }

    /// Does what the key says on the one player (PD5: every window shares it) or this window's tabs.
    @MainActor func perform(_ model: AppModel, navigator: TabNavigator) {
        guard isAvailable(model) else { return }
        let player = model.player
        switch self {
        case .playPause:
            // As the mini player's button: after previews paused the song, it resumes it (round 14 A2).
            if model.previewPlayer.offersResume { model.previewPlayer.resumeMain() } else { player.toggle() }
        case .next: player.next()
        case .previous: player.previous()
        case .search: navigator.tab = .search
        }
    }
}

extension View {
    /// Round 32 I1 (PD6, D448): the keys above, for this window's tabs (`navigator`). Invisible buttons that carry the
    /// shortcuts, so SwiftUI registers them with the window and lists them in the ⌘ overlay; VoiceOver never meets them
    /// (the same actions are on screen and in Magic Tap). A page presented over the tabs (Now Playing) carries them too,
    /// since the tabs' keys don't reach past it; there ⌘F also closes the page (`closing`), so Search shows.
    /// `isActive` false registers nothing (fix round 1, M5: the tabs' copy steps aside while Now Playing carries its
    /// own, so the ⌘ overlay lists each key once).
    func iPadKeyCommands(navigator: TabNavigator, isActive: Bool = true, closing: (() -> Void)? = nil) -> some View {
        modifier(IPadKeyCommandsModifier(navigator: navigator, isActive: isActive, closing: closing))
    }
}

private struct IPadKeyCommandsModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let navigator: TabNavigator
    let isActive: Bool
    let closing: (() -> Void)?

    func body(content: Content) -> some View {
        content.background {
            ZStack {
                ForEach(isActive ? IPadKeyCommand.allCases : [], id: \.self) { command in
                    Button(command.title(isPlaying: model.player.isPlaying)) {
                        command.perform(model, navigator: navigator)
                        if command == .search { closing?() }
                    }
                        .keyboardShortcut(command.key, modifiers: command.modifiers)
                        .disabled(!command.isAvailable(model))
                }
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

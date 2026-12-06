import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Round 32 I3 (owner, 2026-12-06; iPad design critique H1, D493): on an iPad there may be several windows, each with
/// its own tabs, all sharing the one `AppModel`. What a screen asks the app to show (Add to playlist, the outside
/// songs' sheets and questions, Replace your queue?, In order / Shuffled, Keep, slskd's page) and the library's
/// notices live on the model, so every window's presenter would show them, and VoiceOver would hear a notice once per
/// window. Each request now shows in one window only: the one the user was in when it was asked for, which is the key
/// window (a tap, a key or a VoiceOver gesture in a window makes it key first). A request from outside any window (the
/// car, a remote command, a notification) goes to the most recently active window. The window is fixed the first time
/// a presenter sees the request and kept while it shows, even if another window becomes active meanwhile; if its window
/// closes, the most recently active of the others takes it. With one window (every iPhone) that window shows
/// everything, exactly as before; a presenter outside any window (hosted tests) shows everything too.
@MainActor @Observable final class AppWindows {
    /// The windows, least recently active first (the key window last).
    @ObservationIgnored private var order: [UUID] = []
    /// Bumped when a window closes, so presenters ask again where what they show belongs.
    private(set) var revision = 0
    /// Each kind of request's window, with the request it was fixed for.
    @ObservationIgnored private var owners: [String: (request: AnyHashable, window: UUID)] = [:]
    /// Tests: what VoiceOver is told (the library's notices announce through here, once per notice).
    @ObservationIgnored var announce: @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

    /// The most recently active window (nil before any window appeared).
    var active: UUID? { order.last }

    /// A window appeared. It is the active one only if it's the first (it becomes key on its own afterwards).
    func opened(_ window: UUID) {
        guard !order.contains(window) else { return }
        order.insert(window, at: 0)
    }

    /// `window` became the key window.
    func activated(_ window: UUID) {
        order.removeAll { $0 == window }
        order.append(window)
    }

    /// `window` closed: what it showed goes to the most recently active of the others.
    func closed(_ window: UUID) {
        order.removeAll { $0 == window }
        owners = owners.filter { $0.value.window != window }
        revision += 1
    }

    /// Whether the presenter in `window` shows the request of `kind` identified by `request` (nil: none is waiting,
    /// which also forgets the kind's window). `window` nil: a presenter outside any window shows everything.
    func shows(_ kind: String, _ request: AnyHashable?, in window: UUID?) -> Bool {
        _ = revision   // a closed window hands its requests on: presenters ask again
        guard let request else {
            owners[kind] = nil
            return false
        }
        guard let window else { return true }
        if let owner = owners[kind], owner.request == request, order.contains(owner.window) {
            return owner.window == window
        }
        guard let target = active else { return true }
        owners[kind] = (request, target)
        return target == window
    }

    /// `source` as this window's presenter sees it: the request when it shows here, nil otherwise (so another window's
    /// sheet never opens here, and closing it here clears it for every window).
    func binding<T>(_ kind: String, _ source: Binding<T?>, identity: @escaping (T) -> AnyHashable,
                    in window: UUID?) -> Binding<T?> {
        Binding(get: { [self] in
                    let value = source.wrappedValue
                    return shows(kind, value.map(identity), in: window) ? value : nil
                },
                set: { source.wrappedValue = $0 })
    }

    /// The same for an `Identifiable` request (its `id` names it).
    func binding<T: Identifiable>(_ kind: String, _ source: Binding<T?>, in window: UUID?) -> Binding<T?> {
        binding(kind, source, identity: { AnyHashable($0.id) }, in: window)
    }

    /// Whether a question (an alert or a dialog) for `value` is up in `window`; setting false clears it.
    func isPresented<T>(_ kind: String, _ value: T?, identity: (T) -> AnyHashable, in window: UUID?,
                        clear: @escaping () -> Void) -> Binding<Bool> {
        let shown = shows(kind, value.map(identity), in: window)
        return Binding(get: { shown }, set: { if !$0 { clear() } })
    }
}

extension EnvironmentValues {
    /// Round 32 I3 (D493): the window this view is in (nil outside `RootView`, as in hosted tests).
    @Entry var appWindow: UUID? = nil
}

extension View {
    /// Round 32 I3 (D493): this view is the window `id`: requests asked for here show here (`AppWindows`).
    func appWindow(_ id: UUID) -> some View { modifier(AppWindowModifier(id: id)) }
}

private struct AppWindowModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: UUID

    func body(content: Content) -> some View {
        content
            .environment(\.appWindow, id)
            #if os(iOS)
            .background { KeyWindowProbe { model.windows.activated(id) }.accessibilityHidden(true) }
            #endif
            .onAppear { model.windows.opened(id) }
            .onDisappear { model.windows.closed(id) }
    }
}

#if os(iOS)
/// Tells `became` each time the window this view is in becomes the key window (and at once if it already is).
private struct KeyWindowProbe: UIViewRepresentable {
    let became: @MainActor () -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.became = became
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) { view.became = became }

    final class ProbeView: UIView {
        var became: (@MainActor () -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: UIWindow.didBecomeKeyNotification, object: nil)
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(becameKey),
                                                   name: UIWindow.didBecomeKeyNotification, object: window)
            if window.isKeyWindow { became?() }
        }

        @objc private func becameKey() { became?() }
    }
}
#endif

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
    /// Fix round 1 (M5): requests whose sheet or question just went away, until it is known why (`dismissed`).
    @ObservationIgnored private var dismissing: [String: AnyHashable] = [:]
    /// Tests: what VoiceOver is told (the library's notices announce through here, once per notice).
    @ObservationIgnored var announce: @MainActor (String) -> Void = { AccessibilityNotification.Announcement($0).post() }

    /// The most recently active window (nil before any window appeared). Fix round 2 (N1): never one whose UIKit
    /// window has gone.
    var active: UUID? {
        schedulePrune()
        return order.last { !isClosing($0) } ?? order.last
    }

    /// The windows open now, least recently active first (tests).
    var open: [UUID] { order }

    /// A window appeared. It is the active one only if it's the first (it becomes key on its own afterwards).
    func opened(_ window: UUID, onClose: (@MainActor () -> Void)? = nil) {
        if let onClose { closers[window] = onClose }
        guard !order.contains(window) else { return }
        order.insert(window, at: 0)
    }

    #if os(iOS)
    /// Fix round 1 (M5): each window's UIKit window, to tell a sheet the user closed from one whose window is closing.
    @ObservationIgnored private var uiWindows: [UUID: WeakWindow] = [:]
    private final class WeakWindow { weak var window: UIWindow?; init(_ window: UIWindow?) { self.window = window } }

    /// The view standing for `window` moved into `ui` (nil: out of any).
    func attach(_ window: UUID, to ui: UIWindow?) { uiWindows[window] = WeakWindow(ui) }
    #endif

    /// Whether `window` is going away: its UIKit window is gone, hidden or out of its scene.
    private func isClosing(_ window: UUID) -> Bool {
        #if os(iOS)
        guard let box = uiWindows[window] else { return false }
        guard let ui = box.window else { return true }
        return ui.isHidden || ui.windowScene == nil || ui.rootViewController == nil
        #else
        return false
        #endif
    }

    /// `window` became the key window.
    func activated(_ window: UUID) {
        pruneGone()
        order.removeAll { $0 == window }
        order.append(window)
    }

    /// `window` closed: what it showed goes to the most recently active of the others. True if it was open.
    @discardableResult func closed(_ window: UUID) -> Bool {
        guard order.contains(window) else { return false }
        order.removeAll { $0 == window }
        owners = owners.filter { $0.value.window != window }
        #if os(iOS)
        uiWindows[window] = nil
        #endif
        revision += 1
        closers.removeValue(forKey: window)?()   // fix round 3 (m3): once, whichever signal closed it
        return true
    }

    /// Fix round 3 (m3): each window's close (I1's `WindowPhases`), run once by `closed`.
    @ObservationIgnored private var closers: [UUID: @MainActor () -> Void] = [:]
    @ObservationIgnored private var prunePending = false

    /// Fix round 3 (m3): a window can be freed without either close signal (its scene released without the view
    /// leaving its UIKit window, or a disappear while the UIKit window still looked alive). One whose UIKit window is
    /// gone is closed here: its requests hand over and its close runs.
    func pruneGone() {
        #if os(iOS)
        for window in order where uiWindows[window] != nil && uiWindows[window]?.window == nil {
            closed(window)
        }
        #endif
    }

    /// From inside a view update, the prune waits for the next main-actor turn (closing bumps `revision`).
    private func schedulePrune() {
        #if os(iOS)
        guard !prunePending, order.contains(where: { uiWindows[$0] != nil && uiWindows[$0]?.window == nil }) else { return }
        prunePending = true
        Task { @MainActor [self] in
            prunePending = false
            pruneGone()
        }
        #endif
    }

    /// Fix round 2 (N1): the window's view disappeared or left its UIKit window. That is a close only if the UIKit
    /// window itself is going away (or none was ever seen); a full-screen cover over the tabs (iPad Now Playing) leaves
    /// it visible and in its scene, so nothing changes. True if the window closed now.
    func closeIfGone(_ window: UUID) -> Bool {
        #if os(iOS)
        if uiWindows[window] != nil, !isClosing(window) { return false }
        #endif
        return closed(window)
    }

    /// Fix round 2 (N1): whether a sheet's or question's window is closing, from its UIKit window alone (order
    /// membership only when no UIKit window was ever seen for it).
    private func isGoing(_ window: UUID) -> Bool {
        #if os(iOS)
        if uiWindows[window] != nil { return isClosing(window) }
        #endif
        return !order.contains(window)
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
        if dismissing[kind] == request { return false }   // fix round 1 (M5): closed, being cleared
        schedulePrune()
        if let owner = owners[kind], owner.request == request, order.contains(owner.window), !isClosing(owner.window) {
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
                set: { [self] new in
                    guard new == nil else { return source.wrappedValue = new }
                    dismissed(kind, source.wrappedValue.map(identity), in: window,
                              current: { source.wrappedValue.map(identity) }) { source.wrappedValue = nil }
                })
    }

    /// The same for an `Identifiable` request (its `id` names it).
    func binding<T: Identifiable>(_ kind: String, _ source: Binding<T?>, in window: UUID?) -> Binding<T?> {
        binding(kind, source, identity: { AnyHashable($0.id) }, in: window)
    }

    /// Whether a question (an alert or a dialog) for `current()` is up in `window`; setting false clears it.
    func isPresented<T>(_ kind: String, _ current: @escaping () -> T?, identity: @escaping (T) -> AnyHashable,
                        in window: UUID?, clear: @escaping () -> Void) -> Binding<Bool> {
        let shown = shows(kind, current().map(identity), in: window)
        return Binding(get: { shown }, set: { [self] presented in
            guard !presented else { return }
            dismissed(kind, current().map(identity), in: window, current: { current().map(identity) }, clear: clear)
        })
    }

    /// Fix round 1 (M5): a sheet or question went away in `window`. It is hidden at once; on the next turn of the main
    /// actor, if `window` is still open (the user closed it), the request is cleared, unless another one replaced it
    /// meanwhile. If it went away because its window closed, it stays asked for and the most recently active of the
    /// other windows shows it. Outside any window it is cleared at once, as before.
    private func dismissed(_ kind: String, _ request: AnyHashable?, in window: UUID?, current: @escaping () -> AnyHashable?,
                           clear: @escaping () -> Void) {
        guard let window else { return clear() }
        guard let request else { return }
        dismissing[kind] = request
        Task { @MainActor [self] in
            if dismissing[kind] == request { dismissing[kind] = nil }
            if !isGoing(window) {
                if current() == request { clear() }
            } else {
                revision += 1   // its window closed: another window shows it now
            }
        }
    }
}

extension EnvironmentValues {
    /// Round 32 I3 (D493): the window this view is in (nil outside `RootView`, as in hosted tests).
    @Entry var appWindow: UUID? = nil
}

extension View {
    /// Round 32 I3 (D493): this view is the window `id`: requests asked for here show here (`AppWindows`).
    /// Fix round 2 (N1): `onClose` runs once, when the window really closes (I1's `WindowPhases` follows it).
    func appWindow(_ id: UUID, onClose: @escaping @MainActor () -> Void = {}) -> some View {
        modifier(AppWindowModifier(id: id, onClose: onClose))
    }
}

private struct AppWindowModifier: ViewModifier {
    @Environment(AppModel.self) private var model
    let id: UUID
    let onClose: @MainActor () -> Void

    func body(content: Content) -> some View {
        content
            .environment(\.appWindow, id)
            #if os(iOS)
            .background {
                KeyWindowProbe(became: { model.windows.activated(id) }, moved: { ui in
                    model.windows.attach(id, to: ui)
                    if ui == nil { _ = model.windows.closeIfGone(id) }   // fix round 2 (N1): torn down
                })
                    .accessibilityHidden(true)
            }
            #endif
            .onAppear { model.windows.opened(id, onClose: onClose) }
            .onDisappear { _ = model.windows.closeIfGone(id) }
    }
}

#if os(iOS)
/// Tells `became` each time the window this view is in becomes the key window (and at once if it already is).
private struct KeyWindowProbe: UIViewRepresentable {
    let became: @MainActor () -> Void
    let moved: @MainActor (UIWindow?) -> Void

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.became = became
        view.moved = moved
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.became = became
        view.moved = moved
    }

    final class ProbeView: UIView {
        var became: (@MainActor () -> Void)?
        var moved: (@MainActor (UIWindow?) -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            NotificationCenter.default.removeObserver(self, name: UIWindow.didBecomeKeyNotification, object: nil)
            NotificationCenter.default.removeObserver(self, name: UIScene.didDisconnectNotification, object: nil)
            moved?(window)   // fix round 1 (M5); fix round 2 (N1): nil when the window is torn down
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(becameKey),
                                                   name: UIWindow.didBecomeKeyNotification, object: window)
            // Fix round 3 (m3): the window's scene going away closes it, as leaving the window does.
            if let scene = window.windowScene {
                NotificationCenter.default.addObserver(self, selector: #selector(sceneGone),
                                                       name: UIScene.didDisconnectNotification, object: scene)
            }
            if window.isKeyWindow { became?() }
        }

        @objc private func becameKey() { became?() }
        @objc private func sceneGone() { moved?(nil) }
    }
}
#endif

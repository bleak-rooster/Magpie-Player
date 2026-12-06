import SwiftUI
import UIKit

/// Round 32 T3 (owner, 2026-12-06; plan §5.9, D473): the scrubber as the Siri Remote sees it. A focusable UIKit view,
/// because SwiftUI's move commands can't tell a swipe from a click: a horizontal pan on the touch surface reports the
/// points moved; a click in the centre, or on the left or right edge, reports itself; Back is offered to the scrub
/// first and passed on when the scrub doesn't take it (never trapped). Vertical swipes move focus as usual.
struct TVScrubSurface: UIViewRepresentable {
    var onSwipe: @MainActor (_ points: Double, _ across: Double) -> Void
    var onSelect: @MainActor () -> Void
    var onEdge: @MainActor (_ forward: Bool) -> Void
    /// True when the scrub took Back.
    var onBack: @MainActor () -> Bool
    var onFocus: @MainActor (Bool) -> Void

    func makeUIView(context: Context) -> TVScrubView {
        let view = TVScrubView()
        view.handlers = self
        return view
    }

    func updateUIView(_ view: TVScrubView, context: Context) {
        view.handlers = self
    }
}

final class TVScrubView: UIView, UIGestureRecognizerDelegate {
    var handlers: TVScrubSurface?
    /// A swipe across this many points of the touch surface is the whole song.
    static let surfaceWidth: Double = 1920
    private var lastX: Double = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
        pan.delegate = self
        addGestureRecognizer(pan)
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { nil }

    override var canBecomeFocused: Bool { true }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        handlers?.onFocus(isFocused)
    }

    /// Only a sideways swipe scrubs; up and down move focus.
    override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
        let v = pan.velocity(in: self)
        return abs(v.x) > abs(v.y)
    }

    @objc private func panned(_ pan: UIPanGestureRecognizer) {
        let x = Double(pan.translation(in: self).x)
        switch pan.state {
        case .began:
            lastX = 0
            fallthrough
        case .changed:
            let delta = x - lastX
            lastX = x
            if delta != 0 { handlers?.onSwipe(delta, Self.surfaceWidth) }
        default:
            lastX = 0
        }
    }

    /// Back taken by the scrub at its press, so its release is swallowed too (began and ended stay paired).
    private var backTaken = false

    /// Back is offered to the scrub when it goes down: taken (the marker goes) or passed on whole.
    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var passed = Set<UIPress>()
        for press in presses {
            switch press.type {
            case .select, .leftArrow, .rightArrow: break
            case .menu:
                backTaken = handlers?.onBack() == true
                if !backTaken { passed.insert(press) }
            default: passed.insert(press)
            }
        }
        if !passed.isEmpty { super.pressesBegan(passed, with: event) }
    }

    /// A click acts when it comes up, as a button does.
    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var passed = Set<UIPress>()
        for press in presses {
            switch press.type {
            case .select: handlers?.onSelect()
            case .leftArrow: handlers?.onEdge(false)
            case .rightArrow: handlers?.onEdge(true)
            case .menu:
                if !backTaken { passed.insert(press) }
                backTaken = false
            default: passed.insert(press)
            }
        }
        if !passed.isEmpty { super.pressesEnded(passed, with: event) }
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let passed = presses.filter { $0.type != .menu || !backTaken }
        if presses.contains(where: { $0.type == .menu }) { backTaken = false }
        if !passed.isEmpty { super.pressesCancelled(passed, with: event) }
    }
}

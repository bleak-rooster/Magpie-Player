import DesignSystem
import Foundation
import Observation
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Round 30 C fix round 2 (re-review R1, no dead buttons; D408): when a sign-out cut short left this account's music
/// marked for erasing and the erase can't finish (`finishScopeTombstone`), downloads stay off for now. Then the Download
/// capsule is hidden, Downloads and Settings › Downloads say so in one line, and every return to the foreground tries
/// `startDownloads` again; the line goes once it succeeds.
///
/// `AppModel` can't gain stored properties outside `AppModel.swift`, so the flag lives in an observable store keyed by
/// the model's identity (each test's model has its own), checked against a weak reference to its owner (fix round 3,
/// m1: a model made later at a reused address starts clear).
@MainActor @Observable final class DownloadsAvailability {
    static let shared = DownloadsAvailability()
    private(set) var unavailable: Set<ObjectIdentifier> = []
    @ObservationIgnored private var foregroundWatches: [ObjectIdentifier: NSObjectProtocol] = [:]
    /// Fix round 3 (m1): which model each entry belongs to, held weakly: a later model at a reused address never reads
    /// another's flag (the dead model's reference is nil).
    @ObservationIgnored private var owners: [ObjectIdentifier: WeakModel] = [:]

    private final class WeakModel {
        weak var model: AppModel?
        init(_ model: AppModel) { self.model = model }
    }

    func isUnavailable(_ model: AppModel) -> Bool {
        let id = ObjectIdentifier(model)
        return unavailable.contains(id) && owners[id]?.model === model
    }

    func set(_ on: Bool, for model: AppModel) {
        let id = ObjectIdentifier(model)
        if on {
            let sameOwner = owners[id]?.model === model
            owners[id] = WeakModel(model)
            if !unavailable.contains(id) { unavailable.insert(id) }
            // A watch left by a dead model at this address goes; this model's own is kept.
            if !sameOwner, let stale = foregroundWatches.removeValue(forKey: id) {
                NotificationCenter.default.removeObserver(stale)
            }
            watchForeground(model, id: id)
        } else {
            owners[id] = nil
            if unavailable.contains(id) { unavailable.remove(id) }
            if let watch = foregroundWatches.removeValue(forKey: id) { NotificationCenter.default.removeObserver(watch) }
        }
    }

    private func watchForeground(_ model: AppModel, id: ObjectIdentifier) {
        #if os(iOS)
        guard foregroundWatches[id] == nil else { return }
        foregroundWatches[id] = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak model] _ in
            MainActor.assumeIsolated { model?.retryDownloadsIfUnavailable() }
        }
        #endif
    }
}

extension AppModel {
    /// Downloads couldn't start this session (the erase a sign-out asked for didn't finish).
    var downloadsUnavailable: Bool {
        get { DownloadsAvailability.shared.isUnavailable(self) }
        set { DownloadsAvailability.shared.set(newValue, for: self) }
    }

    /// The foreground retry: `startDownloads` again while the flag is set (it clears the flag on success).
    func retryDownloadsIfUnavailable() {
        guard downloadsUnavailable, session != nil else { return }
        startDownloads()
    }
}

/// Round 30 C fix round 2 (R1): the one line Downloads and Settings › Downloads show while downloads can't start.
struct DownloadsUnavailableLine: View {
    static let text = "Downloads can\u{2019}t start right now. Close and reopen Magpie to try again."
    static let symbol = "exclamationmark.triangle"
    private let themed = Themed()

    var body: some View {
        Label(Self.text, systemImage: Self.symbol)
            .font(.footnote)
            .foregroundStyle(themed.palette.ink2Color)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("downloads-unavailable")
    }
}

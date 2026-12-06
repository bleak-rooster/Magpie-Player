import Foundation
import UIKit

/// Round 32 I2 (owner, 2026-12-06: "an ipad version that is identical to the ios version without the carplay
/// features"; plan PD7): the words that name the device the music is on. On an iPhone they are today's ("this iPhone",
/// "this phone", "your iPhone", "your phone"); on an iPad every one reads "this iPad" / "your iPad" (D450).
///
/// Decided by idiom, not by width (unlike the layout, PD4): the copy names the device, which a narrow Split View
/// window doesn't change. Product code never spells a phone word itself; `DeviceCopyTests.noPhoneWordLeftInProductCopy`
/// scans for one (D451). The car's own copy stays as it is: a car only ever connects to an iPhone.
enum DeviceCopy {
    enum Device: Sendable, Equatable {
        case phone, pad
    }

    /// The words for one device.
    struct Words: Sendable, Equatable {
        /// "this iPhone" / "this iPad".
        let thisIPhone: String
        /// "this phone" / "this iPad".
        let thisPhone: String
        /// "your iPhone" / "your iPad".
        let yourIPhone: String
        /// "your phone" / "your iPad".
        let yourPhone: String
        /// The device's SF Symbol ("iphone" / "ipad").
        let symbol: String
    }

    static func words(for device: Device) -> Words {
        switch device {
        case .phone: Words(thisIPhone: "this iPhone", thisPhone: "this phone", yourIPhone: "your iPhone",
                           yourPhone: "your phone", symbol: "iphone")
        case .pad: Words(thisIPhone: "this iPad", thisPhone: "this iPad", yourIPhone: "your iPad",
                         yourPhone: "your iPad", symbol: "ipad")
        }
    }

    /// This device, read once. Copy is usually first read on the main actor (a view's body, `AppModel`), where the
    /// idiom is asked directly; a first read elsewhere falls back to the model identifier, which can't block on the
    /// main thread.
    static let current: Device = {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone }
        }
        return device(modelIdentifier: modelIdentifier(), iOSAppOnMac: ProcessInfo.processInfo.isiOSAppOnMac)
    }()

    /// "iPad…" (the hardware's, or the simulator's own) is an iPad; anything else, or nothing, is a phone. Fix round 1
    /// (review M2): the app running "Designed for iPad" on a Mac is the iPad app (its idiom is `.pad`), so it is an
    /// iPad here too, whatever the Mac's model identifier says.
    static func device(modelIdentifier: String?, iOSAppOnMac: Bool = false) -> Device {
        if iOSAppOnMac { return .pad }
        return modelIdentifier?.hasPrefix("iPad") == true ? .pad : .phone
    }

    private static func modelIdentifier() -> String? {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    static var thisIPhone: String { words(for: current).thisIPhone }
    static var thisPhone: String { words(for: current).thisPhone }
    static var yourIPhone: String { words(for: current).yourIPhone }
    static var yourPhone: String { words(for: current).yourPhone }
    static var symbol: String { words(for: current).symbol }

    /// The words at the start of a sentence: "This iPad", "Your iPhone".
    static func capitalised(_ words: String) -> String {
        guard let first = words.first else { return words }
        return first.uppercased() + words.dropFirst()
    }
}

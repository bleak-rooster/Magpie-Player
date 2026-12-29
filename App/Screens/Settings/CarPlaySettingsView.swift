import MagpieCore
import SwiftUI

/// Settings › CarPlay (round 13 items 10 and 11): the tab between Library and Search, and what the car's Home shows.
struct CarPlaySettingsView: View {
    @Environment(AppModel.self) private var model

    /// The row's line in Settings: "Playlists tab · Home as on iPhone".
    static func summary(_ car: CarPlayPreferences, discoverSetUp: Bool) -> String {
        "\(car.tab(discoverSetUp: discoverSetUp).title) tab \u{00B7} " + (car.home == nil ? "Home as on iPhone" : "Own Home")
    }

    var body: some View {
        let car = model.preferences.carPlay
        let discover = model.aurralSetUp
        List {
            Section {
                Picker("Third tab", selection: Binding(get: { car.tab(discoverSetUp: discover) },
                                                       set: { tab in model.updatePreferences { $0.carPlay.thirdTab = tab } })) {
                    ForEach(CarPlayTab.choices(discoverSetUp: discover), id: \.self) { tab in
                        Label(tab.title, systemImage: tab.symbol).tag(tab)
                    }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("carplay-third-tab")
            } footer: {
                Text("The tab between Library and Search.")
            }
            Section {
                NavigationLink {
                    CarPlayHomeLayoutView()
                } label: {
                    LabeledContent("Home", value: car.home == nil ? "As on iPhone" : "Own")
                }
                .accessibilityIdentifier("carplay-home")
            } footer: {
                Text("Choose the shelves CarPlay's Home shows, and their order.")
            }
            // Round 27 H (owner, 2026-11-14): flows and playlists combined in the car (D300); only with Aurral.
            if Self.showsFlowsWithPlaylists(model) {
                Section {
                    Toggle(CarPlayFlowsCopy.toggle, isOn: Binding(
                        get: { car.flowsWithPlaylists },
                        set: { on in model.updatePreferences { $0.carPlay.flowsWithPlaylists = on } }))
                        .accessibilityIdentifier("carplay-flows-with-playlists")
                } footer: {
                    Text(CarPlayFlowsCopy.footer)
                }
            }
        }
        .navigationTitle("CarPlay")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Round 27 H (D300): the switch shows only while Aurral is set up (without it there are no flows to mix in).
    static func showsFlowsWithPlaylists(_ model: AppModel) -> Bool { model.aurralSetUp }
}

/// Round 27 H (D300): the words for Settings › CarPlay › Flows with your playlists (Settings may name Aurral).
enum CarPlayFlowsCopy {
    static let toggle = "Flows with your playlists"
    /// Fix round 1 (M1; amends plan §8): true whatever the third tab is (a Discover tab the owner chose stays).
    static let footer = "Your flows and Aurral playlists also appear in the car\u{2019}s Playlists list, A to Z."
}

/// Settings › CarPlay › Home: the car's shelves, ordered and switched on or off. Until changed it is the phone's Home
/// (Settings › Home & Library › Home); "Same as iPhone" goes back to following it.
/// Round 47 C2 (owner item 4, Q3; D740): Jump back in is listed first and stays first (a move that would take it down,
/// or put another shelf above it, is put back), as the car shows it; its switch still works.
struct CarPlayHomeLayoutView: View {
    @Environment(AppModel.self) private var model

    /// Under Jump back in's switch.
    static let jumpBackInFooter = "Always first on CarPlay\u{2019}s Home while it\u{2019}s on"

    static func footer(_ shelf: CarPlayHomeShelf) -> String? {
        shelf == .jumpBackIn ? jumpBackInFooter : HomeLayoutView.footer(shelf.section)
    }

    var body: some View {
        let phone = model.preferences.layout.home
        let following = model.preferences.carPlay.home == nil
        OrderedVisibilityEditor(
            title: "CarPlay Home",
            list: Binding(get: { model.preferences.carPlay.homeList(following: model.preferences.layout.home).jumpBackInFirst },
                          set: { list in model.updatePreferences { $0.carPlay.home = list.jumpBackInFirst } }),
            defaults: CarPlayPreferences.defaultValue.homeList(following: phone).jumpBackInFirst,
            label: \.title,
            footer: { Self.footer($0) }) {
            Section {
                Toggle("Same as iPhone", isOn: Binding(
                    get: { following },
                    set: { on in
                        model.updatePreferences {
                            $0.carPlay.home = on ? nil : $0.carPlay.homeList(following: $0.layout.home)
                        }
                    }))
                .accessibilityIdentifier("carplay-home-follow")
            } footer: {
                Text("While this is on, CarPlay's Home follows your iPhone's Home. Changing anything here turns it off.")
            }
        }
    }
}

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
/// Round 47 C2 (owner item 4, Q3; D740): Jump back in always comes first on the car's Home while it is on, so it is its
/// own fixed row above the list (its switch, and while on the line saying so). Fix round 1 (I1, M3): the list the editor
/// reorders holds only the other shelves, so every move it offers is real and none crosses Jump back in.
/// Round 47 A4 (C2 re-review m1): the row is the list's first section and scrolls with it; as a band pinned over the list
/// (`.safeAreaInset`) it took about 350 pt of the screen at the largest accessibility size.
struct CarPlayHomeLayoutView: View {
    @Environment(AppModel.self) private var model

    /// Under Jump back in's switch while it is on (M3).
    static let jumpBackInFooter = "Always first on CarPlay\u{2019}s Home while it\u{2019}s on"

    static func jumpBackInHint(on: Bool) -> String? { on ? jumpBackInFooter : nil }

    /// What the editor reorders: every shelf but Jump back in, in the car's order.
    static func editorList(_ full: OrderedVisibility<CarPlayHomeShelf>) -> OrderedVisibility<CarPlayHomeShelf> {
        OrderedVisibility(full.entries.filter { $0.item != .jumpBackIn })
    }

    /// What is saved: Jump back in first, switched as `visible`, then the edited shelves as they are.
    static func saving(_ edited: OrderedVisibility<CarPlayHomeShelf>,
                       jumpBackIn visible: Bool) -> OrderedVisibility<CarPlayHomeShelf> {
        OrderedVisibility([.init(item: .jumpBackIn, visible: visible)] + editorList(edited).entries)
    }

    var body: some View {
        let phone = model.preferences.layout.home
        let following = model.preferences.carPlay.home == nil
        let full = model.preferences.carPlay.homeList(following: phone)
        let jumpOn = full.entries.first { $0.item == .jumpBackIn }?.visible ?? false
        let defaults = CarPlayPreferences.defaultValue.homeList(following: phone)
        let defaultOn = defaults.entries.first { $0.item == .jumpBackIn }?.visible ?? true
        OrderedVisibilityEditor(
            title: "CarPlay Home",
            list: Binding(get: { Self.editorList(model.preferences.carPlay.homeList(following: model.preferences.layout.home)) },
                          set: { list in
                              model.updatePreferences { prefs in
                                  let on = prefs.carPlay.homeList(following: prefs.layout.home).entries
                                      .first { $0.item == .jumpBackIn }?.visible ?? false
                                  prefs.carPlay.home = Self.saving(list, jumpBackIn: on)
                              }
                          }),
            defaults: Self.editorList(defaults),
            label: \.title,
            footer: { HomeLayoutView.footer($0.section) },
            leading: { Section { jumpBackInRow(on: jumpOn) } },
            extra: {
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
            },
            reset: { model.updatePreferences { $0.carPlay.home = Self.saving(defaults, jumpBackIn: defaultOn) } },
            isDefault: Self.saving(full, jumpBackIn: jumpOn) == Self.saving(defaults, jumpBackIn: defaultOn))
    }

    /// Jump back in's fixed row: its switch, and while it is on the line saying it is always first. Never reorders.
    private func jumpBackInRow(on: Bool) -> some View {
        Toggle(isOn: Binding(
            get: { on },
            set: { visible in
                model.updatePreferences { prefs in
                    let full = prefs.carPlay.homeList(following: prefs.layout.home)
                    prefs.carPlay.home = Self.saving(Self.editorList(full), jumpBackIn: visible)
                }
            })) {
            VStack(alignment: .leading, spacing: 2) {
                Text(CarPlayHomeShelf.jumpBackIn.title)
                if let hint = Self.jumpBackInHint(on: on) {
                    Text(hint).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("layout-jumpBackIn")
    }
}

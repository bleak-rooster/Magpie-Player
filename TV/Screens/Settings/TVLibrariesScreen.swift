import MagpieCore
import NavidromeKit
import SwiftUI
import TVCore

/// Round 32 T4 (owner, 2026-12-06): Settings › Libraries on the TV (plan §5.10; D480): each of the server's libraries
/// with a checkmark choice of Main or Finds ("Not shown" deferred, D480). Kept on this TV only; nothing is sent.
struct TVLibrariesScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let settings = model.settings
        List {
            if let libraries = settings.libraries {
                if libraries.list.isEmpty {
                    Text("Your libraries show here once your music server answers.")
                        .foregroundStyle(.secondary)
                }
                ForEach(libraries.list) { library in
                    Section(library.name.isEmpty ? "Library \(library.id)" : library.name) {
                        ForEach(TVLibraryRole.allCases, id: \.self) { role in
                            let chosen = libraries.roles.role(of: library.id) == role
                            Button { settings.choose(role, for: library.id) } label: {
                                HStack {
                                    Text(role.title)
                                    Spacer()
                                    if chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                                }
                            }
                            .accessibilityValue(chosen ? "Chosen" : "")
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                            .accessibilityIdentifier("tv-library-\(library.id)-\(role.rawValue)")
                        }
                    }
                }
                Section {} footer: { Text(TVCopy.librariesFooter) }
            }
        }
        .navigationTitle("Libraries")
    }
}

/// Round 32 T4 (owner, 2026-12-06): Settings › Streaming quality (PD13): the presets, Original by default.
struct TVQualityScreen: View {
    @Environment(TVModel.self) private var model

    var body: some View {
        let settings = model.settings
        List {
            ForEach(StreamQuality.allCases, id: \.self) { quality in
                let chosen = settings.streamingQuality == quality
                Button { settings.streamingQuality = quality } label: {
                    HStack {
                        Text(quality.title)
                        Spacer()
                        if chosen { Image(systemName: "checkmark").accessibilityHidden(true) }
                    }
                }
                .accessibilityValue(chosen ? "Chosen" : "")
                .accessibilityAddTraits(chosen ? .isSelected : [])
                .accessibilityIdentifier("tv-quality-\(quality.rawValue)")
            }
        }
        .navigationTitle("Streaming quality")
    }
}

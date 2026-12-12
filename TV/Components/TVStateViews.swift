import NavidromeKit
import SwiftUI
import TVCore

/// Round 32 T2 (owner, 2026-12-06): what a screen shows while it reads, when the read failed, and when there is
/// nothing (plan §5.4 "Loading…", §5.11; D465). Text plus a symbol; the only button acts (Try Again reads again).
struct TVLoadingView: View {
    var body: some View {
        Label(TVBrowseCopy.loading, systemImage: "hourglass")
            .font(.callout).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 200)
    }
}

struct TVUnreachableView: View {
    let retry: () async -> Void

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 80)).accessibilityHidden(true)
            Text(TVBrowseCopy.unreachableTitle).font(.title2.weight(.semibold))
            Text(TVBrowseCopy.unreachableLine).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button(TVBrowseCopy.tryAgain) { Task { await retry() } }
                .accessibilityIdentifier("tv-try-again")
        }
        .frame(maxWidth: .infinity, minHeight: 400)
    }
}

struct TVEmptyView: View {
    let title: String
    let line: String?
    let symbol: String

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: symbol).font(.system(size: 80)).accessibilityHidden(true)
            Text(title).font(.title2.weight(.semibold))
            if let line { Text(line).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity, minHeight: 400)
        .accessibilityElement(children: .combine)
    }
}

/// Reads `load` once per appearance and shows its state: "Loading…", the content, or "Can't reach your music" with
/// Try Again.
struct TVLoaded<Value, Content: View>: View {
    let load: () async throws -> Value
    @ViewBuilder let content: (Value) -> Content
    @State private var state: Phase = .loading

    /// Round 37 A (D573): `gone`, the music server said it isn't there (deleted elsewhere): said plainly, never "can't
    /// reach your music".
    enum Phase { case loading, loaded(Value), failed, gone }

    var body: some View {
        Group {
            switch state {
            case .loading: TVLoadingView()
            case .failed: TVUnreachableView { await read() }
            case .gone: TVEmptyView(title: TVBrowseCopy.goneTitle, line: TVBrowseCopy.goneLine, symbol: TVBrowseCopy.goneSymbol)
                .accessibilityIdentifier("tv-gone")
            case .loaded(let value): content(value)
            }
        }
        .task { if case .loading = state { await read() } }
    }

    private func read() async {
        state = .loading
        do { state = .loaded(try await load()) } catch { state = NavidromeError.isGone(error) ? .gone : .failed }
    }
}

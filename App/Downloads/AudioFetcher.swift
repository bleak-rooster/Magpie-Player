import Foundation
import MagpieCore

/// Round 29 E1 fix round 1 (task I4, D382): the library answered 429 for a file: the download waits `retryAfter`
/// seconds (1…900) and is never "Couldn't download".
struct AudioFetchBusy: Error, Equatable {
    var retryAfter: Int

    /// `Retry-After` in seconds; 60 when it is missing or not a number of seconds (an HTTP date reads as 60 too).
    static func retryAfter(_ header: String?) -> Int {
        guard let header, let seconds = Int(header.trimmingCharacters(in: .whitespaces)) else { return 60 }
        return min(max(seconds, 1), 900)
    }
}

/// Bytes received so far and bytes expected (-1 or 0 when the server didn't say).
typealias FetchProgress = @Sendable (_ received: Int64, _ expected: Int64) -> Void

/// Fetches one audio file (or cover) to a temporary file the caller then owns.
protocol AudioFetching: Sendable {
    func fetch(_ url: URL, allowsCellular: Bool) async throws -> (file: URL, mimeType: String?)
    /// The same, reporting progress (P1, Downloading now) at most about 4 times a second.
    func fetch(_ url: URL, allowsCellular: Bool, progress: @escaping FetchProgress) async throws
        -> (file: URL, mimeType: String?)
}

extension AudioFetching {
    /// Fetchers that can't tell progress (test fakes) report none.
    func fetch(_ url: URL, allowsCellular: Bool, progress: @escaping FetchProgress) async throws
        -> (file: URL, mimeType: String?) {
        try await fetch(url, allowsCellular: allowsCellular)
    }
}

/// Download tasks on an ephemeral session with no URLCache: the URLs carry Subsonic auth (`u`, `t`, `s`), so
/// nothing about them is written to disk. Redirects stay within the origin. Cancelling the calling task cancels
/// the download, and no partial file is left behind.
struct URLSessionAudioFetcher: AudioFetching {
    enum FetchError: Error { case status(Int) }

    private let session: URLSession

    init(session: URLSession = SameOriginRedirects.session(configuration: URLSessionTransport.defaultConfiguration())) {
        self.session = session
    }

    /// Tests check it keeps no URLCache.
    var configuration: URLSessionConfiguration { session.configuration }

    /// How often progress is read off the task (P1: at most about 4 times a second).
    static let progressInterval = Duration.milliseconds(250)

    func fetch(_ url: URL, allowsCellular: Bool) async throws -> (file: URL, mimeType: String?) {
        try await fetch(url, allowsCellular: allowsCellular, progress: { _, _ in })
    }

    func fetch(_ url: URL, allowsCellular: Bool, progress: @escaping FetchProgress) async throws
        -> (file: URL, mimeType: String?) {
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.allowsCellularAccess = allowsCellular
        // The task's own byte counts, read on a timer: never more often than `progressInterval`.
        let capture = TaskCapture()
        let reporter = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.progressInterval)
                guard !Task.isCancelled, let task = capture.task else { continue }
                progress(task.countOfBytesReceived, task.countOfBytesExpectedToReceive)
            }
        }
        defer { reporter.cancel() }
        let (downloaded, response) = try await session.download(for: request, delegate: capture)
        // The caller owns the file: move it out of URLSession's hands under a name of our own.
        let file = FileManager.default.temporaryDirectory.appending(path: "magpie-audio-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.moveItem(at: downloaded, to: file)
        } catch {
            try? FileManager.default.removeItem(at: downloaded)
            throw error
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            try? FileManager.default.removeItem(at: file)
            if status == 429 {   // Round 29 E1 fix round 1 (I4, D382)
                throw AudioFetchBusy(retryAfter: AudioFetchBusy.retryAfter(
                    (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After")))
            }
            throw FetchError.status(status)
        }
        return (file, response.mimeType)
    }
}

/// Hands over the URLSession task an async download creates, so its progress can be read. A task delegate is asked
/// first, so it applies the same-origin redirect policy itself (Security M1) rather than rely on the session's.
private final class TaskCapture: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var _task: URLSessionTask?

    var task: URLSessionTask? { lock.withLock { _task } }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        lock.withLock { _task = task }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        await SameOriginRedirects.shared.urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                    newRequest: request)
    }
}

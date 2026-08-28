import Foundation
import UIKit

// MARK: - BackgroundUploadSession
//
// One process-singleton wrapping `URLSession.background(...)`. Owns:
//
//   • The `URLSession` itself (created lazily — instantiating it
//     immediately publishes our delegate to the system, which is what
//     allows iOS to deliver completion callbacks for tasks finished
//     while the app was suspended).
//   • An internal `Delegate` class that bridges URLSession callbacks
//     onto the main actor.
//   • Per-record continuations + progress callbacks, keyed by
//     `UploadRecord.id` so a delegate firing into the void (e.g. a
//     task completing after we cleared the in-memory map on sign-out)
//     just no-ops cleanly.
//   • The `bgEventsCompletionHandler` slot that `AppDelegate` writes
//     when iOS wakes us up to flush completion events; we invoke it
//     after the session reports `urlSessionDidFinishEvents(...)`.
//
// Public API is just two methods:
//   • `submit(record:bodyFileURL:progress:)` — kick off a new upload.
//   • `cancel(record:)` — best-effort cancellation by record id.
//
// The actual orchestration (chaining records, decoding response
// bodies, managing the `MultipartContext`) lives in `UploadService`;
// this class is intentionally narrow.

@MainActor
final class BackgroundUploadSession {
    static let shared = BackgroundUploadSession()

    /// Reverse-DNS background-session identifier. iOS uses this to
    /// route system wake-up callbacks (`handleEventsForBackgroundURLSession`)
    /// back to our `URLSession` instance. **Must match** the string
    /// the AppDelegate forwards; we centralize it here so there's
    /// only one place to change it.
    static let sessionIdentifier = "com.mclime.app.uploads"

    /// One-shot completion handler the system hands us when it wakes
    /// the app to deliver background upload events. Called after the
    /// session reports it's flushed every pending event so the system
    /// can put us back to sleep promptly. AppDelegate sets this; we
    /// clear it after invocation so it can't accidentally fire twice.
    var bgEventsCompletionHandler: (() -> Void)?

    // MARK: - Per-record callback state
    //
    // Continuations and progress closures can't be persisted (they
    // contain captured stack frames), so they live in memory only. If
    // the app is killed mid-upload, the `URLSession` task continues
    // in iOS's daemon, and the next launch reattaches via the record
    // store rather than these maps.

    private struct InFlight {
        let recordId: UUID
        let continuation: CheckedContinuation<UploadOutcome, Error>
        let progress: @MainActor (Double) -> Void
        var responseBuffer: Data = Data()
    }

    private var inFlight: [UUID: InFlight] = [:]

    /// Reverse index from `URLSessionTask.taskIdentifier` → record id.
    /// Populated immediately after we resume() a task so the delegate
    /// can find the right `InFlight` entry without a linear scan.
    private var taskToRecord: [Int: UUID] = [:]

    // MARK: - URLSession

    private let store: UploadRecordStore

    /// Live auth session. We read the current bearer token from here
    /// at request-build time rather than persisting it into the
    /// `UploadRecord` (which lives on disk). See `buildRequest`.
    private let auth: AuthSession

    /// `store` / `auth` are taken as optionals with a `nil` default
    /// rather than `= .shared` because Swift 6 evaluates default
    /// arguments in the *caller's* isolation, and both singletons are
    /// `@MainActor`-isolated. Resolving inside the init body keeps the
    /// dependencies on the main actor (where they belong) without
    /// punishing test callers — they can still write
    /// `BackgroundUploadSession(store: fakeStore)` or just
    /// `BackgroundUploadSession()`.
    init(store: UploadRecordStore? = nil, auth: AuthSession? = nil) {
        self.store = store ?? .shared
        self.auth = auth ?? .shared
    }

    /// Lazily constructs the background URLSession. Touching `session`
    /// is the trigger that publishes our delegate to the system, which
    /// must happen before iOS can deliver any wake-up events. We
    /// expose `prewarm()` for AppDelegate to call at launch.
    private(set) lazy var session: URLSession = {
        let config = URLSessionConfiguration.background(withIdentifier: Self.sessionIdentifier)
        config.isDiscretionary = false       // user-initiated; run ASAP
        config.sessionSendsLaunchEvents = true
        // Default; included for clarity. iOS may still defer if the
        // device is low on battery / on metered cellular.
        config.allowsCellularAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.allowsConstrainedNetworkAccess = true
        // Default request timeout is 60s. A PDF can finish sending
        // well before the API finishes ingesting it; 60s then looks
        // like a successful 100% upload that dies at the end.
        config.timeoutIntervalForRequest = 5 * 60
        config.timeoutIntervalForResource = 60 * 60
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()

    private lazy var delegate: Delegate = Delegate(host: self)

    /// Touch the lazy `session` so the delegate is registered before
    /// any background completion event fires. Call from
    /// `application(_:didFinishLaunchingWithOptions:)`.
    func prewarm() {
        _ = session
    }

    // MARK: - Public submission API

    /// Outcome surfaced to callers. Mirrors what we know after the
    /// URLSession task finishes: response bytes, status code, and any
    /// captured headers. Callers decode this into the higher-level
    /// shape they need (a `DocumentUploadResponse`, an S3 ETag, etc.).
    struct UploadOutcome: Sendable {
        let responseData: Data
        let statusCode: Int
        let headers: [String: String]
    }

    /// Submits an `UploadRecord` to the background session. The
    /// caller is responsible for:
    ///   • Writing the request body to `bodyFileURL` first.
    ///   • Adding the record to the store before this call.
    ///
    /// Returns when the URLSession task reaches a terminal state.
    /// Throws on transport failure, non-2xx status, or cancellation
    /// (Swift Concurrency cancellation is forwarded to the underlying
    /// `URLSessionTask`, which fires `didCompleteWithError(URLError(.cancelled))`).
    @discardableResult
    func submit(
        record: UploadRecord,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws -> UploadOutcome {
        let request = buildRequest(for: record)

        let task = session.uploadTask(with: request, fromFile: record.bodyFileURL)
        let taskIdentifier = task.taskIdentifier

        // Persist the URLSession task id back onto the record so the
        // delegate can find the record on the next callback (and so
        // the cold-launch reattach can match running tasks back to
        // records). Status flips to `.uploading` here.
        var updated = record
        updated.urlSessionTaskId = taskIdentifier
        updated.status = .uploading
        store.update(updated)

        // Wrap the continuation in a cancellation handler so a
        // parent `Task.cancel()` propagates into a URLSessionTask
        // cancel — otherwise the continuation would leak forever and
        // the URLSessionTask would keep transferring bytes.
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UploadOutcome, Error>) in
                inFlight[record.id] = InFlight(
                    recordId: record.id,
                    continuation: continuation,
                    progress: progress
                )
                taskToRecord[taskIdentifier] = record.id
                task.resume()
            }
        } onCancel: { [weak self] in
            // `onCancel` is called synchronously from whatever actor
            // cancelled the parent task. Hop back to MainActor to
            // touch our state safely.
            Task { @MainActor [weak self] in
                self?.cancel(recordId: record.id)
            }
        }
    }

    /// Best-effort cancellation. Iterates the session's active tasks
    /// and cancels the one matching the record. Doesn't await — the
    /// `didCompleteWithError(URLError(.cancelled))` delegate callback
    /// is what actually resumes the awaiting continuation.
    func cancel(recordId: UUID) {
        guard inFlight[recordId] != nil else { return }
        let recordTaskId = store.record(id: recordId)?.urlSessionTaskId ?? -1
        guard recordTaskId >= 0 else { return }
        session.getAllTasks { tasks in
            for task in tasks where task.taskIdentifier == recordTaskId {
                task.cancel()
            }
        }
    }

    // MARK: - Reattachment
    //
    // Called from `UploadCoordinator.reattachOnLaunch()`. We walk the
    // URLSession's currently-running tasks and the persisted records,
    // matching them up so the orchestration can resume awaiting the
    // right continuations as new completions roll in. Records whose
    // matching URLSession task is **not** found are surfaced to the
    // caller as "orphaned" — those are typically tasks that completed
    // while the app was killed; the caller decides whether to mark
    // them succeeded (if the response was captured to disk) or to
    // re-issue the call.

    struct ReattachResult: Sendable {
        let runningRecords: [UploadRecord]
        let orphanedRecords: [UploadRecord]
    }

    /// Returns a categorization of every persisted in-flight record.
    /// Doesn't itself install continuations — the caller installs
    /// those by calling `submit(...)` again or by reading completed
    /// state straight from the store.
    func reattach() async -> ReattachResult {
        let inFlightRecords = store.inFlightRecords
        let runningTaskIds: Set<Int> = await withCheckedContinuation { cont in
            session.getAllTasks { tasks in
                cont.resume(returning: Set(tasks.map { $0.taskIdentifier }))
            }
        }

        var running: [UploadRecord] = []
        var orphans: [UploadRecord] = []
        for record in inFlightRecords {
            if record.urlSessionTaskId >= 0, runningTaskIds.contains(record.urlSessionTaskId) {
                running.append(record)
            } else {
                orphans.append(record)
            }
        }
        return ReattachResult(runningRecords: running, orphanedRecords: orphans)
    }

    /// Drops every continuation and clears the task index. Doesn't
    /// touch the persistence store — the caller decides what to do
    /// with the records (sign-out clears them; reattach reads them).
    func dropAllInFlight() {
        // Resume any continuations with a cancellation error so
        // awaiting tasks unblock cleanly rather than leaking forever.
        for entry in inFlight.values {
            entry.continuation.resume(throwing: CancellationError())
        }
        inFlight.removeAll()
        taskToRecord.removeAll()
    }

    // MARK: - Delegate-side handlers
    //
    // These are called by the inner `Delegate` class via `Task { @MainActor }`
    // dispatch. Everything below is main-actor-isolated.

    fileprivate func didReceive(taskIdentifier: Int, data: Data) {
        guard let recordId = taskToRecord[taskIdentifier] else { return }
        inFlight[recordId]?.responseBuffer.append(data)
    }

    fileprivate func didProgress(taskIdentifier: Int, fraction: Double) {
        guard let recordId = taskToRecord[taskIdentifier] else { return }
        // Bytes-sent == 1.0 only means the body left the device. Hold
        // a little back so the UI doesn't read "100%" while we're
        // still waiting for the server to accept the file.
        inFlight[recordId]?.progress(min(fraction, 0.97))
    }

    fileprivate func didComplete(
        taskIdentifier: Int,
        statusCode: Int?,
        headers: [String: String]?,
        error: Error?
    ) {
        // Two paths converge here: the live path (continuation
        // installed via `submit` is awaiting), and the orphan path
        // (app was killed and relaunched; URLSession finished a task
        // we have no in-memory continuation for, but the persisted
        // record is still in the store).
        //
        // Both paths must update the record store — without that,
        // `UploadCoordinator.reattachOnLaunch` couldn't tell which
        // tasks finished in the background. Only the live path
        // additionally resumes a continuation.

        let recordId = taskToRecord.removeValue(forKey: taskIdentifier)
            ?? store.record(forSessionTaskId: taskIdentifier)?.id

        // Update the record (regardless of attach state) so reattach
        // sees the canonical post-completion state.
        if let recordId, var record = store.record(id: recordId) {
            record.responseStatusCode = statusCode
            record.responseHeaders = headers

            if let entry = inFlight[recordId], !entry.responseBuffer.isEmpty {
                let responseURL = Self.responseSidecarURL(for: recordId)
                do {
                    try entry.responseBuffer.write(to: responseURL, options: .atomic)
                    record.responseBodyFileURL = responseURL
                } catch {
                    #if DEBUG
                    print("[BackgroundUploadSession] Failed to persist response body — \(error)")
                    #endif
                }
            }

            if let urlError = error as? URLError, urlError.code == .cancelled {
                record.status = .cancelled
            } else if let error {
                record.status = .failed(message: error.localizedDescription)
            } else if let statusCode, (200..<300).contains(statusCode) {
                record.status = .succeeded
            } else if let statusCode {
                record.status = .failed(message: "Upload failed with HTTP \(statusCode).")
            } else {
                record.status = .failed(message: "Upload completed with no response.")
            }
            store.update(record)
        }

        // If a continuation is waiting, resolve it. Orphan completions
        // (no continuation) just update the store and let the
        // reattach pass act on the new state.
        guard let recordId, let entry = inFlight.removeValue(forKey: recordId) else {
            return
        }

        if let urlError = error as? URLError, urlError.code == .cancelled {
            entry.continuation.resume(throwing: CancellationError())
            return
        }
        if let error {
            entry.continuation.resume(throwing: APIError.transport(error as? URLError ?? URLError(.unknown)))
            return
        }
        let resolvedStatus = statusCode ?? -1
        guard (200..<300).contains(resolvedStatus) else {
            let failed = store.record(id: recordId)
            let apiError = APIError.fromHTTPFailure(
                status: resolvedStatus,
                data: entry.responseBuffer
            )
            if case .server(_, let message, let errorType, let traceId) = apiError {
                APILog.serverError(
                    method: failed?.httpMethod ?? "POST",
                    url: failed?.endpointURL.absoluteString ?? "",
                    status: resolvedStatus,
                    message: message,
                    errorType: errorType,
                    traceId: traceId
                )
            } else {
                APILog.unstructuredError(
                    method: failed?.httpMethod ?? "POST",
                    url: failed?.endpointURL.absoluteString ?? "",
                    status: resolvedStatus,
                    data: entry.responseBuffer
                )
            }
            entry.continuation.resume(throwing: apiError)
            return
        }

        let outcome = UploadOutcome(
            responseData: entry.responseBuffer,
            statusCode: resolvedStatus,
            headers: headers ?? [:]
        )
        entry.continuation.resume(returning: outcome)
    }

    fileprivate func didFinishBackgroundEvents() {
        // The system invokes this exactly once per background event
        // delivery cycle. Clearing the handler before invoking it
        // matches Apple's sample code — the handler self-destructs
        // anyway, but defensive clearing prevents accidental reuse.
        let handler = bgEventsCompletionHandler
        bgEventsCompletionHandler = nil
        handler?()
    }

    // MARK: - Internal helpers

    private func buildRequest(for record: UploadRecord) -> URLRequest {
        var request = URLRequest(url: record.endpointURL)
        request.httpMethod = record.httpMethod
        for (key, value) in record.headers {
            request.setValue(value, forHTTPHeaderField: key)
        }

        // Inject the bearer token fresh, only for calls to our own
        // backend. S3 presigned PUTs (`.s3Put`) authenticate via the
        // signed URL — adding an `Authorization` header there would
        // break the signature — so they're intentionally excluded.
        // Keeping the token out of the persisted record means we never
        // write a long-lived secret to disk; we read it from the live
        // keychain-backed session at the last possible moment.
        if record.kind == .singleShotMultipart, let tokens = auth.tokens, !tokens.accessToken.isEmpty {
            request.setValue("Bearer \(tokens.accessToken)", forHTTPHeaderField: "Authorization")
            if !tokens.tenantId.isEmpty {
                request.setValue(tokens.tenantId, forHTTPHeaderField: "X-Tenant-Id")
            }
        }
        return request
    }

    /// Sidecar location for a captured response body. Lives next to
    /// the records JSON so cleanup can sweep the whole `Mclime/`
    /// directory if needed.
    private static func responseSidecarURL(for recordId: UUID) -> URL {
        let fm = FileManager.default
        let base: URL
        if let support = try? fm.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) {
            base = support
        } else {
            base = fm.urls(for: .documentDirectory, in: .userDomainMask).first!
        }
        let dir = base
            .appendingPathComponent("Mclime", isDirectory: true)
            .appendingPathComponent("upload-responses", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(recordId.uuidString).bin")
    }
}

// MARK: - Delegate
//
// Plain `NSObject` subclass to satisfy the URLSession protocols. iOS
// calls these on its own delegate queue — we hop straight to
// MainActor via `Task { @MainActor }` so the rest of the
// orchestration stays main-isolated.
//
// `weak host` so a (theoretically possible) `BackgroundUploadSession`
// teardown doesn't leak through the delegate's strong reference.

private final class Delegate: NSObject, URLSessionDataDelegate, URLSessionTaskDelegate {
    weak var host: BackgroundUploadSession?

    init(host: BackgroundUploadSession) {
        self.host = host
    }

    // Capture the response body for tasks that return JSON (single-shot).
    // S3 PUTs return an empty body; this no-ops for them.
    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        let id = dataTask.taskIdentifier
        let captured = data
        Task { @MainActor [weak host] in
            host?.didReceive(taskIdentifier: id, data: captured)
        }
    }

    // Progress: bytes-sent ratio, where applicable. URLSession only
    // calls this for tasks with a known `totalBytesExpectedToSend`,
    // which holds for `uploadTask(with:fromFile:)` since the file
    // size is determined up front.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didSendBodyData bytesSent: Int64,
        totalBytesSent: Int64,
        totalBytesExpectedToSend: Int64
    ) {
        let fraction: Double
        if totalBytesExpectedToSend > 0 {
            fraction = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        } else {
            fraction = 0
        }
        let id = task.taskIdentifier
        Task { @MainActor [weak host] in
            host?.didProgress(taskIdentifier: id, fraction: fraction)
        }
    }

    // Terminal callback. Captures status code + headers for the
    // record store; resumes the awaiting continuation; cleans up.
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        let id = task.taskIdentifier
        let response = task.response as? HTTPURLResponse
        let statusCode = response?.statusCode

        // Flatten `allHeaderFields` into a `[String: String]` our
        // record store can persist. URLSession hands us a typeless
        // `[AnyHashable: Any]` (ObjC-compat) that's really
        // `[String: String]`. We build the result inside an
        // immediately-invoked closure so the local `var` never
        // escapes into the concurrent `Task` below — Swift 6's
        // strict concurrency rejects capturing a `var` in a
        // `@Sendable` closure, which the `Task { @MainActor }` is.
        let headers: [String: String] = {
            guard let raw = response?.allHeaderFields else { return [:] }
            var result: [String: String] = [:]
            result.reserveCapacity(raw.count)
            for (k, v) in raw {
                if let key = k as? String, let value = v as? String {
                    result[key] = value
                }
            }
            return result
        }()

        let capturedError = error
        Task { @MainActor [weak host] in
            host?.didComplete(
                taskIdentifier: id,
                statusCode: statusCode,
                headers: headers,
                error: capturedError
            )
        }
    }

    // System wake-up flush. Fires after every pending callback for
    // this session has been delivered, so we can release the AppDelegate
    // completion handler iOS gave us at wake-up time.
    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor [weak host] in
            host?.didFinishBackgroundEvents()
        }
    }
}

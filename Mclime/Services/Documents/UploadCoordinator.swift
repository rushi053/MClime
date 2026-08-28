import Foundation
import SwiftUI
import Combine

// MARK: - UploadStatus

enum UploadStatus: Equatable, Sendable {
    case pending
    case uploading
    case completed
    case failed(message: String)
    case cancelled

    var isTerminal: Bool {
        switch self {
        case .completed, .failed, .cancelled: return true
        default: return false
        }
    }
}

// MARK: - UploadTask
//
// Per-upload observable state. The coordinator owns one of these per
// in-flight upload; views observe `progress` / `status` to render a
// progress card. We keep this small and focused — the actual upload
// work lives on `UploadService`; this object just stitches together
// progress, lifecycle, and the cancel handle.
//
// The originating `fileURL` + `mimeType` are retained so a `.failed`
// task can be retried in place by `UploadCoordinator.retry(_:)` —
// without forcing the user to re-pick the same file from the picker.

@MainActor
final class UploadTask: ObservableObject, Identifiable {
    let id: UUID = UUID()
    let fileName: String
    let totalBytes: Int64
    let parentFolderId: String?
    let fileURL: URL
    let mimeType: String

    @Published private(set) var progress: Double = 0
    @Published private(set) var status: UploadStatus = .pending
    /// Number of times this task has been started, including the
    /// initial attempt. Surfaces in the UI ("Retry · attempt 2") and
    /// future telemetry. Bumped by `UploadCoordinator.retry(_:)`.
    @Published private(set) var attemptCount: Int = 1

    /// Underlying Swift Concurrency task driving the upload. Cancel
    /// the upload by cancelling this — `UploadService` checks
    /// cancellation between parts and propagates `CancellationError`.
    fileprivate var work: Task<Void, Never>?

    init(
        fileName: String,
        totalBytes: Int64,
        parentFolderId: String?,
        fileURL: URL,
        mimeType: String
    ) {
        self.fileName = fileName
        self.totalBytes = totalBytes
        self.parentFolderId = parentFolderId
        self.fileURL = fileURL
        self.mimeType = mimeType
    }

    fileprivate func setProgress(_ value: Double) {
        progress = max(0, min(1, value))
    }

    fileprivate func setStatus(_ next: UploadStatus) {
        status = next
    }

    fileprivate func bumpAttempt() {
        attemptCount += 1
    }

    /// Cancels the underlying work. The coordinator listens for the
    /// resulting `CancellationError` and updates state to `.cancelled`.
    func cancel() {
        work?.cancel()
    }
}

// MARK: - UploadCoordinator
//
// Single source of truth for in-flight uploads across the app. Both
// `DriveView` and `FolderDetailView` observe it to render progress
// rows; both view models call `enqueue(...)` to start an upload.
//
// On success, the coordinator notifies subscribers via the
// `uploadCompleted` notification so the relevant list (drive root or
// a specific folder) can refresh. We keep completed uploads in the
// list briefly so the UI can show a checkmark before they fade.

@MainActor
final class UploadCoordinator: ObservableObject {
    static let shared = UploadCoordinator()

    @Published private(set) var uploads: [UploadTask] = []

    /// Surface for cold-launch reattach to bubble a one-off message
    /// up to whichever screen is showing when the user reopens the
    /// app ("3 uploads were interrupted; tap retry to start over").
    /// Cleared after a few seconds.
    @Published var transientError: String?

    private let uploadService: UploadService
    private let recordStore: UploadRecordStore

    init() {
        self.uploadService = .shared
        self.recordStore = .shared
    }

    /// Test-friendly initializer. `recordStore` is `nil`-defaulted
    /// (rather than `= .shared`) because Swift 6 evaluates default
    /// arguments in the caller's isolation, and `UploadRecordStore.shared`
    /// is `@MainActor`-isolated — resolving inside the init body keeps
    /// the dependency on the main actor where it belongs.
    init(uploadService: UploadService, recordStore: UploadRecordStore? = nil) {
        self.uploadService = uploadService
        self.recordStore = recordStore ?? .shared
    }

    // MARK: - Public API

    /// Starts a new upload from a local file. The file is expected to
    /// live somewhere our process can read for the duration of the
    /// upload — typically a temp file copied out of the picker. The
    /// coordinator owns the temp file's lifecycle from this point on:
    /// it's deleted when the task is dismissed (manually or
    /// auto-removed) so a retry-eligible failed task can still find
    /// the bytes on disk.
    @discardableResult
    func enqueue(
        fileURL: URL,
        fileName: String,
        mimeType: String,
        parentFolderId: String?
    ) -> UploadTask {
        let bytes = (try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
        let task = UploadTask(
            fileName: fileName,
            totalBytes: bytes,
            parentFolderId: parentFolderId,
            fileURL: fileURL,
            mimeType: mimeType
        )
        uploads.append(task)
        startWork(for: task)
        return task
    }

    /// Re-runs a failed upload using the original file. No-op if the
    /// task isn't in a `.failed` state — we don't want to interrupt an
    /// in-flight transfer or a completed one. If the original temp
    /// file has been evicted between attempts (rare, but iOS can
    /// reclaim `/tmp`) the retry is rejected with a clear message.
    func retry(_ task: UploadTask) {
        guard case .failed = task.status else { return }
        guard FileManager.default.fileExists(atPath: task.fileURL.path) else {
            task.setStatus(.failed(message: "The original file is no longer available. Pick it again to upload."))
            return
        }
        task.bumpAttempt()
        task.setProgress(0)
        startWork(for: task)
    }

    /// Removes a single completed/failed task immediately. Used when
    /// the user dismisses the row manually. Also cleans up the temp
    /// file under `Mclime-Uploads/` so abandoned uploads don't pile up.
    func dismiss(_ task: UploadTask) {
        uploads.removeAll { $0.id == task.id }
        cleanupTempFile(for: task)
    }

    /// Cancels every in-flight upload. Called when the user signs out
    /// or the app moves to background for an extended period.
    func cancelAll() {
        for upload in uploads where !upload.status.isTerminal {
            upload.cancel()
        }
    }

    // MARK: - Internals

    /// Spawns the background-style `Task` that drives a single
    /// upload. Used by both the initial `enqueue` and the `retry`
    /// path so they share identical error / cancellation handling.
    private func startWork(for task: UploadTask) {
        task.setStatus(.uploading)

        let fileURL = task.fileURL
        let fileName = task.fileName
        let mimeType = task.mimeType
        let parentFolderId = task.parentFolderId

        let work = Task { [weak self, weak task] in
            guard let self, let task else { return }
            do {
                try await self.uploadService.upload(
                    fileURL: fileURL,
                    fileName: fileName,
                    mimeType: mimeType,
                    parentFolderId: parentFolderId,
                    progress: { [weak task] value in
                        task?.setProgress(value)
                    }
                )
                task.setProgress(1)
                task.setStatus(.completed)
                self.notifyCompleted(parentFolderId: parentFolderId)
            } catch is CancellationError {
                task.setStatus(.cancelled)
            } catch {
                let message = Self.userFacingMessage(for: error)
                task.setStatus(.failed(message: message))
            }
            await self.scheduleRemoval(of: task)
        }
        task.work = work
    }

    /// Auto-remove policy after a task reaches a terminal state:
    ///   • `.completed` → 1.5 s, just long enough for the checkmark to read
    ///   • `.cancelled` → 1.5 s, ditto
    ///   • `.failed`    → stays until manually dismissed (or retried).
    ///                    The Retry button needs to be reachable, and
    ///                    a transient failure that auto-vanishes is
    ///                    worse UX than a row the user has to swipe.
    private func scheduleRemoval(of task: UploadTask) async {
        let delayNs: UInt64
        switch task.status {
        case .completed: delayNs = 1_500_000_000
        case .cancelled: delayNs = 1_500_000_000
        case .failed:
            // Sticky — user dismisses or retries.
            return
        default: return
        }
        try? await Task.sleep(nanoseconds: delayNs)
        await MainActor.run {
            // Only remove if the status hasn't shifted again (e.g. a
            // retry kicked between the sleep firing and now).
            guard let still = self.uploads.first(where: { $0.id == task.id }) else { return }
            if still.status.isTerminal {
                self.uploads.removeAll { $0.id == task.id }
                self.cleanupTempFile(for: task)
            }
        }
    }

    /// Prefer the server's own message; only fall back to a generic
    /// status string when we truly have nothing better.
    private static func userFacingMessage(for error: Error) -> String {
        if let api = error as? APIError, let description = api.errorDescription,
           !description.isEmpty {
            return description
        }
        return error.localizedDescription
    }

    /// Removes the picker-owned temp file backing a finished task.
    /// Best-effort — silent on failure so cleanup races with the OS
    /// reclaiming `/tmp` don't pollute the console.
    private func cleanupTempFile(for task: UploadTask) {
        // Only files under our process-owned upload dir are eligible —
        // we never want to delete a user's actual document by mistake.
        let path = task.fileURL.path
        let prefix = FileManager.default.temporaryDirectory
            .appendingPathComponent("Mclime-Uploads", isDirectory: true)
            .path
        guard path.hasPrefix(prefix) else { return }
        try? FileManager.default.removeItem(at: task.fileURL)
    }

    private func notifyCompleted(parentFolderId: String?) {
        NotificationCenter.default.post(
            name: .uploadCompleted,
            object: nil,
            userInfo: parentFolderId.map { ["parentFolderId": $0] } ?? [:]
        )
    }

    // MARK: - Cold-launch reattach
    //
    // Called once from `MclimeApp` after `AppState.bootstrap()` has
    // restored auth. Walks the persisted record store and resolves
    // anything left over from the previous app session:
    //
    //   • A singleShot multipart record that finished while the app
    //     was suspended → just notify Drive to refresh; the document
    //     is on the server.
    //   • A multipart-S3 group where every chunk succeeded → run
    //     confirm + complete now. The user comes back to find their
    //     1 GB upload sitting in Drive.
    //   • A multipart-S3 group with any chunk in pending / failed /
    //     cancelled state → abort server-side (release S3 session)
    //     and surface a transient message asking the user to retry.
    //     We don't try to resume mid-flight because chunk presigned
    //     URLs typically expire on the order of an hour.
    //   • Any single record stuck in pending / uploading state with
    //     no matching URLSession task → orphaned by an app kill;
    //     drop it.
    //
    // Body / response files are cleaned up as records are removed.
    // The user's original picked file (under `Mclime-Uploads/`) is
    // not touched here — that lifecycle was already on `UploadTask`,
    // and stale picker files are eventually evicted by iOS's
    // temporary-directory pruning.

    func reattachOnLaunch() async {
        let records = recordStore.records
        guard !records.isEmpty else { return }

        // Bucket records by what to do with them.
        var singleShotsToFinalize: [UploadRecord] = []
        var multipartsByGroup: [String: [UploadRecord]] = [:]
        var orphanRecordIds: [UUID] = []

        for record in records {
            switch record.kind {
            case .singleShotMultipart:
                if record.status == .succeeded {
                    singleShotsToFinalize.append(record)
                } else {
                    orphanRecordIds.append(record.id)
                }
            case .s3Put:
                if let context = record.multipart {
                    multipartsByGroup[context.uploadSessionId, default: []].append(record)
                } else {
                    orphanRecordIds.append(record.id)
                }
            }
        }

        // Single-shot finalize: just post the completion notification
        // and drop the record. The Drive listing on the surface that
        // catches the notification will refetch.
        for record in singleShotsToFinalize {
            // We didn't persist parentFolderId on single-shot records
            // (it lives in the multipart-form body bytes) — post a
            // root-level completion event, which both Drive and any
            // open Folder Detail will pick up via their refresh.
            notifyCompleted(parentFolderId: nil)
            recordStore.remove(id: record.id)
            cleanupBodyFile(at: record.bodyFileURL)
            cleanupResponseSidecar(at: record.responseBodyFileURL)
        }

        // Multipart groups: finalize whole groups; abort partial / failed.
        var resolvedMultiparts: Int = 0
        var abandonedUploads: Int = 0
        for (sessionId, group) in multipartsByGroup {
            let allSucceeded = group.allSatisfy { $0.status == .succeeded }
            let anyTerminalFailure = group.contains { record in
                if case .failed = record.status { return true }
                if record.status == .cancelled { return true }
                return false
            }

            if allSucceeded, !anyTerminalFailure {
                do {
                    try await uploadService.finalizeMultipart(
                        uploadSessionId: sessionId,
                        records: group
                    )
                    let parentFolderId = group.first?.multipart?.parentFolderId
                    notifyCompleted(parentFolderId: parentFolderId)
                    resolvedMultiparts += 1
                } catch {
                    // Confirm or complete failed — abort the session
                    // and treat as abandoned. The user's picker file
                    // is gone by now, so this is genuinely lost work.
                    await uploadService.abortMultipartByRelaunch(uploadSessionId: sessionId)
                    abandonedUploads += 1
                }
            } else {
                // Any chunk in a non-succeeded state means we can't
                // safely finish — presigned URLs for the missing
                // parts have likely expired. Best-effort abort the
                // server session.
                await uploadService.abortMultipartByRelaunch(uploadSessionId: sessionId)
                abandonedUploads += 1
            }

            // Clear the records for this group regardless of outcome.
            for record in group {
                recordStore.remove(id: record.id)
                cleanupBodyFile(at: record.bodyFileURL)
                cleanupResponseSidecar(at: record.responseBodyFileURL)
            }
        }

        // Single-shot orphans (interrupted single-file uploads).
        for id in orphanRecordIds {
            if let record = recordStore.record(id: id) {
                cleanupBodyFile(at: record.bodyFileURL)
                cleanupResponseSidecar(at: record.responseBodyFileURL)
            }
            recordStore.remove(id: id)
            abandonedUploads += 1
        }

        // Surface a single rollup message (if anything was
        // abandoned). Resolved uploads don't need a toast — Drive
        // will already show the new files via the refresh.
        if abandonedUploads > 0 {
            let plural = abandonedUploads == 1 ? "" : "s"
            transientError = "\(abandonedUploads) upload\(plural) didn't complete and need to be retried."
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                await MainActor.run {
                    if let self, self.transientError?.contains("didn't complete") == true {
                        self.transientError = nil
                    }
                }
            }
        }

        #if DEBUG
        if resolvedMultiparts + abandonedUploads + singleShotsToFinalize.count > 0 {
            print(
                "[UploadCoordinator] Reattach: "
                + "\(singleShotsToFinalize.count) single-shot finalized, "
                + "\(resolvedMultiparts) multipart finalized, "
                + "\(abandonedUploads) abandoned."
            )
        }
        #endif
    }

    /// Best-effort cleanup of a request-body sidecar file. We only
    /// touch files in our own upload-bodies dir to avoid mistakenly
    /// nuking anything the user picked.
    private func cleanupBodyFile(at url: URL) {
        let path = url.path
        let prefix = FileManager.default.temporaryDirectory
            .appendingPathComponent("Mclime-Uploads-Bodies", isDirectory: true)
            .path
        guard path.hasPrefix(prefix) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func cleanupResponseSidecar(at url: URL?) {
        guard let url else { return }
        try? FileManager.default.removeItem(at: url)
    }
}

// MARK: - Notification

extension Notification.Name {
    /// Posted when an upload completes successfully. Carries
    /// `userInfo["parentFolderId": String]` when the upload targeted a
    /// specific folder; absent for root uploads. Drive root and folder
    /// detail screens listen for this and refresh their lists.
    static let uploadCompleted = Notification.Name("Mclime.uploadCompleted")
}

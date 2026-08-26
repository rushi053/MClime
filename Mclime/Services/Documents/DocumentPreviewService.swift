import Foundation
import SwiftUI

// MARK: - DocumentPreviewService
//
// Pulls a document's bytes onto the device so they can be rendered by
// PDFKit / QuickLook / a UIImage view. The flow is two-step:
//
//   1. Hit `/api/documents/{id}/download` (auth'd, JSON) for a
//      presigned S3 URL valid ~15 min.
//   2. GET that URL with a *plain* URLSession (no Authorization
//      header — S3 rejects requests that carry one with the wrong
//      signature) and stream bytes to disk.
//
// Files land in `tmp/MclimePreviews/<id>.<ext>`. The cache is
// effectively per-launch — `tmp` is reaped by the OS on cold-start
// pressure and we explicitly purge on sign-out (see `clearCache`).
//
// Concurrent calls for the same document coalesce onto one
// in-flight task so re-tapping during download doesn't spawn
// duplicate fetches.

@MainActor
final class DocumentPreviewService {
    static let shared = DocumentPreviewService()

    private let documentService: DocumentService
    /// Dedicated session for S3 GETs. Ephemeral so cookies/auth headers
    /// from elsewhere never leak into a presigned request — that would
    /// invalidate the signature.
    private let s3Session: URLSession
    private let cacheDirectory: URL
    /// Sibling to `cacheDirectory`. Holds copies of cached files
    /// renamed to the document's user-facing filename so the iOS share
    /// sheet shows the right title to the recipient. Kept separate so
    /// renaming on share never disturbs the canonical cache slot.
    private let shareStagingDirectory: URL
    /// In-flight downloads, keyed by document id, so two concurrent
    /// taps on the same row produce a single network fetch.
    private var inFlight: [String: Task<URL, Error>] = [:]

    init() {
        self.documentService = .shared

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 300
        config.waitsForConnectivity = true
        // Preview downloads are bandwidth-heavy; allow concurrent
        // connections to S3 to keep the UI snappy when the user opens
        // multiple files in quick succession.
        config.httpMaximumConnectionsPerHost = 6
        self.s3Session = URLSession(configuration: config)

        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("MclimePreviews", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: tmp,
            withIntermediateDirectories: true
        )
        self.cacheDirectory = tmp

        let share = FileManager.default.temporaryDirectory
            .appendingPathComponent("MclimeShare", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: share,
            withIntermediateDirectories: true
        )
        self.shareStagingDirectory = share
    }

    // MARK: - Public API

    /// Returns a local file URL ready for rendering. Uses an existing
    /// cache file when present; otherwise downloads to disk first.
    /// `progress` (optional) receives values in `0.0...1.0` so the
    /// caller can show a determinate spinner.
    func localURL(
        for document: Document,
        progress: (@MainActor @Sendable (Double) -> Void)? = nil
    ) async throws -> URL {
        let cached = cacheFileURL(for: document)
        if FileManager.default.fileExists(atPath: cached.path) {
            progress?(1.0)
            return cached
        }

        // Coalesce concurrent calls for the same id onto one task.
        if let existing = inFlight[document.id] {
            return try await existing.value
        }

        let task = Task<URL, Error> { [weak self] in
            guard let self else {
                throw APIError.invalidRequest("Preview service deallocated.")
            }
            defer { self.inFlight[document.id] = nil }
            let presigned = try await self.documentService.downloadURL(for: document.id)
            return try await self.download(
                from: presigned,
                to: cached,
                progress: progress
            )
        }
        inFlight[document.id] = task
        return try await task.value
    }

    /// Returns the cache path that *would* hold this document's bytes
    /// without performing any I/O. Mostly useful for tests; production
    /// code should call `localURL(for:)`.
    func cachedURLIfPresent(for document: Document) -> URL? {
        let url = cacheFileURL(for: document)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Empties the on-disk preview cache. Call on sign-out so the next
    /// user can't see the previous user's downloaded files.
    func clearCache() {
        try? FileManager.default.removeItem(at: cacheDirectory)
        try? FileManager.default.createDirectory(
            at: cacheDirectory,
            withIntermediateDirectories: true
        )
        try? FileManager.default.removeItem(at: shareStagingDirectory)
        try? FileManager.default.createDirectory(
            at: shareStagingDirectory,
            withIntermediateDirectories: true
        )
    }

    /// Returns a file URL that's safe to hand to `ShareLink` /
    /// `UIActivityViewController`. The cache uses `<id>.<ext>` paths
    /// so dedup is reliable, but those filenames look unfriendly to a
    /// share recipient — so we stage a copy here under the document's
    /// original filename. Downloads if necessary; reuses the cache.
    func shareableURL(for document: Document) async throws -> URL {
        let local = try await localURL(for: document)
        let fileName = shareFileName(for: document)
        let target = shareStagingDirectory.appendingPathComponent(fileName)

        // If we've already staged this exact file (same byte size,
        // same name), skip the copy.
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path),
           let staged = try? fm.attributesOfItem(atPath: target.path)[.size] as? NSNumber,
           let cached = try? fm.attributesOfItem(atPath: local.path)[.size] as? NSNumber,
           staged == cached {
            return target
        }

        try? fm.removeItem(at: target)
        try fm.copyItem(at: local, to: target)
        return target
    }

    /// `originalFileName` is preferred; falls back to `<title>.<ext>`
    /// when the original lacks an extension (rare — mostly legacy
    /// uploads). Strips path separators so a malicious title can't
    /// escape `shareStagingDirectory`.
    private func shareFileName(for document: Document) -> String {
        let sanitize: (String) -> String = { raw in
            raw.replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: ":", with: "_")
        }

        let original = sanitize(document.originalFileName)
        if !original.isEmpty, (original as NSString).pathExtension.isEmpty == false {
            return original
        }

        let ext = document.fileExtension
        let titleBase = sanitize(document.title.isEmpty ? "document" : document.title)
        return ext.isEmpty ? titleBase : "\(titleBase).\(ext)"
    }

    // MARK: - Internals

    /// `<documentId>.<originalExtension>` so QuickLook / PDFKit can
    /// sniff the type from the path. We don't trust `contentType`
    /// alone — S3 sometimes serves `application/octet-stream` for
    /// uploads with sparse metadata.
    private func cacheFileURL(for document: Document) -> URL {
        let ext = document.fileExtension
        let suffix = ext.isEmpty ? "bin" : ext
        return cacheDirectory.appendingPathComponent("\(document.id).\(suffix)")
    }

    /// Streams the presigned URL to disk via `URLSession.download(from:)`
    /// which writes directly to a temp file without buffering the
    /// whole payload in memory. We then atomically move that file
    /// into the cache slot — partial downloads never leave a corrupt
    /// cache entry behind, because a failure short-circuits before
    /// the move.
    ///
    /// `progress` is currently fired only at the start (0) and end
    /// (1). Per-byte progress would require a
    /// `URLSessionDownloadDelegate`, which is heavier than the value
    /// it adds for typical document sizes. The hook is on the public
    /// API so a future iteration can wire real progress without
    /// changing call sites.
    private func download(
        from remote: URL,
        to destination: URL,
        progress: (@MainActor @Sendable (Double) -> Void)?
    ) async throws -> URL {
        progress?(0.0)
        let (downloadedURL, response) = try await s3Session.download(from: remote)
        guard let http = response as? HTTPURLResponse else {
            throw APIError.unexpectedStatus(-1)
        }
        guard (200..<300).contains(http.statusCode) else {
            // URLSession.download already wrote a body to a temp file
            // even on a 4xx response — clean it up before bailing.
            try? FileManager.default.removeItem(at: downloadedURL)
            throw APIError.unexpectedStatus(http.statusCode)
        }

        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: downloadedURL, to: destination)
        progress?(1.0)
        return destination
    }
}

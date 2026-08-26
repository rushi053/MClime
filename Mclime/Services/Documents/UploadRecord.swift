import Foundation

// MARK: - UploadRecord
//
// Persisted, on-disk representation of a single in-flight HTTP upload.
// One record per round-trip: a single-shot multipart POST is one
// record, a multipart-S3 upload spawns N records (one per chunk) plus
// shares a `MultipartContext` so the orchestration knows how to
// reassemble them.
//
// Records are the bridge between two worlds:
//   • The in-memory `UploadCoordinator` / `UploadTask` SwiftUI surface,
//     which only exists while the app is running.
//   • iOS's background `URLSession`, which keeps tasks alive across
//     suspension and (often) outright app kills.
//
// On a cold launch we read the store, walk every record that's still
// `.pending` or `.uploading`, and reattach to the matching
// `URLSessionTask` in `URLSession.background(...)` so the user's
// progress strip can pick up where it left off.

struct UploadRecord: Codable, Identifiable, Sendable, Equatable {
    /// Stable across the record's full lifecycle. Doesn't change
    /// across reattach or process kill.
    let id: UUID

    /// Links back to the `UploadTask.id` that the SwiftUI strip is
    /// observing, so progress / status updates can find the right row.
    /// `nil` for orphan records (e.g. multipart sub-tasks created
    /// after the original `UploadTask` was abandoned mid-flow).
    let coordinatorTaskId: UUID?

    /// `URLSessionTask.taskIdentifier` once the task has been
    /// `resume()`'d. Set to `-1` until then so we can persist before
    /// kicking off the network call.
    var urlSessionTaskId: Int

    /// What kind of HTTP transaction this record represents. Drives
    /// how we parse the response (single-shot returns JSON; S3 PUT
    /// returns just an ETag header).
    let kind: Kind

    /// Local file streamed as the request body. For single-shot this
    /// is a temp file we write the multipart-form bytes into; for an
    /// S3 PUT it's a file slice with exactly the chunk bytes.
    let bodyFileURL: URL

    /// Fully-qualified destination. For our backend this includes
    /// `https://<host>/api/documents/upload`; for S3 it's the
    /// presigned URL the server handed back.
    let endpointURL: URL

    /// `POST` for single-shot, `PUT` for S3 chunks.
    let httpMethod: String

    /// Fully-resolved request headers — auth, content type, etc.
    /// Stored verbatim so the request can be rebuilt without
    /// re-running the auth refresh dance.
    let headers: [String: String]

    /// Bytes of the request body. Mostly informational (the actual
    /// streaming is driven by `bodyFileURL`).
    let totalBytes: Int64

    let createdAt: Date

    /// Lifecycle marker. Mutates as the URLSession delegate reports
    /// progress / completion / failure.
    var status: Status

    /// Captured response body for record kinds that need it
    /// (single-shot reads `{ "id": "uuid" }`). Stored as a side file
    /// so we don't bloat the JSON store with binary blobs.
    var responseBodyFileURL: URL?

    /// HTTP status code from the response, set on completion. Stays
    /// `nil` until the URLSessionTask reaches a terminal state.
    var responseStatusCode: Int?

    /// Selected response headers we care about (notably `ETag` for
    /// S3 PUTs). Stored as a flat string-string map so `Codable`
    /// works out of the box.
    var responseHeaders: [String: String]?

    /// Multipart-S3 metadata. `nil` for single-shot uploads.
    let multipart: MultipartContext?

    // MARK: - Kind

    enum Kind: String, Codable, Sendable {
        /// `POST /api/documents/upload` with a `multipart/form-data` body.
        case singleShotMultipart
        /// `PUT <s3-presigned-url>` with the chunk bytes as the body.
        case s3Put
    }

    // MARK: - Status

    enum Status: Codable, Sendable, Equatable {
        case pending
        case uploading
        case succeeded
        case failed(message: String)
        case cancelled

        var isTerminal: Bool {
            switch self {
            case .succeeded, .failed, .cancelled: return true
            default: return false
            }
        }
    }

    // MARK: - MultipartContext
    //
    // Everything the orchestrator needs to slot a single chunk into
    // its parent multipart-S3 upload: which session, which part
    // number, and the original file metadata so we can rebuild the
    // higher-level `confirm` / `complete` calls on cold launch.

    struct MultipartContext: Codable, Sendable, Equatable {
        let uploadSessionId: String
        let partNumber: Int
        let totalParts: Int
        let chunkSize: Int

        let parentFolderId: String?
        let originalFileName: String
        let originalFileURL: URL
        let originalFileSize: Int64
        let mimeType: String
    }
}

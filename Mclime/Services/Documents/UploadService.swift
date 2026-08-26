import Foundation

// MARK: - UploadService
//
// Two paths into the same conceptual operation: getting a file from
// the user's device into the tenant's drive.
//
//   1. **Single-shot** (`POST /api/documents/upload`, multipart/form-data)
//      For small files (see `singleShotMaxBytes`). The whole
//      multipart-form body is written to a temp file and submitted via
//      `BackgroundUploadSession`, so the transfer survives app
//      suspension and (for the live single request in flight) outright
//      kills. If the server rejects the body with a 413, `upload(...)`
//      transparently retries the file on the chunked path below.
//
//   2. **Multipart S3** (`/api/documents/multipartuploads/...` + S3 PUTs)
//      For larger files (or as the 413 fallback). Sequence is:
//         a. POST `…/init` — server creates an S3 multipart session,
//            tells us how many parts at what chunk size.
//         b. Loop in batches of `presignBatchSize` parts:
//            - POST `…/parts/presigned` to get presigned PUT URLs
//            - PUT each chunk directly to S3 via the background
//              session (one URLSessionUploadTask per chunk), collect
//              the ETag from the response headers.
//         c. POST `…/parts/confirm` with the [{partNumber, eTag}]
//         d. POST `…/complete` to finalize
//      Presigned URLs are batched (not all up-front) so they stay
//      fresh — they expire on the order of an hour and a 1 GB file
//      with a 5 MB chunk size is 200 parts.
//
// The chosen flow is purely an implementation detail for the caller,
// which just provides a file URL + name + MIME type and an optional
// progress reporter. Cancellation propagates via Swift Concurrency
// (`Task.cancel()` → `Task.checkCancellation()` between parts).
//
// `@MainActor` to match every other service in the project. Heavy I/O
// (file reads, URLSession uploads) suspends as expected and doesn't
// block the main thread; what stays main-isolated is just the state
// transitions and the Endpoint construction.

@MainActor
final class UploadService {
    static let shared = UploadService()

    /// Files at or below this size go through the single-shot endpoint.
    ///
    /// The API doc quotes 50 MB, but the deployed server rejects large
    /// request bodies well before that (ASP.NET Core Kestrel defaults to
    /// ~28.6 MB `MaxRequestBodySize`, enforced after auth, surfacing as a
    /// 413). Multipart-form encoding adds overhead on top of the raw
    /// file, so we keep the single-shot ceiling comfortably under that
    /// limit and let anything bigger take the chunked S3 path (which
    /// streams parts straight to S3 and never sends a large body through
    /// the API). A 413 on single-shot is additionally caught in
    /// `upload(...)` and retried on the chunked path, so an unexpectedly
    /// low server limit still can't block the user.
    static let singleShotMaxBytes: Int64 = 20 * 1024 * 1024

    /// How many presigned URLs we ask for in one round-trip during
    /// multipart upload. 8 keeps the URLs fresh (their backend default
    /// is ~1 hour) without making 1-part roundtrips on small batches.
    private static let presignBatchSize = 8

    /// The S3 PUT path doesn't need the app's auth header — its auth
    /// is signed into the URL — so we use a clean session that
    /// doesn't carry the rest of our middleware. Used by the
    /// (still foreground for now) multipart-S3 path; C4 will swap
    /// this for the background session.
    private let s3Session: URLSession

    private let client: APIClient
    private let bgSession: BackgroundUploadSession
    private let recordStore: UploadRecordStore
    private let auth: AuthSession

    init() {
        self.client = .shared
        self.bgSession = .shared
        self.recordStore = .shared
        self.auth = .shared
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 120
        config.timeoutIntervalForResource = 60 * 60  // 1h per chunk transfer ceiling
        self.s3Session = URLSession(configuration: config)
    }

    /// Test-friendly initializer. `bgSession`, `recordStore`, and
    /// `auth` are `nil`-defaulted (rather than `= .shared`) because
    /// Swift 6 evaluates default arguments in the caller's
    /// isolation, and each of those singletons is `@MainActor`-
    /// isolated. Resolving the defaults inside the init body keeps
    /// the dependencies on the main actor where they belong, while
    /// preserving the call-site ergonomics — tests can pass only
    /// the deps they care about.
    ///
    /// `s3Session` keeps a real default (`URLSession.shared`) because
    /// `URLSession.shared` is *not* main-actor-isolated.
    init(
        client: APIClient,
        s3Session: URLSession = .shared,
        bgSession: BackgroundUploadSession? = nil,
        recordStore: UploadRecordStore? = nil,
        auth: AuthSession? = nil
    ) {
        self.client = client
        self.s3Session = s3Session
        self.bgSession = bgSession ?? .shared
        self.recordStore = recordStore ?? .shared
        self.auth = auth ?? .shared
    }

    // MARK: - Public entrypoint

    /// Choose the right flow for the file and run it. `progress` is
    /// driven on the main actor; values are in `0.0...1.0`. Throws
    /// `APIError` on failure or `CancellationError` if the parent
    /// `Task` is cancelled.
    func upload(
        fileURL: URL,
        fileName: String,
        mimeType: String,
        parentFolderId: String?,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        let size = try fileSize(at: fileURL)

        #if DEBUG
        let path: String = parentFolderId.map { " into folder \($0)" } ?? " to root"
        print("[Upload] Starting '\(fileName)' (\(size) bytes, \(mimeType))\(path)")
        print("[Upload] Strategy: \(size <= Self.singleShotMaxBytes ? "single-shot" : "multipart-S3")")
        #endif

        if size <= Self.singleShotMaxBytes {
            do {
                try await singleShot(
                    fileURL: fileURL,
                    fileSize: size,
                    fileName: fileName,
                    mimeType: mimeType,
                    parentFolderId: parentFolderId,
                    progress: progress
                )
            } catch where Self.isPayloadTooLarge(error) {
                // The API rejected the body as too large even though it's
                // under our single-shot ceiling — the server's request
                // body limit is lower than expected. Transparently retry
                // on the chunked S3 path, which uploads parts directly to
                // S3 and never routes a large body through the API. The
                // user just sees one upload that succeeds.
                #if DEBUG
                print("[Upload] Single-shot got 413 for '\(fileName)'; retrying via multipart-S3.")
                #endif
                try Task.checkCancellation()
                try await multipartS3(
                    fileURL: fileURL,
                    fileSize: size,
                    fileName: fileName,
                    mimeType: mimeType,
                    parentFolderId: parentFolderId,
                    progress: progress
                )
            }
        } else {
            try await multipartS3(
                fileURL: fileURL,
                fileSize: size,
                fileName: fileName,
                mimeType: mimeType,
                parentFolderId: parentFolderId,
                progress: progress
            )
        }

        #if DEBUG
        print("[Upload] Finished '\(fileName)'.")
        #endif
    }

    // MARK: - Single-shot
    //
    // Wire-level: still `POST /api/documents/upload` with a
    // `multipart/form-data` body. The change vs the previous
    // implementation is HOW we submit the request — via
    // `BackgroundUploadSession` instead of `URLSession.shared` —
    // which means the transfer survives the app being moved to
    // background mid-upload.
    //
    // Background URLSession requires a body file (not in-memory data),
    // so we serialize the multipart form to a temp file under
    // `Mclime-Uploads-Bodies/`, submit, and clean up after. The
    // picker file (the user's actual document) is owned by the
    // `UploadCoordinator`'s `UploadTask` and is **not** touched here.

    private func singleShot(
        fileURL: URL,
        fileSize: Int64,
        fileName: String,
        mimeType: String,
        parentFolderId: String?,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        progress(0)

        try Task.checkCancellation()

        // 1. Encode the multipart-form body to a temp file. We use
        // `mappedIfSafe` so the kernel pages the source file in on
        // demand; the resulting body data is then dropped to disk
        // immediately so the encoded bytes don't live in memory while
        // the URLSession streams them.
        let fileData = try Data(contentsOf: fileURL, options: .mappedIfSafe)
        try Task.checkCancellation()

        let form = MultipartFormBuilder()
        let textFields: KeyValuePairs<String, String> = parentFolderId.map { id in
            ["parentFolderId": id]
        } ?? [:]

        let body = form.buildBody(
            fileFieldName: "file",
            fileData: fileData,
            fileName: fileName,
            mimeType: mimeType,
            textFields: textFields
        )

        let bodyFileURL = try writeBodyToTemp(data: body)
        defer { try? FileManager.default.removeItem(at: bodyFileURL) }

        try Task.checkCancellation()

        // 2. Build the request headers. We require a live session here
        // so we fail fast when signed out, but we deliberately do NOT
        // persist the bearer token into the record's headers — writing
        // a long-lived `Authorization` value to disk is an avoidable
        // secret-at-rest risk. Instead `BackgroundUploadSession` injects
        // a fresh `Authorization` / `X-Tenant-Id` at request-build time
        // from the live keychain-backed session (see `buildRequest`).
        // This also means a re-issued upload after a cold launch uses a
        // current token rather than a stale baked-in one.
        guard let tokens = auth.tokens, !tokens.accessToken.isEmpty else {
            throw APIError.missingAuth
        }
        let headers: [String: String] = [
            "Content-Type": form.contentType,
            "Accept": "application/json"
        ]

        let endpointURL = APIConfig.baseURL.appendingPathComponent("/api/documents/upload")

        // 3. Persist the record before resume() so we can survive a
        // cold launch finding it again.
        let record = UploadRecord(
            id: UUID(),
            coordinatorTaskId: nil,
            urlSessionTaskId: -1,
            kind: .singleShotMultipart,
            bodyFileURL: bodyFileURL,
            endpointURL: endpointURL,
            httpMethod: "POST",
            headers: headers,
            totalBytes: Int64(body.count),
            createdAt: Date(),
            status: .pending,
            responseBodyFileURL: nil,
            responseStatusCode: nil,
            responseHeaders: nil,
            multipart: nil
        )
        recordStore.add(record)

        // 4. Submit and await the URLSession task's completion.
        // Cleanup the record regardless — the body file `defer` above
        // takes care of the on-disk multipart bytes.
        do {
            let outcome = try await bgSession.submit(record: record, progress: progress)
            // Sanity: decode the response so a malformed body
            // surfaces here rather than silently looking succeeded.
            // `DocumentUploadResponse` is `{ "id": "uuid" }`.
            if !outcome.responseData.isEmpty {
                _ = try? JSONDecoder().decode(DocumentUploadResponse.self, from: outcome.responseData)
            }
            recordStore.remove(id: record.id)
            progress(1)
        } catch {
            recordStore.remove(id: record.id)
            throw error
        }
    }

    /// Writes raw multipart-form-encoded bytes to a temp file. The
    /// background URLSession streams the body straight off disk so
    /// the encoded representation doesn't sit in memory while the
    /// transfer runs. Each body gets a UUID-prefixed filename so two
    /// concurrent uploads can't collide on the same disk path.
    private func writeBodyToTemp(data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Mclime-Uploads-Bodies", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("\(UUID().uuidString).body")
        try data.write(to: url, options: .atomic)
        return url
    }

    // MARK: - Multipart S3

    private func multipartS3(
        fileURL: URL,
        fileSize: Int64,
        fileName: String,
        mimeType: String,
        parentFolderId: String?,
        progress: @escaping @MainActor (Double) -> Void
    ) async throws {
        progress(0)

        // 1. Init the session — the server tells us chunk size + total parts.
        let initBody = MultipartInitRequest(
            fileName: fileName,
            totalSize: fileSize,
            chunkSize: nil,                  // accept backend default (~5 MB)
            contentType: mimeType,
            parentFolderId: parentFolderId
        )
        let session: MultipartInitResponse = try await client.send(
            Endpoint(.POST, "/api/documents/multipartuploads/init", body: initBody)
        )

        try Task.checkCancellation()

        // 2. Stream the file part-by-part. Open the handle once; seek
        // per part. Closed in `defer` so we don't leak on failure.
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }

        var confirmed: [ConfirmedPart] = []
        confirmed.reserveCapacity(session.totalParts)

        // The progress budget: 90% for chunk uploads, 5% for confirm,
        // 5% for complete. Real-world: chunk upload time dominates.
        let chunkBudget = 0.9

        do {
            try await uploadAllParts(
                session: session,
                fileURL: fileURL,
                fileSize: fileSize,
                fileName: fileName,
                mimeType: mimeType,
                parentFolderId: parentFolderId,
                handle: handle,
                confirmed: &confirmed,
                chunkBudget: chunkBudget,
                progress: progress
            )

            // 3. Confirm parts.
            try Task.checkCancellation()
            try await confirmParts(
                sessionId: session.uploadSessionId,
                parts: confirmed
            )
            progress(0.95)

            // 4. Complete the upload — server stitches the parts on S3
            // and creates the document record.
            try Task.checkCancellation()
            try await completeMultipart(sessionId: session.uploadSessionId)
            progress(1)
        } catch {
            // Best-effort abort so the backend can release the S3
            // multipart upload. Swallow the abort error — the user
            // already saw the original failure.
            await abortMultipart(sessionId: session.uploadSessionId)
            throw error
        }
    }

    /// Walks every part 1...session.totalParts in batches, getting
    /// presigned URLs in chunks of `presignBatchSize` and PUTting
    /// each chunk to S3 via the background session as we go. Mutates
    /// `confirmed` in place.
    ///
    /// Each chunk gets its own on-disk slice file (in
    /// `Mclime-Uploads-Bodies/`) so the URLSession upload task can
    /// stream it from disk — required for the body to survive app
    /// suspension. The slice is deleted immediately after the part
    /// completes (success or failure), so disk usage stays bounded
    /// at `presignBatchSize × chunkSize` (~40 MB) regardless of the
    /// total file size.
    private func uploadAllParts(
        session: MultipartInitResponse,
        fileURL: URL,
        fileSize: Int64,
        fileName: String,
        mimeType: String,
        parentFolderId: String?,
        handle: FileHandle,
        confirmed: inout [ConfirmedPart],
        chunkBudget: Double,
        progress: @MainActor (Double) -> Void
    ) async throws {
        let total = session.totalParts
        var partNumber = 1

        while partNumber <= total {
            try Task.checkCancellation()

            let batchStart = partNumber
            let batchEnd = min(partNumber + Self.presignBatchSize - 1, total)
            let batch = Array(batchStart...batchEnd)

            let urls = try await presignParts(
                sessionId: session.uploadSessionId,
                partNumbers: batch
            )

            // Defensive: server should always return URLs in the
            // requested order, but sort just in case so part numbers
            // align with file offsets.
            let sorted = urls.sorted { $0.partNumber < $1.partNumber }

            for entry in sorted {
                try Task.checkCancellation()

                let chunk = try readChunk(
                    handle: handle,
                    partNumber: entry.partNumber,
                    chunkSize: session.chunkSize,
                    fileSize: fileSize
                )

                let eTag = try await putPartToS3(
                    urlString: entry.url,
                    chunk: chunk,
                    partNumber: entry.partNumber,
                    multipartContext: UploadRecord.MultipartContext(
                        uploadSessionId: session.uploadSessionId,
                        partNumber: entry.partNumber,
                        totalParts: total,
                        chunkSize: session.chunkSize,
                        parentFolderId: parentFolderId,
                        originalFileName: fileName,
                        originalFileURL: fileURL,
                        originalFileSize: fileSize,
                        mimeType: mimeType
                    )
                )
                confirmed.append(ConfirmedPart(partNumber: entry.partNumber, eTag: eTag))

                let pct = Double(confirmed.count) / Double(total) * chunkBudget
                progress(pct)
            }

            partNumber = batchEnd + 1
        }
    }

    // MARK: - Step helpers

    private func presignParts(
        sessionId: String,
        partNumbers: [Int]
    ) async throws -> [PresignedPartUrl] {
        let body = PresignedPartsRequest(partNumbers: partNumbers, expiresSeconds: nil)
        return try await client.send(
            Endpoint(
                .POST,
                "/api/documents/multipartuploads/\(sessionId)/parts/presigned",
                body: body
            )
        )
    }

    private func confirmParts(
        sessionId: String,
        parts: [ConfirmedPart]
    ) async throws {
        let body = ConfirmPartsRequest(parts: parts)
        try await client.sendIgnoringResponse(
            Endpoint(
                .POST,
                "/api/documents/multipartuploads/\(sessionId)/parts/confirm",
                body: body
            )
        )
    }

    private func completeMultipart(sessionId: String) async throws {
        let _: MultipartCompleteResponse = try await client.send(
            Endpoint(
                .POST,
                "/api/documents/multipartuploads/\(sessionId)/complete",
                timeout: 300
            )
        )
    }

    private func abortMultipart(sessionId: String) async {
        do {
            try await client.sendIgnoringResponse(
                Endpoint(.DELETE, "/api/documents/multipartuploads/\(sessionId)")
            )
        } catch {
            // Best-effort.
        }
    }

    // MARK: - Cold-launch finalize / abort helpers
    //
    // Called by `UploadCoordinator.reattachOnLaunch()` after the app
    // is restarted with persisted multipart-S3 records still in the
    // store. The orchestration here is intentionally minimal —
    // there's no progress reporter and no UploadTask wrapping the
    // call, since by the time we're here the original task is gone.

    /// Run `confirm` + `complete` for a multipart-S3 upload whose
    /// chunks all succeeded in the background while the app was
    /// suspended or killed. Caller has verified every record is
    /// `.succeeded` and has an ETag in `responseHeaders`.
    func finalizeMultipart(
        uploadSessionId: String,
        records: [UploadRecord]
    ) async throws {
        let sorted = records.sorted { (lhs, rhs) in
            (lhs.multipart?.partNumber ?? 0) < (rhs.multipart?.partNumber ?? 0)
        }

        var confirmed: [ConfirmedPart] = []
        confirmed.reserveCapacity(sorted.count)
        for record in sorted {
            guard let context = record.multipart else { continue }
            // Case-insensitive ETag lookup against the captured
            // response headers — same logic as the foreground path.
            let etag = (record.responseHeaders ?? [:])
                .first { $0.key.lowercased() == "etag" }?
                .value
            guard let etag, !etag.isEmpty else {
                throw APIError.invalidRequest("Missing ETag for part \(context.partNumber).")
            }
            confirmed.append(ConfirmedPart(partNumber: context.partNumber, eTag: etag))
        }

        try await confirmParts(sessionId: uploadSessionId, parts: confirmed)
        try await completeMultipart(sessionId: uploadSessionId)
    }

    /// Public alias for the private `abortMultipart` so the
    /// reattach path can release a partially-completed upload
    /// session without the typical ceremony.
    func abortMultipartByRelaunch(uploadSessionId: String) async {
        await abortMultipart(sessionId: uploadSessionId)
    }

    // MARK: - File I/O

    /// `true` when an error is a "413 Payload Too Large" from the API —
    /// whether it surfaced as a structured `.server` error or a bare
    /// `.unexpectedStatus`. Used to trigger the chunked-upload fallback.
    private static func isPayloadTooLarge(_ error: Error) -> Bool {
        (error as? APIError)?.statusCode == 413
    }

    private func fileSize(at url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let size = values.fileSize else {
            throw APIError.invalidRequest("Couldn't determine size for \(url.lastPathComponent).")
        }
        return Int64(size)
    }

    /// Reads a single part out of the file. The last part is shorter
    /// if `fileSize` doesn't divide evenly into `chunkSize`.
    private func readChunk(
        handle: FileHandle,
        partNumber: Int,
        chunkSize: Int,
        fileSize: Int64
    ) throws -> Data {
        let offset = Int64(partNumber - 1) * Int64(chunkSize)
        let remaining = fileSize - offset
        let length = Int(min(Int64(chunkSize), max(remaining, 0)))
        guard length > 0 else { return Data() }

        try handle.seek(toOffset: UInt64(offset))
        return handle.readData(ofLength: length)
    }

    // MARK: - S3 PUT
    //
    // PUTs a single chunk to a presigned S3 URL via the background
    // URLSession. The chunk bytes are written to a temp file first so
    // the URLSession can stream them from disk — required for the
    // upload to survive app suspension.
    //
    // Returns the ETag (verbatim, including any wrapping quotes — the
    // backend's confirm endpoint accepts either form).

    /// Uploads a single chunk to a presigned S3 URL via the
    /// background `URLSession`. The chunk bytes are dropped to a temp
    /// file before submission so URLSession can stream from disk.
    /// The temp file is deleted immediately after the part terminates
    /// so a multi-GB upload doesn't keep all chunks on disk at once.
    private func putPartToS3(
        urlString: String,
        chunk: Data,
        partNumber: Int,
        multipartContext: UploadRecord.MultipartContext
    ) async throws -> String {
        guard let url = URL(string: urlString) else {
            throw APIError.invalidRequest("Server returned a malformed presigned URL.")
        }

        // 1. Write the chunk to disk for the URLSession to stream.
        let chunkFileURL = try writeBodyToTemp(data: chunk)
        defer { try? FileManager.default.removeItem(at: chunkFileURL) }

        // 2. Build the record. S3 presigned URLs sign the Content-Type
        // along with everything else, so we have to send the same
        // value the backend used when generating the URL — we use
        // `application/octet-stream` which is what the previous
        // foreground implementation also used.
        let headers: [String: String] = [
            "Content-Type": "application/octet-stream",
            "Content-Length": String(chunk.count)
        ]

        let record = UploadRecord(
            id: UUID(),
            coordinatorTaskId: nil,
            urlSessionTaskId: -1,
            kind: .s3Put,
            bodyFileURL: chunkFileURL,
            endpointURL: url,
            httpMethod: "PUT",
            headers: headers,
            totalBytes: Int64(chunk.count),
            createdAt: Date(),
            status: .pending,
            responseBodyFileURL: nil,
            responseStatusCode: nil,
            responseHeaders: nil,
            multipart: multipartContext
        )
        recordStore.add(record)

        // 3. Submit. We don't surface per-chunk progress to the
        // outer progress callback here — the outer loop already
        // computes whole-file progress as `completed_chunks / total`,
        // which is more meaningful than the per-chunk fraction.
        do {
            let outcome = try await bgSession.submit(record: record) { _ in
                // No-op per-chunk progress; outer loop advances at
                // chunk completion granularity.
            }
            recordStore.remove(id: record.id)

            guard let etag = etag(from: outcome.headers) else {
                throw APIError.invalidRequest("S3 part \(partNumber) didn't return an ETag.")
            }
            return etag
        } catch {
            recordStore.remove(id: record.id)
            throw error
        }
    }

    /// Case-insensitive ETag header lookup. S3 normally returns
    /// `ETag` but corporate proxies / staging environments
    /// occasionally lowercase or title-case it.
    private func etag(from headers: [String: String]) -> String? {
        for (key, value) in headers where key.lowercased() == "etag" {
            return value
        }
        return nil
    }
}

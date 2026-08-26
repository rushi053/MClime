import Foundation

// MARK: - Multipart upload init
//
// The first call in the large-file flow:
// `POST /api/documents/multipartuploads/init`. Backend gives us the
// session id, the S3 multipart upload id, and a chunk size — we then
// upload each part directly to S3 using presigned URLs.

struct MultipartInitRequest: Encodable {
    let fileName: String
    let totalSize: Int64
    let chunkSize: Int?       // nil → backend default (5 MB)
    let contentType: String?
    let parentFolderId: String?
}

struct MultipartInitResponse: Codable, Sendable {
    let uploadSessionId: String
    let key: String
    let uploadId: String
    let chunkSize: Int
    let totalParts: Int
    let expiresAt: Date
    let parentFolderId: String?
}

// MARK: - Presigned part URLs
//
// `POST /api/documents/multipartuploads/{sessionId}/parts/presigned`

struct PresignedPartsRequest: Encodable {
    let partNumbers: [Int]
    let expiresSeconds: Int?
}

struct PresignedPartUrl: Codable, Sendable, Equatable {
    let partNumber: Int
    let url: String
}

// MARK: - Confirm parts
//
// After each part is `PUT` to S3, S3 returns an `ETag` in its response
// headers. We collect those and confirm them in a single batch via
// `POST /api/documents/multipartuploads/{sessionId}/parts/confirm`.

struct ConfirmedPart: Encodable, Sendable {
    let partNumber: Int
    let eTag: String
}

struct ConfirmPartsRequest: Encodable {
    let parts: [ConfirmedPart]
}

// MARK: - Upload status

struct MultipartStatusDto: Codable, Sendable {
    let id: String
    let fileName: String
    let key: String
    let totalParts: Int
    let parentFolderId: String?
    let receivedParts: Int
}

// MARK: - Complete upload

struct MultipartCompleteResponse: Codable, Sendable {
    let success: Bool
    let key: String?
    let message: String?
}

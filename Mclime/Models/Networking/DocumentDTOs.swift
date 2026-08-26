import Foundation

// MARK: - DocumentMetadataDto
//
// Wire-level shape of a single document, returned by every list /
// detail / search endpoint under `/api/documents/*`. Mirrors the
// "DocumentMetadataDto" in the API doc.
//
// A few fields are documented as nullable; we model them as `String?`
// or enum-with-`.none` so the decoder doesn't choke on missing keys.
//
// `categories` is intentionally a single comma-separated `String?` —
// the API hands it to us that way. We expose a parsed `[String]`
// computed property at the model layer to keep call sites clean.

struct DocumentMetadataDto: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let ownerUserId: String?
    let title: String
    let originalFileName: String
    let contentType: String
    let fileSize: Int64
    let storagePath: String?
    let uploadedBy: String?
    let uploadedAt: Date
    let isStarred: Bool
    let status: String?
    let thumbnailUrl: String?
    let thumbnailStatus: AIProcessingStatus?
    let aiProcessingStatus: AIProcessingStatus?
    let categories: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case ownerUserId
        case title, fileName, name
        case originalFileName, originalFilename
        case contentType, mimeType
        case fileSize, size
        case storagePath
        case uploadedBy
        case uploadedAt, createdAt
        case isStarred
        case status
        case thumbnailUrl
        case thumbnailStatus
        case aiProcessingStatus
        case categories
    }

    init(
        id: String,
        ownerUserId: String?,
        title: String,
        originalFileName: String,
        contentType: String,
        fileSize: Int64,
        storagePath: String?,
        uploadedBy: String?,
        uploadedAt: Date,
        isStarred: Bool,
        status: String?,
        thumbnailUrl: String?,
        thumbnailStatus: AIProcessingStatus?,
        aiProcessingStatus: AIProcessingStatus?,
        categories: String?
    ) {
        self.id = id
        self.ownerUserId = ownerUserId
        self.title = title
        self.originalFileName = originalFileName
        self.contentType = contentType
        self.fileSize = fileSize
        self.storagePath = storagePath
        self.uploadedBy = uploadedBy
        self.uploadedAt = uploadedAt
        self.isStarred = isStarred
        self.status = status
        self.thumbnailUrl = thumbnailUrl
        self.thumbnailStatus = thumbnailStatus
        self.aiProcessingStatus = aiProcessingStatus
        self.categories = categories
    }

    /// Defensive decoder. Several endpoints return slim projections of
    /// this DTO — notably the search `resultDocuments` payload, which
    /// omits `title`, `originalFileName`, `contentType`, etc. Rather
    /// than make every consumer juggle optionals, we substitute
    /// reasonable fallbacks so the type stays ergonomic.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)

        // `id` is the only field a document genuinely cannot exist
        // without — anything else can be reconstructed or defaulted.
        self.id = try c.decode(String.self, forKey: .id)

        self.ownerUserId = try c.decodeIfPresent(String.self, forKey: .ownerUserId)

        // Pull whichever filename-ish key the server provided.
        let fileNameCandidate =
            try c.decodeIfPresent(String.self, forKey: .originalFileName)
            ?? c.decodeIfPresent(String.self, forKey: .originalFilename)
            ?? c.decodeIfPresent(String.self, forKey: .fileName)
            ?? c.decodeIfPresent(String.self, forKey: .name)

        let titleCandidate =
            try c.decodeIfPresent(String.self, forKey: .title)
            ?? c.decodeIfPresent(String.self, forKey: .name)
            ?? c.decodeIfPresent(String.self, forKey: .fileName)

        // Each falls back to the other when missing; final fallback is
        // a generic placeholder so the UI never shows an empty string.
        self.title = titleCandidate ?? fileNameCandidate ?? "Untitled document"
        self.originalFileName = fileNameCandidate ?? titleCandidate ?? "document"

        self.contentType =
            try c.decodeIfPresent(String.self, forKey: .contentType)
            ?? c.decodeIfPresent(String.self, forKey: .mimeType)
            ?? "application/octet-stream"

        self.fileSize =
            try c.decodeIfPresent(Int64.self, forKey: .fileSize)
            ?? c.decodeIfPresent(Int64.self, forKey: .size)
            ?? 0

        self.storagePath = try c.decodeIfPresent(String.self, forKey: .storagePath)
        self.uploadedBy = try c.decodeIfPresent(String.self, forKey: .uploadedBy)

        self.uploadedAt =
            try c.decodeIfPresent(Date.self, forKey: .uploadedAt)
            ?? c.decodeIfPresent(Date.self, forKey: .createdAt)
            ?? Date()

        self.isStarred = try c.decodeIfPresent(Bool.self, forKey: .isStarred) ?? false
        self.status = try c.decodeIfPresent(String.self, forKey: .status)
        self.thumbnailUrl = try c.decodeIfPresent(String.self, forKey: .thumbnailUrl)
        self.thumbnailStatus = try c.decodeIfPresent(AIProcessingStatus.self, forKey: .thumbnailStatus)
        self.aiProcessingStatus = try c.decodeIfPresent(AIProcessingStatus.self, forKey: .aiProcessingStatus)
        self.categories = try c.decodeIfPresent(String.self, forKey: .categories)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(ownerUserId, forKey: .ownerUserId)
        try c.encode(title, forKey: .title)
        try c.encode(originalFileName, forKey: .originalFileName)
        try c.encode(contentType, forKey: .contentType)
        try c.encode(fileSize, forKey: .fileSize)
        try c.encodeIfPresent(storagePath, forKey: .storagePath)
        try c.encodeIfPresent(uploadedBy, forKey: .uploadedBy)
        try c.encode(uploadedAt, forKey: .uploadedAt)
        try c.encode(isStarred, forKey: .isStarred)
        try c.encodeIfPresent(status, forKey: .status)
        try c.encodeIfPresent(thumbnailUrl, forKey: .thumbnailUrl)
        try c.encodeIfPresent(thumbnailStatus, forKey: .thumbnailStatus)
        try c.encodeIfPresent(aiProcessingStatus, forKey: .aiProcessingStatus)
        try c.encodeIfPresent(categories, forKey: .categories)
    }

    /// Returns a copy of `self` with the requested fields replaced.
    /// Used by view-models that store DTOs as their canonical state
    /// and need to apply small optimistic mutations (e.g. flipping
    /// `aiProcessingStatus` to `.queued` while the manual-retry call
    /// is in flight).
    func with(
        aiProcessingStatus: AIProcessingStatus? = nil,
        isStarred: Bool? = nil,
        title: String? = nil
    ) -> DocumentMetadataDto {
        DocumentMetadataDto(
            id: id,
            ownerUserId: ownerUserId,
            title: title ?? self.title,
            originalFileName: originalFileName,
            contentType: contentType,
            fileSize: fileSize,
            storagePath: storagePath,
            uploadedBy: uploadedBy,
            uploadedAt: uploadedAt,
            isStarred: isStarred ?? self.isStarred,
            status: status,
            thumbnailUrl: thumbnailUrl,
            thumbnailStatus: thumbnailStatus,
            aiProcessingStatus: aiProcessingStatus ?? self.aiProcessingStatus,
            categories: categories
        )
    }
}

// MARK: - AIProcessingStatus
//
// The full state machine the backend emits for both AI ingestion and
// thumbnail generation. We model all five values verbatim instead of
// collapsing into the UI's three-state "ready/processing/failed" — the
// raw enum lives on the DTO; mapping happens at the model layer.
//
// Decoder is lenient: any unknown string falls back to `.none` rather
// than throwing, so a future server-side state addition (e.g. a
// `Cancelled`) doesn't take the whole list response down with it.

enum AIProcessingStatus: String, Codable, Sendable, CaseIterable {
    case none = "None"
    case queued = "Queued"
    case processing = "Processing"
    case completed = "Completed"
    case failed = "Failed"

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        self = AIProcessingStatus(rawValue: raw) ?? .none
    }

    /// `true` while the doc is somewhere on the path to a terminal
    /// state. Drives the "should I keep polling?" decision.
    var isInFlight: Bool {
        switch self {
        case .none, .queued, .processing: return true
        case .completed, .failed: return false
        }
    }
}

// MARK: - Document operation responses

/// `POST /api/documents/upload` returns just the new document's id.
struct DocumentUploadResponse: Codable, Sendable {
    let id: String
}

/// `GET /api/documents/{id}/download` returns a presigned S3 URL,
/// valid for ~15 minutes. Never persist this — fetch on demand.
struct DocumentDownloadResponse: Codable, Sendable {
    let url: String
}

/// `PUT /api/documents/{id}/rename` request body.
struct DocumentRenameRequest: Encodable {
    let newTitle: String
}

/// Most rename endpoints return `{ success, message }`; we already
/// have `OperationResultDto` for that shape (defined below).
struct OperationResultDto: Codable, Sendable {
    let success: Bool?
    let message: String?
    let errorCode: String?
}

/// `POST /api/documents/{id}/move` request body. Pass `nil` (or the
/// nil-UUID) to move a document to root.
struct DocumentMoveRequest: Encodable {
    let folderId: String?
}

/// Bulk operation request shared by trash/restore/permanent-bulk.
struct BulkDocumentIdsRequest: Encodable {
    let documentIds: [String]
}

/// Bulk responses surface different counter keys (`updated` vs
/// `deleted`) — accept either.
struct BulkDocumentResult: Codable, Sendable {
    let updated: Int?
    let deleted: Int?

    /// Whichever counter the endpoint provided. Falls back to 0 if
    /// the server omitted both (shouldn't happen, but be tolerant).
    var affectedCount: Int { updated ?? deleted ?? 0 }
}

// MARK: - AI processing failure

struct AIProcessingFailureDto: Codable, Sendable {
    let reason: String
}

struct AIProcessingRetryResponse: Codable, Sendable {
    let message: String
}

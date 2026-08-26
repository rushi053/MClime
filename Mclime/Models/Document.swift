import Foundation

// MARK: - Document
//
// UI model for a stored document. Mirrors `DocumentMetadataDto`
// one-for-one (so `init(from dto:)` is just field copying), then layers
// on display helpers — `displayName`, `fileType`, formatted dates, the
// collapsed three-state `ProcessingStatus` the existing UI is built
// around — to keep call sites readable.
//
// Rule of thumb: anything that's wire data lives on the stored
// properties; anything that's a derived view concern lives in a
// computed property.

struct Document: Identifiable, Hashable, Codable {
    let id: String
    var ownerUserId: String?
    /// Display title — may differ from filename if the user (or the
    /// AI) renamed the document after upload.
    var title: String
    /// Original filename at upload time. We never mutate this; it's
    /// the source of truth for `fileExtension`.
    let originalFileName: String
    /// MIME type (e.g. `application/pdf`). Drives `fileType` when the
    /// extension is ambiguous (e.g. images shared with no extension).
    let contentType: String
    let fileSize: Int64
    let storagePath: String?
    let uploadedBy: String?
    let uploadedAt: Date
    var isStarred: Bool
    /// Free-form server status string. Distinct from
    /// `aiProcessingStatus` and rarely surfaced; kept verbatim.
    var rawStatus: String?
    /// Pre-signed S3 thumbnail URL valid ~15 min. Not persisted.
    var thumbnailUrl: String?
    var thumbnailStatus: AIProcessingStatus
    var aiProcessingStatus: AIProcessingStatus
    /// Comma-separated list as the API delivers it. Use
    /// `categoryNames` to consume.
    var categories: String?

    // MARK: - Mapping

    init(from dto: DocumentMetadataDto) {
        self.id = dto.id
        self.ownerUserId = dto.ownerUserId
        self.title = dto.title.isEmpty ? dto.originalFileName : dto.title
        self.originalFileName = dto.originalFileName
        self.contentType = dto.contentType
        self.fileSize = dto.fileSize
        self.storagePath = dto.storagePath
        self.uploadedBy = dto.uploadedBy
        self.uploadedAt = dto.uploadedAt
        self.isStarred = dto.isStarred
        self.rawStatus = dto.status
        self.thumbnailUrl = dto.thumbnailUrl
        self.thumbnailStatus = dto.thumbnailStatus ?? .none
        self.aiProcessingStatus = dto.aiProcessingStatus ?? .none
        self.categories = dto.categories
    }

    /// Lighter projection used by search results, where we don't get
    /// the full document metadata. Missing fields fall back to
    /// reasonable defaults so we can still render a card.
    init(from relevant: RelevantDocumentDto) {
        self.id = relevant.documentId
        self.ownerUserId = nil
        self.title = relevant.displayTitle
        self.originalFileName = relevant.originalFileName ?? relevant.displayTitle
        self.contentType = relevant.contentType ?? "application/octet-stream"
        self.fileSize = relevant.fileSize ?? 0
        self.storagePath = nil
        self.uploadedBy = nil
        self.uploadedAt = relevant.uploadedAt ?? Date()
        self.isStarred = relevant.isStarred ?? false
        self.rawStatus = nil
        self.thumbnailUrl = relevant.thumbnailUrl
        self.thumbnailStatus = .none
        self.aiProcessingStatus = .completed
        self.categories = relevant.categories
    }

    // MARK: - Display helpers

    /// Truncated for tight rows (e.g. trash list). Cards that have
    /// room to breathe should use `title` directly.
    var displayName: String {
        title.count > 40 ? String(title.prefix(37)) + "..." : title
    }

    /// File extension lowercased (no leading dot). Used by
    /// `FileType` and the metadata sheet's "Type" row.
    var fileExtension: String {
        let trimmed = originalFileName as NSString
        let ext = trimmed.pathExtension
        return ext.lowercased()
    }

    /// Categorical file kind for icon + tinting. Resolves from MIME
    /// type first (more reliable across platforms), falling back to
    /// the filename extension.
    var fileType: FileType {
        FileType(contentType: contentType, fileExtension: fileExtension)
    }

    /// Best-effort "modified at" — the API doesn't expose a separate
    /// modified timestamp (uploads are immutable on the server side),
    /// so we just surface upload time. Keeps existing UI bindings
    /// working without inventing data.
    var lastModifiedAt: Date { uploadedAt }

    /// Aliases preserved so the rest of the UI compiles without
    /// touching every reference. New code should use `fileSize`.
    var sizeBytes: Int64 { fileSize }

    /// Backwards-compatible name accessor for legacy call sites.
    var name: String {
        get { title }
        set { title = newValue }
    }

    /// Parsed list of category names, with whitespace trimmed and
    /// blank entries dropped. The API delivers categories as a
    /// single comma-separated string per document.
    var categoryNames: [String] {
        guard let categories else { return [] }
        return categories
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    // MARK: - ProcessingStatus
    //
    // Three-state UI projection of `aiProcessingStatus`. The five
    // backend states collapse cleanly:
    //
    //   • None / Queued / Processing → .processing
    //   • Completed                  → .ready
    //   • Failed                     → .failed
    //
    // Kept as a separate enum (rather than aliasing
    // `AIProcessingStatus`) because the UI's icon + label conventions
    // pre-date the API mapping and the design language is built
    // around three states.

    var status: ProcessingStatus {
        switch aiProcessingStatus {
        case .none, .queued, .processing: return .processing
        case .completed: return .ready
        case .failed: return .failed
        }
    }

    /// `true` while the AI pipeline is still working on this doc;
    /// drives the "should I keep polling /api/documents/{id}?" decision.
    var isAIInFlight: Bool { aiProcessingStatus.isInFlight }

    enum ProcessingStatus: String, Codable, CaseIterable {
        case ready
        case processing
        case failed

        var icon: String {
            switch self {
            case .ready: return "checkmark.circle.fill"
            case .processing: return "clock.fill"
            case .failed: return "exclamationmark.triangle.fill"
            }
        }

        var accessibilityLabel: String {
            switch self {
            case .ready: return "Ready"
            case .processing: return "Processing"
            case .failed: return "Failed"
            }
        }
    }
}

// MARK: - FileType

enum FileType: Equatable {
    case pdf
    case excel
    case word
    case image
    case other(String)

    /// Resolves from MIME type primarily; falls back to extension when
    /// the MIME type is generic (e.g. `application/octet-stream`).
    init(contentType: String, fileExtension: String) {
        let lower = contentType.lowercased()
        if lower.hasPrefix("image/") { self = .image; return }
        if lower == "application/pdf" { self = .pdf; return }
        if lower.contains("spreadsheet") || lower.contains("excel") || lower.contains("csv") {
            self = .excel; return
        }
        if lower.contains("word") || lower.contains("text") || lower.contains("document") {
            self = .word; return
        }

        // Fall back to extension — covers MIME-less uploads (or
        // generic `application/octet-stream`).
        self = FileType(extension: fileExtension)
    }

    /// Extension-only initializer kept for places that don't have a
    /// MIME type handy (e.g. picker previews before upload completes).
    init(extension ext: String) {
        switch ext.lowercased() {
        case "pdf": self = .pdf
        case "xlsx", "xls", "csv": self = .excel
        case "docx", "doc", "txt", "rtf", "md": self = .word
        case "png", "jpg", "jpeg", "gif", "webp", "heic", "heif": self = .image
        default: self = .other(ext)
        }
    }

    var systemImage: String {
        switch self {
        case .pdf: return "doc.fill"
        case .excel: return "tablecells.fill"
        case .word: return "doc.text.fill"
        case .image: return "photo.fill"
        case .other: return "doc.fill"
        }
    }

    var iconColor: String {
        switch self {
        case .pdf: return "mcIconPDF"
        case .excel: return "mcIconExcel"
        case .word: return "mcIconWord"
        case .image: return "mcIconImage"
        case .other: return "mcTextSecondary"
        }
    }
}

// MARK: - Placeholder Data
//
// Tiny set of stub documents used by SwiftUI previews and as the
// initial-empty-state seed in `AppState` until the first network
// load lands. *Not* used by the runtime UI on the device.

extension Document {
    static let placeholderData: [Document] = [
        Document(from: DocumentMetadataDto(
            id: "doc-001",
            ownerUserId: "user-1",
            title: "Annual Report 2026",
            originalFileName: "Annual_Report_2026.pdf",
            contentType: "application/pdf",
            fileSize: 2_516_582,
            storagePath: nil,
            uploadedBy: "user-1",
            uploadedAt: Date().addingTimeInterval(-172_800),
            isStarred: false,
            status: nil,
            thumbnailUrl: nil,
            thumbnailStatus: .completed,
            aiProcessingStatus: .completed,
            categories: "Finance,Reports"
        )),
        Document(from: DocumentMetadataDto(
            id: "doc-002",
            ownerUserId: "user-1",
            title: "Q1 Revenue Analysis",
            originalFileName: "Q1_Revenue_Analysis.xlsx",
            contentType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            fileSize: 911_360,
            storagePath: nil,
            uploadedBy: "user-1",
            uploadedAt: Date().addingTimeInterval(-432_000),
            isStarred: true,
            status: nil,
            thumbnailUrl: nil,
            thumbnailStatus: .completed,
            aiProcessingStatus: .completed,
            categories: "Finance"
        )),
        Document(from: DocumentMetadataDto(
            id: "doc-003",
            ownerUserId: "user-1",
            title: "Vendor XYZ Contract",
            originalFileName: "Contract_Vendor_XYZ.pdf",
            contentType: "application/pdf",
            fileSize: 1_258_291,
            storagePath: nil,
            uploadedBy: "user-1",
            uploadedAt: Date().addingTimeInterval(-604_800),
            isStarred: false,
            status: nil,
            thumbnailUrl: nil,
            thumbnailStatus: .processing,
            aiProcessingStatus: .processing,
            categories: "Legal"
        ))
    ]

    static let trashData: [Document] = [
        Document(from: DocumentMetadataDto(
            id: "trash-001",
            ownerUserId: "user-1",
            title: "Old Budget 2025",
            originalFileName: "Old_Budget_2025.xlsx",
            contentType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
            fileSize: 654_321,
            storagePath: nil,
            uploadedBy: "user-1",
            uploadedAt: Date().addingTimeInterval(-5_184_000),
            isStarred: false,
            status: nil,
            thumbnailUrl: nil,
            thumbnailStatus: .completed,
            aiProcessingStatus: .completed,
            categories: nil
        ))
    ]
}

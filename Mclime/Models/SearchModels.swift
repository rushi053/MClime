import Foundation

// MARK: - SearchSource
//
// UI-facing projection of `RelevantDocumentDto`. Search results carry
// a sparse subset of the full `DocumentMetadataDto` (the API doc lists
// fewer fields), so we model the UI-relevant fields here and provide
// a helper to convert to a full `Document` when the user opens the
// source for detail view.

struct SearchSource: Identifiable, Hashable, Sendable {
    /// Document id — same identifier the rest of the app uses.
    let id: String
    let title: String
    let originalFileName: String
    let contentType: String?
    let fileSize: Int64?
    let uploadedAt: Date?
    let isStarred: Bool
    let thumbnailUrl: String?
    let categoryNames: [String]

    var fileExtension: String {
        (originalFileName as NSString).pathExtension.lowercased()
    }

    var fileType: FileType {
        if let ct = contentType, !ct.isEmpty {
            return FileType(contentType: ct, fileExtension: fileExtension)
        }
        return FileType(extension: fileExtension)
    }

    /// Short relevance line for the source row. The API doesn't expose
    /// a per-document relevance score, so we surface the categories
    /// (when present) and otherwise fall back to the file type label.
    var subtitle: String {
        if !categoryNames.isEmpty {
            return categoryNames.joined(separator: " · ")
        }
        return fileExtension.isEmpty ? "Document" : fileExtension.uppercased()
    }

    init(from dto: RelevantDocumentDto) {
        self.id = dto.documentId
        self.title = dto.displayTitle
        self.originalFileName = dto.originalFileName ?? dto.displayTitle
        self.contentType = dto.contentType
        self.fileSize = dto.fileSize
        self.uploadedAt = dto.uploadedAt
        self.isStarred = dto.isStarred ?? false
        self.thumbnailUrl = dto.thumbnailUrl
        self.categoryNames = (dto.categories ?? "")
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// Synthesize a `Document` suitable for opening the preview
    /// surface. Search results carry a slim projection (no
    /// `storagePath`, no AI status, etc.) so the missing fields fall
    /// back to neutral defaults — preview doesn't depend on them.
    var asDocument: Document {
        Document(from: DocumentMetadataDto(
            id: id,
            ownerUserId: nil,
            title: title,
            originalFileName: originalFileName,
            contentType: contentType ?? "application/octet-stream",
            fileSize: fileSize ?? 0,
            storagePath: nil,
            uploadedBy: nil,
            uploadedAt: uploadedAt ?? Date(),
            isStarred: isStarred,
            status: nil,
            thumbnailUrl: thumbnailUrl,
            thumbnailStatus: .completed,
            aiProcessingStatus: .completed,
            categories: categoryNames.isEmpty ? nil : categoryNames.joined(separator: ",")
        ))
    }
}

// MARK: - SearchVote
//
// Tri-state vote used by the answer card. Encoded with the wire
// rating (`1` / `-1`) only when a non-`.none` value is sent.

enum SearchVote: Equatable, Sendable {
    case none
    case up
    case down

    var rating: Int? {
        switch self {
        case .none: return nil
        case .up: return 1
        case .down: return -1
        }
    }
}

// MARK: - RecentSearch
//
// Locally-persisted record of a past question + the search log id the
// server returned for it. The API doesn't expose a "list all my
// searches" endpoint, only `GET /api/search/{id}`, so we keep our own
// recents on-device and replay individual entries on tap.

struct RecentSearch: Codable, Identifiable, Hashable, Sendable {
    let id: String           // searchLogId
    let question: String
    let createdAt: Date
}

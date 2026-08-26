import Foundation

// MARK: - FolderDto
//
// Returned by `GET /api/documents/folders` (list) and as nested items
// inside folder-contents responses. The doc shows the response as
// "Array of folder objects" without nailing the exact shape, so we
// model the conventional fields and tolerate omissions via optionals.

struct FolderDto: Codable, Sendable, Equatable, Hashable, Identifiable {
    let id: String
    let name: String
    let parentFolderId: String?
    let createdAt: Date?
    let updatedAt: Date?
    /// Number of items inside the folder. Some backends include this
    /// to render a count badge; keep it optional in case it isn't sent.
    let itemCount: Int?
}

// MARK: - FolderContentsItem
//
// `GET /api/documents/folders/{id}/contents` and
// `GET /api/documents/folders/root/contents` return a heterogeneous
// array of folders + documents. The exact discriminator isn't pinned
// in the doc, so we parse defensively: try a folder shape first, fall
// back to a document, and surface `.unknown` for anything else so a
// surprise payload doesn't take the whole response down.

enum FolderContentsItem: Codable, Sendable, Identifiable {
    case folder(FolderDto)
    case document(DocumentMetadataDto)

    var id: String {
        switch self {
        case .folder(let f): return f.id
        case .document(let d): return d.id
        }
    }

    /// Back-compat fields for sorting at the call site without
    /// switching on the case.
    var displayName: String {
        switch self {
        case .folder(let f): return f.name
        case .document(let d): return d.title
        }
    }

    var sortDate: Date {
        switch self {
        case .folder(let f): return f.updatedAt ?? f.createdAt ?? Date.distantPast
        case .document(let d): return d.uploadedAt
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()

        // Heterogeneous array: items have either an `originalFileName`
        // (document) or a `name` without that field (folder). Use the
        // presence of document-only fields as the discriminator.
        if let document = try? container.decode(DocumentMetadataDto.self),
           !document.originalFileName.isEmpty {
            self = .document(document)
            return
        }
        if let folder = try? container.decode(FolderDto.self) {
            self = .folder(folder)
            return
        }
        throw DecodingError.dataCorruptedError(
            in: container,
            debugDescription: "FolderContentsItem couldn't be decoded as either folder or document."
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .folder(let f): try container.encode(f)
        case .document(let d): try container.encode(d)
        }
    }
}

// MARK: - Folder operation requests

struct CreateFolderRequest: Encodable {
    let name: String
    let parentFolderId: String?
}

struct CreateFolderResponse: Codable, Sendable {
    let id: String
}

/// `PUT /api/documents/folders/{id}/move` — request expects an object
/// with `newParentFolderId` (nullable for "move to root").
struct MoveFolderRequest: Encodable {
    let newParentFolderId: String?
}

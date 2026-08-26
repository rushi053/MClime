import Foundation

// MARK: - DocumentService
//
// Wraps every endpoint under `/api/documents/*` (except multipart
// upload, which lives in `UploadService` because the flow is its own
// state machine). All methods are typed against the DTOs in
// `Models/Networking/DocumentDTOs.swift`; mapping to the UI's
// `Document` model happens at the view-model boundary.
//
// Pagination convention shared across list endpoints:
//   • `limit` defaults to 50 (server-side default per the API doc)
//   • `offset` defaults to 0
//   • The response is a plain JSON array (no envelope)
//
// Search filters all live on the same `DocumentSearchQuery` value so
// the call site doesn't need to remember which keyword corresponds
// to which query parameter.

@MainActor
final class DocumentService {
    static let shared = DocumentService()

    private let client: APIClient

    init() {
        self.client = .shared
    }

    init(client: APIClient) {
        self.client = client
    }

    // MARK: - Search / list

    /// `GET /api/documents/search`
    /// Returns documents matching the supplied filters, paginated.
    func search(_ query: DocumentSearchQuery = .default) async throws -> [DocumentMetadataDto] {
        try await client.send(
            Endpoint(.GET, "/api/documents/search",
                     query: query.queryItems)
        )
    }

    /// `GET /api/documents/{id}` — single document metadata.
    /// Throws `APIError.server(404, …)` if the doc was deleted or
    /// the user no longer has access.
    func get(id: String) async throws -> DocumentMetadataDto {
        try await client.send(
            Endpoint(.GET, "/api/documents/\(id)")
        )
    }

    /// `GET /api/documents/starred` — same query parameters as search.
    func starred(_ query: DocumentSearchQuery = .default) async throws -> [DocumentMetadataDto] {
        try await client.send(
            Endpoint(.GET, "/api/documents/starred",
                     query: query.queryItems)
        )
    }

    /// `GET /api/documents/trash` — soft-deleted documents.
    func trash(_ query: DocumentSearchQuery = .default) async throws -> [DocumentMetadataDto] {
        try await client.send(
            Endpoint(.GET, "/api/documents/trash",
                     query: query.queryItems)
        )
    }

    // MARK: - Download URL

    /// `GET /api/documents/{id}/download` — returns a presigned S3 URL
    /// valid for ~15 min. Caller must use it immediately and never
    /// persist it.
    func downloadURL(for id: String) async throws -> URL {
        let response: DocumentDownloadResponse = try await client.send(
            Endpoint(.GET, "/api/documents/\(id)/download")
        )
        guard let url = URL(string: response.url) else {
            throw APIError.invalidRequest("Server returned a malformed download URL.")
        }
        return url
    }

    // MARK: - Mutations

    /// `PUT /api/documents/{id}/rename`
    @discardableResult
    func rename(id: String, to newTitle: String) async throws -> OperationResultDto {
        let body = DocumentRenameRequest(newTitle: newTitle)
        return try await client.send(
            Endpoint(.PUT, "/api/documents/\(id)/rename", body: body)
        )
    }

    /// `POST /api/documents/{id}/move`. Pass `nil` to move to root.
    func move(id: String, toFolder folderId: String?) async throws {
        let body = DocumentMoveRequest(folderId: folderId)
        try await client.sendIgnoringResponse(
            Endpoint(.POST, "/api/documents/\(id)/move", body: body)
        )
    }

    /// `POST /api/documents/{id}/star`
    func star(id: String) async throws {
        try await client.sendIgnoringResponse(
            Endpoint(.POST, "/api/documents/\(id)/star")
        )
    }

    /// `DELETE /api/documents/{id}/star`
    func unstar(id: String) async throws {
        try await client.sendIgnoringResponse(
            Endpoint(.DELETE, "/api/documents/\(id)/star")
        )
    }

    /// `POST /api/documents/{id}/trash`
    func moveToTrash(id: String) async throws {
        try await client.sendIgnoringResponse(
            Endpoint(.POST, "/api/documents/\(id)/trash")
        )
    }

    /// `POST /api/documents/{id}/restore`
    func restore(id: String) async throws {
        try await client.sendIgnoringResponse(
            Endpoint(.POST, "/api/documents/\(id)/restore")
        )
    }

    /// `DELETE /api/documents/{id}/permanent`
    func permanentlyDelete(id: String) async throws {
        try await client.sendIgnoringResponse(
            Endpoint(.DELETE, "/api/documents/\(id)/permanent")
        )
    }

    // MARK: - Bulk

    @discardableResult
    func bulkTrash(ids: [String]) async throws -> Int {
        let body = BulkDocumentIdsRequest(documentIds: ids)
        let result: BulkDocumentResult = try await client.send(
            Endpoint(.POST, "/api/documents/trash/bulk", body: body)
        )
        return result.affectedCount
    }

    @discardableResult
    func bulkRestore(ids: [String]) async throws -> Int {
        let body = BulkDocumentIdsRequest(documentIds: ids)
        let result: BulkDocumentResult = try await client.send(
            Endpoint(.POST, "/api/documents/restore/bulk", body: body)
        )
        return result.affectedCount
    }

    @discardableResult
    func bulkPermanentlyDelete(ids: [String]) async throws -> Int {
        let body = BulkDocumentIdsRequest(documentIds: ids)
        let result: BulkDocumentResult = try await client.send(
            Endpoint(.DELETE, "/api/documents/permanent/bulk", body: body)
        )
        return result.affectedCount
    }

    // MARK: - AI processing recovery

    /// `GET /api/ai-processing/{documentId}/failure`
    func aiFailureReason(documentId: String) async throws -> String {
        let dto: AIProcessingFailureDto = try await client.send(
            Endpoint(.GET, "/api/ai-processing/\(documentId)/failure")
        )
        return dto.reason
    }

    /// `POST /api/ai-processing/{documentId}/manual-retry` — server
    /// returns 202; the message is informational.
    @discardableResult
    func retryAIProcessing(documentId: String) async throws -> String {
        let dto: AIProcessingRetryResponse = try await client.send(
            Endpoint(.POST, "/api/ai-processing/\(documentId)/manual-retry")
        )
        return dto.message
    }
}

// MARK: - DocumentSearchQuery
//
// Strongly-typed bag for `/api/documents/search` query parameters.
// Defaults match the server defaults so a bare `DocumentSearchQuery()`
// requests the first page of all documents.

struct DocumentSearchQuery: Equatable, Sendable {
    var query: String?
    var contentType: String?
    var categoryId: String?
    var from: Date?
    var to: Date?
    var limit: Int = 50
    var offset: Int = 0

    /// "No filters, first page" — what the server applies when every
    /// parameter is omitted. `nonisolated` so it's safely usable as a
    /// default-parameter value from any actor context.
    nonisolated static let `default` = DocumentSearchQuery()

    /// Translates to `[URLQueryItem]`. Omits any field that's nil /
    /// empty so we don't send `?query=` (which some backends treat
    /// differently from "no filter").
    var queryItems: [URLQueryItem] {
        var items: [URLQueryItem] = []
        if let query, !query.isEmpty { items.append(.init(name: "query", value: query)) }
        if let contentType, !contentType.isEmpty {
            items.append(.init(name: "contentType", value: contentType))
        }
        if let categoryId, !categoryId.isEmpty {
            items.append(.init(name: "categoryId", value: categoryId))
        }
        if let from { items.append(.init(name: "from", value: Self.iso8601.string(from: from))) }
        if let to { items.append(.init(name: "to", value: Self.iso8601.string(from: to))) }
        items.append(.init(name: "limit", value: String(limit)))
        items.append(.init(name: "offset", value: String(offset)))
        return items
    }

    private static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}

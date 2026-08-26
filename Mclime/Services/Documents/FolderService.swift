import Foundation

// MARK: - FolderService
//
// Wraps `/api/documents/folders/*`. Folder operations are conceptually
// adjacent to documents but get their own service so the document
// service stays focused on per-document calls.

@MainActor
final class FolderService {
    static let shared = FolderService()

    private let client: APIClient

    init() {
        self.client = .shared
    }

    init(client: APIClient) {
        self.client = client
    }

    // MARK: - List

    /// `GET /api/documents/folders` — returns folders, optionally
    /// filtered by parent. Pass `nil` for `parentFolderId` to list
    /// root folders.
    func listFolders(parentFolderId: String? = nil) async throws -> [FolderDto] {
        var query: [URLQueryItem] = []
        if let parentFolderId {
            query.append(.init(name: "parentFolderId", value: parentFolderId))
        }
        return try await client.send(
            Endpoint(.GET, "/api/documents/folders", query: query)
        )
    }

    /// `GET /api/documents/folders/{id}/contents` — heterogeneous list
    /// of subfolders + documents inside the given folder.
    func listContents(
        folderId: String,
        limit: Int = 50,
        offset: Int = 0
    ) async throws -> [FolderContentsItem] {
        try await client.send(
            Endpoint(
                .GET,
                "/api/documents/folders/\(folderId)/contents",
                query: [
                    URLQueryItem(name: "limit", value: String(limit)),
                    URLQueryItem(name: "offset", value: String(offset))
                ]
            )
        )
    }

    /// `GET /api/documents/folders/root/contents` — items not inside
    /// any folder.
    func listRootContents(limit: Int = 50, offset: Int = 0) async throws -> [FolderContentsItem] {
        try await client.send(
            Endpoint(
                .GET,
                "/api/documents/folders/root/contents",
                query: [
                    URLQueryItem(name: "limit", value: String(limit)),
                    URLQueryItem(name: "offset", value: String(offset))
                ]
            )
        )
    }

    // MARK: - Create / rename / move / delete

    /// `POST /api/documents/folders` — pass `parentFolderId = nil` to
    /// create at root.
    @discardableResult
    func create(name: String, parentFolderId: String? = nil) async throws -> String {
        let body = CreateFolderRequest(name: name, parentFolderId: parentFolderId)
        let response: CreateFolderResponse = try await client.send(
            Endpoint(.POST, "/api/documents/folders", body: body)
        )
        return response.id
    }

    /// `PUT /api/documents/folders/{id}/rename` — request body is a
    /// plain JSON-encoded string, not an object.
    @discardableResult
    func rename(id: String, to newName: String) async throws -> OperationResultDto {
        try await client.send(
            Endpoint(
                .PUT,
                "/api/documents/folders/\(id)/rename",
                body: newName,
                bodyIsRawString: true
            )
        )
    }

    /// `PUT /api/documents/folders/{id}/move` — pass `nil` to move
    /// to root.
    @discardableResult
    func move(id: String, toParent newParentFolderId: String?) async throws -> OperationResultDto {
        let body = MoveFolderRequest(newParentFolderId: newParentFolderId)
        return try await client.send(
            Endpoint(.PUT, "/api/documents/folders/\(id)/move", body: body)
        )
    }

    /// `DELETE /api/documents/folders/{id}` — folder must be empty.
    /// On a non-empty folder the API returns a 400 with
    /// `errorCode == "InvalidOperationException"`; surface as a
    /// regular `APIError.server` so the UI can display the message.
    @discardableResult
    func delete(id: String) async throws -> OperationResultDto {
        try await client.send(
            Endpoint(.DELETE, "/api/documents/folders/\(id)")
        )
    }
}

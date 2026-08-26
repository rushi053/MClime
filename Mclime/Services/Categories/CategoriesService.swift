import Foundation

// MARK: - CategoriesService
//
// Thin wrapper around `GET /api/categories`. Soft-deleted categories
// (`isDeleted == true`) are filtered out at this layer so call sites
// don't have to remember.

@MainActor
final class CategoriesService {
    static let shared = CategoriesService()

    private let client: APIClient

    init() {
        self.client = .shared
    }

    init(client: APIClient) {
        self.client = client
    }

    /// Returns active (non-deleted) categories sorted alphabetically
    /// by name. Empty array if the tenant has no categories yet.
    func list() async throws -> [CategoryDto] {
        let raw: [CategoryDto] = try await client.send(
            Endpoint(.GET, "/api/categories")
        )
        return raw
            .filter { ($0.isDeleted ?? false) == false }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}

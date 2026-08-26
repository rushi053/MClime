import Foundation

// MARK: - SearchService
//
// Wraps `/api/search/*`. Three endpoints:
//
//   • `POST /api/search`            — submit a question, get an answer
//   • `GET  /api/search/{id}`       — replay a previous search log
//   • `POST /api/search/{id}/feedback` — thumbs up/down
//
// The answer endpoint can be slow (1–10s on staging), so callers
// should expose a loading affordance while it's in flight.

@MainActor
final class SearchService {
    static let shared = SearchService()

    private let client: APIClient

    init() {
        self.client = .shared
    }

    init(client: APIClient) {
        self.client = client
    }

    /// `POST /api/search`
    func ask(question: String) async throws -> SearchResponseDto {
        let body = SearchRequest(question: question)
        return try await client.send(
            Endpoint(
                .POST,
                "/api/search",
                body: body,
                // Search calls run an LLM round-trip server-side and the
                // first call after an idle period can be a cold start.
                // The 30s default is far too tight; give it generous
                // headroom so a slow-but-successful answer isn't turned
                // into a timeout error.
                timeout: 90
            )
        )
    }

    /// `GET /api/search/{id}` — fetch a previous search log. Throws
    /// `APIError.server(404, …)` if the id isn't recognized.
    func getSearch(id: String) async throws -> SearchResponseDto {
        try await client.send(
            Endpoint(.GET, "/api/search/\(id)")
        )
    }

    /// `POST /api/search/{id}/feedback`
    /// `rating`: 1 = thumbs up, -1 = thumbs down.
    func submitFeedback(
        searchLogId: String,
        rating: Int,
        comment: String? = nil
    ) async throws {
        let body = SearchFeedbackRequest(
            searchLogId: searchLogId,
            rating: rating,
            comment: comment
        )
        try await client.sendIgnoringResponse(
            Endpoint(.POST, "/api/search/\(searchLogId)/feedback", body: body)
        )
    }
}

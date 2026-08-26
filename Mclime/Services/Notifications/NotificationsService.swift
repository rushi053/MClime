import Foundation

// MARK: - NotificationsService
//
// Wraps `/api/notifications/*`. All endpoints are authenticated and
// scoped to the active user; no `X-Tenant-Id` is required.
//
//   • `list(type:startDate:endDate:)` — `GET /api/notifications`
//   • `unreadCount()`                 — `GET /api/notifications/unread-count`
//   • `markRead(id:)`                 — `POST /api/notifications/{id}/mark-read`
//   • `markAllRead()`                 — `POST /api/notifications/mark-all-read`

@MainActor
final class NotificationsService {
    static let shared = NotificationsService()

    private let client: APIClient

    init() {
        self.client = .shared
    }

    init(client: APIClient) {
        self.client = client
    }

    // MARK: - Read

    func list(
        type: String? = nil,
        startDate: Date? = nil,
        endDate: Date? = nil
    ) async throws -> [NotificationDto] {
        var query: [URLQueryItem] = []
        if let type, !type.isEmpty {
            query.append(URLQueryItem(name: "type", value: type))
        }
        if let startDate {
            query.append(URLQueryItem(name: "startDate", value: Self.iso8601.string(from: startDate)))
        }
        if let endDate {
            query.append(URLQueryItem(name: "endDate", value: Self.iso8601.string(from: endDate)))
        }
        return try await client.send(
            Endpoint(.GET, "/api/notifications", query: query)
        )
    }

    func unreadCount() async throws -> Int {
        let response: UnreadCountResponse = try await client.send(
            Endpoint(.GET, "/api/notifications/unread-count")
        )
        return response.unreadCount
    }

    // MARK: - Write

    func markRead(id: String) async throws {
        // Per API docs the route is `.../{id}/mark-read` (not `/read`);
        // the latter 404s.
        try await client.sendIgnoringResponse(
            Endpoint(.POST, "/api/notifications/\(id)/mark-read")
        )
    }

    func markAllRead() async throws {
        try await client.sendIgnoringResponse(
            Endpoint(.POST, "/api/notifications/mark-all-read")
        )
    }

    // MARK: - Internals

    private static let iso8601: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

import Foundation

// MARK: - ContactUsService
//
// Single endpoint: `POST /api/contact-us`. Used by the
// Feedback & Support screen to file feedback / inquiries.

@MainActor
final class ContactUsService {
    static let shared = ContactUsService()

    private let client: APIClient

    init() {
        self.client = .shared
    }

    init(client: APIClient) {
        self.client = client
    }

    /// Submits a Contact Us request. Returns the server's record so
    /// the UI can show the assigned `requestId` ("MCL-12345") in its
    /// success state.
    @discardableResult
    func submit(
        category: ContactUsCategory,
        subject: String,
        message: String
    ) async throws -> ContactUsResponse {
        let body = ContactUsRequest(
            category: category,
            subject: subject,
            message: message
        )
        return try await client.send(
            Endpoint(.POST, "/api/contact-us", body: body)
        )
    }
}

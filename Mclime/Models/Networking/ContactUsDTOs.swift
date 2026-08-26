import Foundation

// MARK: - ContactUsRequest
//
// `POST /api/contact-us` body. `category` is a string with a
// closed set per the API doc, modelled here as the
// `ContactUsCategory` enum so call sites can't typo it.

enum ContactUsCategory: String, Codable, Sendable, CaseIterable {
    case feedback
    case inquiry
}

struct ContactUsRequest: Encodable {
    let category: String
    let subject: String
    let message: String

    init(category: ContactUsCategory, subject: String, message: String) {
        self.category = category.rawValue
        self.subject = subject
        self.message = message
    }
}

// MARK: - ContactUsResponse

struct ContactUsResponse: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let requestId: String
    let category: String
    let subject: String
    let message: String
    let createdAt: Date?
}

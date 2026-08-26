import Foundation

// MARK: - CategoryDto
//
// Returned by `GET /api/categories`. Categories are tenant-wide and
// the doc shows them as a flat list with `isDeleted` exposed — we
// honor that flag at the service layer (filter deleted out before
// handing back to the UI) so call sites don't have to.

struct CategoryDto: Codable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let description: String?
    let createdAt: Date?
    let isDeleted: Bool?
}

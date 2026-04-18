import Foundation

// MARK: - User

struct User: Codable, Equatable {
    var email: String
    var apiKey: String
    var storageUsedBytes: Int64
    var storageLimitBytes: Int64

    var storageUsedFormatted: String { storageUsedBytes.formattedFileSize() }
    var storageLimitFormatted: String { storageLimitBytes.formattedFileSize() }
    var storageProgress: Double {
        guard storageLimitBytes > 0 else { return 0 }
        return Double(storageUsedBytes) / Double(storageLimitBytes)
    }

    // MARK: Placeholder

    static let placeholder = User(
        email: "user@example.com",
        apiKey: "mc-sk-dev-api-key-12345678901234567890",
        storageUsedBytes: 2_576_980_378,  // ~2.4 GB
        storageLimitBytes: 5_368_709_120  // 5 GB
    )
}

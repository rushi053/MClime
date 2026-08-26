import Foundation

// MARK: - User
//
// Represents the currently authenticated user, modelled on the
// backend's `UserProfileDto`. The fields here are exactly what the
// `/api/profile` endpoint hands back, so we can swap a fresh DTO into
// `AppState` whenever we re-fetch.
//
// `profilePictureUrl` is a pre-signed S3 URL that expires after ~15
// minutes; never persist it across launches.

struct User: Codable, Equatable, Sendable {
    var id: String
    var email: String
    var firstName: String
    var lastName: String
    var fullName: String
    var profilePictureUrl: String?

    /// Built from a fresh `UserProfileDto`. Falls back gracefully when
    /// the backend omits any of the optional name fields (some accounts
    /// created via invite may not have populated them yet).
    init(from dto: UserProfileDto) {
        self.id = dto.id
        self.email = dto.email
        self.firstName = dto.firstName ?? ""
        self.lastName = dto.lastName ?? ""
        self.fullName = dto.fullName?.isEmpty == false
            ? dto.fullName!
            : [dto.firstName, dto.lastName]
                .compactMap { $0 }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        self.profilePictureUrl = dto.profilePictureUrl
    }

    init(
        id: String,
        email: String,
        firstName: String,
        lastName: String,
        fullName: String,
        profilePictureUrl: String? = nil
    ) {
        self.id = id
        self.email = email
        self.firstName = firstName
        self.lastName = lastName
        self.fullName = fullName
        self.profilePictureUrl = profilePictureUrl
    }

    /// Best display name for "Hi, X" surfaces. Prefers first name;
    /// falls back to full name; finally to the email local-part so we
    /// never show an empty string.
    var displayFirstName: String {
        if !firstName.isEmpty { return firstName }
        if let firstWord = fullName.split(separator: " ").first {
            return String(firstWord)
        }
        return email.split(separator: "@").first.map(String.init) ?? email
    }

    // MARK: Placeholder
    //
    // Used by SwiftUI previews and as a default for `AppState.currentUser`
    // before the first `/api/profile` fetch returns. Never displayed
    // to a real signed-in user — `AppState` overwrites it on the
    // bootstrap path before the main shell appears.

    /// Neutral pre-hydration value. Intentionally empty (no fake
    /// "user@example.com") so nothing fabricated is ever shown — the
    /// UI falls back to a generic label until the real profile loads.
    static let placeholder = User(
        id: "00000000-0000-0000-0000-000000000000",
        email: "",
        firstName: "",
        lastName: "",
        fullName: "",
        profilePictureUrl: nil
    )
}

// MARK: - StorageUsage
//
// Storage quota / consumption for the current tenant. Hydrated from
// `GET /api/users/me/plan` in Phase 2. For Phase 1 we keep a
// `placeholder` value so the existing Drive storage card keeps
// rendering against in-memory mock numbers — no UI regression while
// the rest of the API gets wired up.

struct StorageUsage: Codable, Equatable, Sendable {
    var tenantId: String
    var tenantName: String
    var plan: String
    var quotaBytes: Int64
    var usedBytes: Int64
    var percentUsed: Double
    var usageUpdatedAt: Date?

    init(from dto: PlanDto) {
        self.tenantId = dto.tenantId
        self.tenantName = dto.tenantName
        self.plan = dto.plan
        self.quotaBytes = dto.quotaBytes
        self.usedBytes = dto.usedBytes
        self.percentUsed = dto.percentUsed
        self.usageUpdatedAt = dto.usageUpdatedAt
    }

    init(
        tenantId: String,
        tenantName: String,
        plan: String,
        quotaBytes: Int64,
        usedBytes: Int64,
        percentUsed: Double,
        usageUpdatedAt: Date? = nil
    ) {
        self.tenantId = tenantId
        self.tenantName = tenantName
        self.plan = plan
        self.quotaBytes = quotaBytes
        self.usedBytes = usedBytes
        self.percentUsed = percentUsed
        self.usageUpdatedAt = usageUpdatedAt
    }

    var usedFormatted: String { usedBytes.formattedFileSize() }
    var quotaFormatted: String { quotaBytes.formattedFileSize() }
    var progress: Double {
        guard quotaBytes > 0 else { return 0 }
        return min(1.0, max(0.0, Double(usedBytes) / Double(quotaBytes)))
    }

    /// `true` until the first successful `GET /api/users/me/plan`.
    /// Lets the UI distinguish "not loaded yet" from a genuine empty
    /// account so it can show a loading treatment instead of fabricated
    /// numbers.
    var isPlaceholder: Bool { usageUpdatedAt == nil && quotaBytes == 0 }

    /// Neutral pre-hydration value. All zeros so the storage card never
    /// shows a fabricated usage figure (previously ~48% / 2.4 GB) before
    /// the real plan loads. Replaced on the first plan fetch.
    static let placeholder = StorageUsage(
        tenantId: "00000000-0000-0000-0000-000000000000",
        tenantName: "Workspace",
        plan: "—",
        quotaBytes: 0,
        usedBytes: 0,
        percentUsed: 0,
        usageUpdatedAt: nil
    )
}

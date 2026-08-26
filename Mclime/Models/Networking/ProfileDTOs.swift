import Foundation

// MARK: - UserProfileDto
//
// Mirrors `UserProfileDto` from the API doc. `profilePictureUrl` is a
// pre-signed S3 URL valid for ~15 minutes; never persist it — fetch
// fresh on each profile load.

struct UserProfileDto: Codable, Sendable, Equatable {
    let id: String
    let email: String
    let fullName: String?
    let firstName: String?
    let lastName: String?
    let profilePictureUrl: String?
}

// MARK: - PlanDto
//
// Returned by `GET /api/users/me/plan`. Used to populate the storage
// card on the Drive screen and the Settings header (Phase 2+).

struct PlanDto: Codable, Sendable, Equatable {
    let tenantId: String
    let tenantName: String
    let plan: String
    let quotaBytes: Int64
    let usedBytes: Int64
    let percentUsed: Double
    let usageUpdatedAt: Date?
}

// MARK: - ChangePasswordRequest

struct ChangePasswordRequest: Encodable {
    let oldPassword: String
    let newPassword: String
}

// MARK: - ChangePasswordResponse

struct ChangePasswordResponse: Decodable, Sendable {
    let success: Bool
}

// MARK: - RefreshStorageResponse
//
// `POST /api/users/me/plan/refresh-storage` returns the same shape as
// `PlanDto` *except* the timestamp field is named `updatedAt` instead
// of `usageUpdatedAt`. We model it explicitly so the decoder doesn't
// have to guess, and provide `asPlan()` to converge back to `PlanDto`
// for the rest of the app.

struct RefreshStorageResponse: Codable, Sendable, Equatable {
    let tenantId: String
    let tenantName: String
    let plan: String
    let quotaBytes: Int64
    let usedBytes: Int64
    let percentUsed: Double
    let updatedAt: Date?

    func asPlan() -> PlanDto {
        PlanDto(
            tenantId: tenantId,
            tenantName: tenantName,
            plan: plan,
            quotaBytes: quotaBytes,
            usedBytes: usedBytes,
            percentUsed: percentUsed,
            usageUpdatedAt: updatedAt
        )
    }
}

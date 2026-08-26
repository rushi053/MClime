import Foundation
import UIKit

// MARK: - ProfileService
//
// Wraps `/api/profile/*` and the user-scoped `/api/users/me/plan*`
// endpoints.
//
//   • `getProfile()`        — read the authenticated user.
//   • `updateProfile(...)`  — multipart-form PUT (name + optional photo).
//   • `changePassword(...)` — old/new password swap.
//   • `getPlan()`           — storage plan + usage.
//   • `refreshStorage()`    — recompute usage server-side.

@MainActor
final class ProfileService {
    static let shared = ProfileService()

    /// API doc caps profile photos at 100 KB.
    static let profileImageMaxBytes: Int = 100 * 1024
    /// Largest dimension we'll keep in the resized image. Larger
    /// photos get scaled down before JPEG encoding so we don't try to
    /// compress a 12-megapixel original to 100 KB at 0.05 quality.
    static let profileImageMaxDimension: CGFloat = 1024

    private let client: APIClient

    init() {
        self.client = .shared
    }

    init(client: APIClient) {
        self.client = client
    }

    // MARK: - Read

    /// Fetches the authenticated user's profile. Throws `APIError.unauthorized`
    /// if the session is no longer valid.
    func getProfile() async throws -> UserProfileDto {
        try await client.send(
            Endpoint(.GET, "/api/profile")
        )
    }

    // MARK: - Update profile (multipart)

    /// `PUT /api/profile` — multipart form. The `profileImage` is
    /// optional; passing `nil` for both `profileImage` and
    /// `clearProfilePicture` keeps whatever picture the server had on
    /// file. Setting `clearProfilePicture = true` removes it. Setting
    /// both is treated as "replace" — server takes the image and
    /// ignores the clear flag.
    func updateProfile(
        firstName: String,
        lastName: String,
        profileImage: Data? = nil,
        profileImageMimeType: String = "image/jpeg",
        profileImageFileName: String = "profile.jpg",
        clearProfilePicture: Bool = false
    ) async throws {
        let builder = MultipartFormBuilder()
        var fields: [(String, String)] = [
            ("firstName", firstName),
            ("lastName", lastName)
        ]
        if clearProfilePicture {
            fields.append(("clearProfilePicture", "true"))
        }

        let body: Data
        if let imageData = profileImage {
            body = builder.buildBody(
                fileFieldName: "profileImage",
                fileData: imageData,
                fileName: profileImageFileName,
                mimeType: profileImageMimeType,
                textFields: fields
            )
        } else {
            body = builder.buildBody(textFields: fields)
        }

        try await client.sendIgnoringResponse(
            Endpoint(
                .PUT,
                "/api/profile",
                contentType: builder.contentType,
                rawBody: body
            )
        )
    }

    // MARK: - Change password

    /// `POST /api/profile/change-password`. Server returns
    /// `{ success: true }` on success; we expose the unwrapped boolean
    /// so call sites don't have to peel the wrapper.
    @discardableResult
    func changePassword(
        oldPassword: String,
        newPassword: String
    ) async throws -> Bool {
        let body = ChangePasswordRequest(
            oldPassword: oldPassword,
            newPassword: newPassword
        )
        let response: ChangePasswordResponse = try await client.send(
            Endpoint(.POST, "/api/profile/change-password", body: body)
        )
        return response.success
    }

    // MARK: - Delete account

    /// `DELETE /api/profile` — permanently deletes the authenticated
    /// user's account and associated data.
    ///
    /// ⚠️ Backend dependency: this endpoint is required by App Store
    /// Review Guideline 5.1.1(v) (apps that support account creation
    /// must let users delete their account from within the app). It is
    /// **not** yet listed in the API documentation dated 02/06/2026, so
    /// the backend team must expose it before submission. We use the
    /// conventional `DELETE /api/profile` path; adjust here if the
    /// backend settles on a different route (e.g. `/api/users/me`).
    func deleteAccount() async throws {
        try await client.sendIgnoringResponse(
            Endpoint(.DELETE, "/api/profile")
        )
    }

    // MARK: - Plan + storage

    /// `GET /api/users/me/plan` — returns the active tenant's storage
    /// plan + usage. The endpoint is `me`-scoped (derives the tenant
    /// from the bearer token), so it does *not* require an
    /// `X-Tenant-Id` header. We use this both to render the storage
    /// card and, on the Google sign-in path, to recover `tenantId`
    /// when the OAuth callback didn't include it.
    func getPlan() async throws -> PlanDto {
        try await client.send(
            Endpoint(.GET, "/api/users/me/plan")
        )
    }

    /// `POST /api/users/me/plan/refresh-storage` — asks the backend to
    /// recompute storage consumption (after a large delete, etc.).
    /// Returns the freshly recomputed plan in the same shape as
    /// `getPlan()` so the UI can swap state without an extra GET.
    func refreshStorage() async throws -> PlanDto {
        let response: RefreshStorageResponse = try await client.send(
            Endpoint(.POST, "/api/users/me/plan/refresh-storage")
        )
        return response.asPlan()
    }
}

// MARK: - Profile image preprocessing
//
// The API caps profile pictures at 100 KB. Phones routinely shoot
// 5–10 MB photos, so the client is responsible for resizing and
// re-encoding before sending. We expose the helper here so any UI
// (settings, onboarding) can reuse it.

enum ProfileImageProcessor {
    /// Best-effort resize + JPEG-encode of a `UIImage` so the result
    /// fits within `ProfileService.profileImageMaxBytes`. Throws if
    /// even the most aggressive compression can't get under the
    /// budget — at which point the caller should ask the user for a
    /// different photo.
    static func encode(_ image: UIImage) throws -> Data {
        let resized = resize(
            image,
            maxDimension: ProfileService.profileImageMaxDimension
        )

        // Walk down the quality ladder until the encoded size fits.
        // 0.85 is the typical photo-app quality; 0.5 is around the
        // "still acceptable" line; below that artefacts are visible.
        for quality in stride(from: 0.85, through: 0.3, by: -0.1) {
            if let data = resized.jpegData(compressionQuality: quality),
               data.count <= ProfileService.profileImageMaxBytes {
                return data
            }
        }

        // Last-ditch attempt at 0.2 quality. If that still doesn't
        // fit, the source image is enormous (huge canvas, lots of
        // detail) and we give up rather than ship an unreadable JPEG.
        if let data = resized.jpegData(compressionQuality: 0.2),
           data.count <= ProfileService.profileImageMaxBytes {
            return data
        }
        throw NSError(
            domain: "ProfileImageProcessor",
            code: -1,
            userInfo: [NSLocalizedDescriptionKey:
                "We couldn't compress this photo enough to upload. Try a smaller image."]
        )
    }

    /// Aspect-fit resize. No-op when the source is already within
    /// the max dimension.
    private static func resize(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension else { return image }

        let scale = maxDimension / longest
        let target = CGSize(width: size.width * scale, height: size.height * scale)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}

import Foundation

// MARK: - AuthResultDto
//
// Wire-level shape of a successful auth response. Mirrors `AuthResultDto`
// in the API doc, except `expiresAt` is decoded as `Date` for ergonomics
// at call sites. Decoding is configured on the `JSONDecoder` to use
// ISO 8601 with fractional seconds so any of the documented date
// formats parse without per-DTO custom code.

struct AuthResultDto: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let userId: String
    let role: String
    let tenantId: String
}

// MARK: - RegisterOutcome
//
// Registration has two possible shapes depending on the backend:
//   • Current prod: email verification is mandatory. The server
//     returns `{ "message": "..." }` and NO tokens — the user must
//     click the email link before they can sign in.
//   • Legacy / API-doc shape: a full `AuthResultDto` with tokens,
//     signing the user straight in.
// `register(...)` returns this so the UI can branch correctly instead
// of blindly expecting tokens (which caused a decode failure — and a
// confusing "email already exists" on retry — when none came back).

enum RegisterOutcome: Sendable {
    case authenticated(AuthResultDto)
    case verificationRequired(message: String)
}

// MARK: - LoginRequest

struct LoginRequest: Encodable {
    let email: String
    let password: String
}

// MARK: - RegisterRequest

struct RegisterRequest: Encodable {
    let firstName: String
    let lastName: String
    let email: String
    let password: String
    let tenantName: String
}

// MARK: - ForgotPasswordRequest

struct ForgotPasswordRequest: Encodable {
    let email: String
}

// MARK: - ResetPasswordRequest

struct ResetPasswordRequest: Encodable {
    let token: String
    let newPassword: String
}

// MARK: - SetPasswordRequest

struct SetPasswordRequest: Encodable {
    let token: String
    let password: String
}

// MARK: - ResendVerificationRequest

struct ResendVerificationRequest: Encodable {
    let email: String
}

// MARK: - MessageResponse
//
// Generic single-field `{ "message": "..." }` shape used by several
// auth endpoints (forgot-password, reset-password, resend, verify).

struct MessageResponse: Decodable, Sendable {
    let message: String
}

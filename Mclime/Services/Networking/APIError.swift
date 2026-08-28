import Foundation

// MARK: - APIError
//
// Unified error surface for everything the API layer can fail on. The
// goal is to give UI code one type to switch over (or pull a localized
// message off of) regardless of whether the failure originated in
// transport, decoding, or a structured server response.
//
// The `serverMessage(_:)` case carries the body we got back, so the
// auth screens can surface "Invalid email or password" verbatim from
// the backend instead of a generic "Something went wrong".

enum APIError: LocalizedError, Sendable {
    /// Device is offline / DNS failed / TLS error / etc.
    case transport(URLError)
    /// Server returned a non-2xx status with a structured error body.
    case server(status: Int, message: String, errorType: String?, traceId: String?)
    /// Server returned a non-2xx status without a structured body.
    case unexpectedStatus(Int)
    /// Response body could not be decoded into the expected DTO.
    case decoding(DecodingError)
    /// `URLRequest` could not be built (invalid path, etc.). Programming bug.
    case invalidRequest(String)
    /// 401 surfaced after a refresh attempt also failed — caller should
    /// drop tokens and route the user back to the auth flow.
    case unauthorized
    /// Caller has no auth tokens (or no `tenantId`) but tried to call a
    /// protected endpoint. Usually a coding error, surfaced for safety.
    case missingAuth
    /// User explicitly aborted an interactive flow (closed the OAuth
    /// sheet, hit Cancel on the consent screen, etc.). Distinct from
    /// `transport(.cancelled)` — UI should typically swallow this
    /// silently rather than surface an error banner.
    case userCancelled

    var errorDescription: String? {
        switch self {
        case .transport(let urlError):
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "You're offline. Check your connection and try again."
            case .timedOut:
                return "The request timed out. Please try again."
            case .cancelled:
                return "Request was cancelled."
            default:
                return urlError.localizedDescription
            }
        case .server(_, let message, _, _):
            return message
        case .unexpectedStatus(let code):
            return "The server returned an unexpected response (code \(code))."
        case .decoding:
            return "We couldn't read the response from the server."
        case .invalidRequest(let detail):
            return "Couldn't build the request: \(detail)"
        case .unauthorized:
            return "Your session has expired. Please sign in again."
        case .missingAuth:
            return "You need to sign in to do that."
        case .userCancelled:
            return "Sign-in was cancelled."
        }
    }

    /// Builds an `APIError` from a non-2xx HTTP response. Understands
    /// our documented error DTO, ASP.NET `ProblemDetails` (`title` /
    /// `detail` / `errors` as a dictionary), a bare JSON string, and
    /// a short plain-text body. Used by both `APIClient` and the
    /// background upload session so a 400 never collapses to the
    /// generic "unexpected response" copy when the server said why.
    static func fromHTTPFailure(status: Int, data: Data) -> APIError {
        if let body = try? JSONDecoder().decode(ServerErrorBody.self, from: data),
           let message = body.bestMessage {
            return .server(
                status: body.status ?? status,
                message: message,
                errorType: body.bestErrorType,
                traceId: body.traceId
            )
        }
        if let text = try? JSONDecoder().decode(String.self, from: data) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return .server(status: status, message: trimmed, errorType: nil, traceId: nil)
            }
        }
        if let text = String(data: data, encoding: .utf8) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !trimmed.hasPrefix("<"), trimmed.count <= 300 {
                return .server(status: status, message: trimmed, errorType: nil, traceId: nil)
            }
        }
        return .unexpectedStatus(status)
    }

    /// The HTTP status code, if the failure originated server-side.
    /// Useful when callers want to differentiate (e.g. 404 vs 403).
    var statusCode: Int? {
        switch self {
        case .server(let status, _, _, _): return status
        case .unexpectedStatus(let status): return status
        case .unauthorized: return 401
        default: return nil
        }
    }

    /// `true` when the error represents a cancelled request — either
    /// from `URLSession.data(for:)` being cancelled (e.g. SwiftUI tore
    /// down the `.refreshable` task while it was in flight, the user
    /// scrolled away, the view disappeared) or from a user-initiated
    /// abort. Cancellation isn't a real error and shouldn't be shown
    /// to the user as a failure toast — call sites use this flag to
    /// silently skip surfacing it.
    var isCancellation: Bool {
        switch self {
        case .transport(let urlError):
            return urlError.code == .cancelled
        case .userCancelled:
            return true
        default:
            return false
        }
    }
}

// MARK: - Cancellation detection (any error)
//
// Free function so call sites can detect both `APIError`-wrapped
// cancellations and Swift Concurrency's `CancellationError` without
// having to write the same two-case switch everywhere.

func isCancellationError(_ error: Error) -> Bool {
    if let api = error as? APIError, api.isCancellation { return true }
    if error is CancellationError { return true }
    if let urlError = error as? URLError, urlError.code == .cancelled { return true }
    return false
}

// MARK: - AuthErrorContext
//
// Caller-supplied hint for `APIError.userMessage(in:)`. The mapping is
// the same for most cases — server-supplied messages always win — but
// some HTTP status codes need different friendly text depending on
// what the user was trying to do (a `401` during sign-in means
// "wrong password", a `401` during change-password means "your
// session expired", etc.).

enum AuthErrorContext {
    case signIn
    case signUp
    case forgotPassword
    case resetPassword
    case changePassword
}

extension APIError {
    /// User-facing message tailored to an auth flow. The rules:
    ///
    ///   1. If the server delivered a structured message, surface it
    ///      verbatim — backend copy is the source of truth (and is
    ///      typically already localized).
    ///   2. Otherwise, map well-known status codes to curated strings
    ///      so the user never sees raw HTTP numbers.
    ///   3. Fall back to `errorDescription` for everything else.
    func userMessage(in context: AuthErrorContext) -> String {
        switch self {
        case .server(let status, let message, _, _):
            // Trust the server's message when it gave us one. Some
            // endpoints emit a generic "Bad Request" though — fall
            // through to the curated copy below for those.
            let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty,
               trimmed.lowercased() != "bad request",
               trimmed.lowercased() != "unauthorized",
               trimmed.lowercased() != "internal server error" {
                return trimmed
            }
            return Self.curated(status: status, context: context)

        case .unexpectedStatus(let status):
            return Self.curated(status: status, context: context)

        case .transport(let urlError):
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost:
                return "You're offline. Check your connection and try again."
            case .timedOut:
                return "The request timed out. Please try again."
            case .cancelled:
                return "Request was cancelled."
            default:
                return urlError.localizedDescription
            }

        case .unauthorized:
            return context == .signIn
                ? "Invalid email or password. Please try again."
                : "Your session has expired. Please sign in again."

        case .missingAuth:
            return "You need to sign in to do that."

        case .userCancelled:
            return "Sign-in was cancelled."

        case .decoding:
            return "We couldn't read the response from the server. Please try again."

        case .invalidRequest:
            return errorDescription ?? "Something went wrong. Please try again."
        }
    }

    /// Curated copy for HTTP status codes when the server didn't give
    /// us a useful message. Kept private so the only public surface
    /// stays `userMessage(in:)`.
    private static func curated(status: Int, context: AuthErrorContext) -> String {
        switch (context, status) {
        case (.signIn, 400), (.signIn, 401), (.signIn, 403):
            return "Invalid email or password. Please try again."
        case (.signIn, 404):
            return "We couldn't find an account with that email."
        case (.signUp, 400):
            return "Some of the details look invalid. Double-check and try again."
        case (.signUp, 409):
            return "An account with this email already exists. Try signing in instead."
        case (.signUp, 422):
            return "We couldn't create your account with those details. Please review and try again."
        case (.changePassword, 400), (.changePassword, 401):
            return "Your current password doesn't look right. Please try again."
        case (.resetPassword, 400), (.resetPassword, 410):
            return "This reset link is invalid or has already been used. Request a new one."
        case (.forgotPassword, 400):
            return "That email doesn't look right. Double-check and try again."
        case (_, 429):
            return "Too many attempts. Please wait a moment and try again."
        case (_, 500..<600):
            return "We're having trouble reaching our servers. Please try again in a moment."
        default:
            return "Something went wrong (code \(status)). Please try again."
        }
    }
}

// MARK: - ServerErrorBody
//
// Mirrors the structured error body documented under "Error Handling".
// The server can also return an `OperationResultDto` style payload on
// some endpoints (`{ success, message, errorCode, errors }`); both
// shapes are handled by this single type via optional fields.

struct ServerErrorBody: Decodable {
    let status: Int?
    let message: String?
    let title: String?
    let traceId: String?
    let errorType: String?

    /// Some endpoints (folder delete, etc.) return `{ success, message,
    /// errorCode }`. We accept either shape so the client doesn't have
    /// to care which one came back.
    let success: Bool?
    let errorCode: String?
    let errors: [String]?

    enum CodingKeys: String, CodingKey {
        case status, message, title, detail, traceId, errorType
        case type, success, errorCode, errors, error
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = try c.decodeIfPresent(Int.self, forKey: .status)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        traceId = try c.decodeIfPresent(String.self, forKey: .traceId)
        success = try c.decodeIfPresent(Bool.self, forKey: .success)
        errorCode = try c.decodeIfPresent(String.self, forKey: .errorCode)
        errors = Self.decodeErrors(from: c)

        // Decode each optional string first, then pick a message.
        // Don't chain `try` through `??` — that operator is throwing
        // when either side can throw, and Swift requires an outer `try`.
        let decodedMessage = try c.decodeIfPresent(String.self, forKey: .message)
        let decodedDetail = try c.decodeIfPresent(String.self, forKey: .detail)
        let decodedError = try? c.decode(String.self, forKey: .error)
        message = [decodedMessage, decodedDetail, decodedError]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }

        let decodedErrorType = try c.decodeIfPresent(String.self, forKey: .errorType)
        let decodedTypeURI = try c.decodeIfPresent(String.self, forKey: .type)
        errorType = decodedErrorType ?? errorCode ?? decodedTypeURI
    }

    /// ASP.NET `ValidationProblemDetails.errors` is `[String: [String]]`.
    /// Our own DTO uses `[String]`. Accept both (and `[String: String]`)
    /// so a 400 never fails the whole decode and fall through to
    /// `unexpectedStatus`.
    private static func decodeErrors(from c: KeyedDecodingContainer<CodingKeys>) -> [String]? {
        if let list = try? c.decode([String].self, forKey: .errors) {
            return list
        }
        if let dict = try? c.decode([String: [String]].self, forKey: .errors) {
            let flattened = dict.values.flatMap { $0 }.filter { !$0.isEmpty }
            return flattened.isEmpty ? nil : flattened
        }
        if let dict = try? c.decode([String: String].self, forKey: .errors) {
            let values = dict.values.filter { !$0.isEmpty }
            return values.isEmpty ? nil : Array(values)
        }
        return nil
    }

    var bestMessage: String? {
        let generic: Set<String> = [
            "one or more validation errors occurred.",
            "bad request",
            "an error occurred while processing your request."
        ]
        if let errors, let first = errors.first(where: { !$0.isEmpty }) {
            return errors.count == 1 ? first : errors.joined(separator: " ")
        }
        if let message, !message.isEmpty, !generic.contains(message.lowercased()) {
            return message
        }
        if let title, !title.isEmpty, !generic.contains(title.lowercased()) {
            return title
        }
        if let message, !message.isEmpty { return message }
        return nil
    }

    var bestErrorType: String? {
        errorType ?? errorCode
    }
}

import Foundation
import AuthenticationServices
import UIKit

// MARK: - OAuthService
//
// Wraps `ASWebAuthenticationSession` for the backend-relay Google login
// flow. The session opens
//
//     {baseURL}/auth/google/login?platform=ios
//
// in a Safari-controlled web view; the backend completes the OAuth
// handshake with Google, mints our `accessToken` / `refreshToken`, and
// redirects to a `com.mclime.app://…` URL that the system delivers back
// to this service.
//
// Defensive parsing (this is the empirical-run scaffold):
//
//   • Tokens are pulled from BOTH the fragment AND the query string —
//     OAuth implicit flows put them in the fragment, but query-string
//     redirects are common in custom backends.
//   • Field names try `snake_case` first, then `camelCase`. The doc
//     hasn't pinned a casing yet, so we accept either.
//   • `expires_at` is parsed as ISO 8601 (with fractional seconds),
//     Unix epoch seconds, or Unix epoch milliseconds; `expires_in`
//     (seconds-from-now) is also accepted.
//   • Missing optional fields (`user_id`, `role`, `tenant_id`) fall
//     back to safe defaults so the rest of the app boots — `tenantId`
//     is the only one that matters for protected calls, and we'll fill
//     it from `/api/profile` immediately after sign-in if it wasn't
//     in the redirect.
//
// Once we observe a real callback URL on simulator (logged at INFO
// level below as `[OAuth] Callback URL: …`), we'll know exactly what
// shape the backend uses and can tighten the parser accordingly.

@MainActor
final class OAuthService: NSObject {
    static let shared = OAuthService()

    // Held strongly while a session is in flight so ARC doesn't free
    // it before the callback fires. Reset to `nil` in the completion
    // handler.
    private var liveSession: ASWebAuthenticationSession?

    // MARK: - Public entry point

    /// Starts the Google sign-in flow. Returns a populated
    /// `AuthResultDto` on success; throws `APIError.userCancelled` if
    /// the user dismisses the sheet, or `APIError.server` /
    /// `APIError.invalidRequest` for protocol-level failures.
    func signInWithGoogle() async throws -> AuthResultDto {
        // Build the start URL: `{baseURL}/api/auth/google/login?platform=ios`.
        // `APIConfig.baseURL` is the canonical host root (no trailing
        // `/api`), so we add the full `/api/...` path here.
        guard var components = URLComponents(
            url: APIConfig.baseURL.appendingPathComponent("api/auth/google/login"),
            resolvingAgainstBaseURL: false
        ) else {
            throw APIError.invalidRequest("Could not build Google sign-in URL.")
        }
        components.queryItems = [URLQueryItem(name: "platform", value: "ios")]
        guard let startURL = components.url else {
            throw APIError.invalidRequest("Could not build Google sign-in URL.")
        }

        let callbackURL = try await presentSession(startURL: startURL,
                                                   callbackScheme: OAuthService.callbackURLScheme)

        // Print the entire received URL so the empirical run reveals
        // the exact callback shape. We mask the token values in the
        // public log so the console isn't littered with credentials,
        // but include the full structure (keys + length).
        OAuthService.logCallback(callbackURL)

        return try OAuthService.parseCallback(callbackURL)
    }

    // MARK: - Constants

    /// Scheme we ask `ASWebAuthenticationSession` to listen for. Set to
    /// the bundle id, which is what the backend message confirmed they
    /// would target. If the empirical run shows a different scheme,
    /// flip this constant — `Info.plist` already registers both
    /// `com.mclime.app` and `mclime` so iOS will accept either.
    static let callbackURLScheme = "com.mclime.app"

    // MARK: - Session presentation

    private func presentSession(startURL: URL, callbackScheme: String) async throws -> URL {
        // ASWebAuthenticationSession's completion handler is called
        // exactly once, on the main queue. Bridge it into async/await
        // via a continuation; the `liveSession` field keeps the session
        // alive for its duration.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<URL, Error>) in
            let session = ASWebAuthenticationSession(
                url: startURL,
                callbackURLScheme: callbackScheme
            ) { [weak self] callbackURL, error in
                // Completion is on the main thread per ASWebAuth docs;
                // hop to MainActor explicitly to satisfy strict
                // concurrency checks regardless.
                Task { @MainActor [weak self] in
                    self?.liveSession = nil
                    if let error {
                        continuation.resume(throwing: OAuthService.mapAuthError(error))
                        return
                    }
                    guard let callbackURL else {
                        continuation.resume(throwing: APIError.invalidRequest(
                            "Google sign-in finished without a callback URL."))
                        return
                    }
                    continuation.resume(returning: callbackURL)
                }
            }

            // Sharing cookies with Safari (ephemeral = false) gives a
            // one-tap experience for users already signed in to Google
            // in their primary browser. The CSRF cookie the backend
            // sets is per-ASWebAuth-session anyway, so this only
            // affects the Google side.
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = self

            self.liveSession = session
            if !session.start() {
                self.liveSession = nil
                continuation.resume(throwing: APIError.invalidRequest(
                    "iOS refused to start the Google sign-in session."))
            }
        }
    }

    // MARK: - Error mapping

    /// Translates `ASWebAuthenticationSessionError` into our `APIError`
    /// surface so the rest of the auth code only deals with one type.
    private static func mapAuthError(_ error: Error) -> APIError {
        if let asError = error as? ASWebAuthenticationSessionError {
            switch asError.code {
            case .canceledLogin:
                return .userCancelled
            case .presentationContextNotProvided,
                 .presentationContextInvalid:
                return .invalidRequest("Couldn't present the Google sign-in screen.")
            @unknown default:
                return .invalidRequest(asError.localizedDescription)
            }
        }
        if let urlError = error as? URLError {
            return .transport(urlError)
        }
        return .invalidRequest(error.localizedDescription)
    }

    // MARK: - Callback parsing

    /// Extracts the token bundle from a redirect URL. Tries fragment
    /// first (OAuth implicit flow), falls back to the query string,
    /// then to JWT claims for any optional field still missing. Both
    /// `snake_case` and `camelCase` parameter names are accepted.
    static func parseCallback(_ url: URL) throws -> AuthResultDto {
        let params = collectParameters(from: url)

        // OAuth-style failure: `?error=access_denied&error_description=…`
        if let errorCode = params["error"] {
            let description = params["error_description"]
                ?? params["errorDescription"]
                ?? "Google sign-in failed (\(errorCode))."
            // Surface as a structured server error so existing UI
            // displays the message verbatim. `error_description` is
            // typically URL-decoded already by URLComponents, but
            // backends sometimes double-encode — collapse `+` to space
            // for friendlier copy.
            let pretty = description.replacingOccurrences(of: "+", with: " ")
            throw APIError.server(
                status: 400,
                message: pretty,
                errorType: errorCode,
                traceId: nil
            )
        }

        let access = firstNonEmpty(params, keys: ["access_token", "accessToken", "token"])
        let refresh = firstNonEmpty(params, keys: ["refresh_token", "refreshToken"])

        guard let access, !access.isEmpty else {
            throw APIError.invalidRequest("Google sign-in callback was missing an access token.")
        }
        guard let refresh, !refresh.isEmpty else {
            throw APIError.invalidRequest("Google sign-in callback was missing a refresh token.")
        }

        // Empirical observation from the staging redirect: the URL
        // includes `access_token`, `refresh_token`, `expires_at`, and
        // `user_id` — but `role` and `tenant_id` are not surfaced
        // separately. Both are standard claims inside the JWT itself
        // (the backend is .NET, so it likely uses Microsoft's claim
        // schema URIs), so we fall back to decoding them out of the
        // access token.
        let (userId, userIdSource) = extract(
            urlKeys: ["user_id", "userId", "id", "uid"],
            jwtKeys: ["sub", "user_id", "userId", "uid", "nameid",
                      "http://schemas.xmlsoap.org/ws/2005/05/identity/claims/nameidentifier"],
            params: params,
            token: access
        )
        let (role, roleSource) = extract(
            urlKeys: ["role", "roles"],
            jwtKeys: ["role", "roles",
                      "http://schemas.microsoft.com/ws/2008/06/identity/claims/role"],
            params: params,
            token: access
        )
        let (tenantId, tenantSource) = extract(
            urlKeys: ["tenant_id", "tenantId"],
            jwtKeys: ["tenant_id", "tenantId", "tid"],
            params: params,
            token: access
        )

        let expiresAt = parseExpiresAt(
            absolute: firstNonEmpty(params, keys: ["expires_at", "expiresAt"]),
            relativeSeconds: firstNonEmpty(params, keys: ["expires_in", "expiresIn"]),
            jwtFallback: JWTPayload.expiration(access)
        )

        // One more diagnostic line so the empirical run shows where
        // each field actually came from. Helps the next person figure
        // out at a glance whether tenant_id is reaching them via the
        // URL, the JWT, or not at all.
        APILog.note("[OAuth] Resolved fields: userId=\(userIdSource), role=\(roleSource), tenantId=\(tenantSource)")

        return AuthResultDto(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: expiresAt,
            userId: userId,
            role: role,
            tenantId: tenantId
        )
    }

    /// Looks up a value in the URL params first, then in the JWT
    /// payload, and finally returns the empty string. Returns the
    /// resolved string alongside a tag describing where it came from
    /// (`url` / `jwt` / `missing`) so we can log it.
    private static func extract(
        urlKeys: [String],
        jwtKeys: [String],
        params: [String: String],
        token: String
    ) -> (value: String, source: String) {
        if let v = firstNonEmpty(params, keys: urlKeys) {
            return (v, "url")
        }
        if let v = JWTPayload.string(token, anyOf: jwtKeys) {
            return (v, "jwt")
        }
        return ("", "missing")
    }

    /// Merges fragment-derived params and query-derived params into one
    /// dictionary. Fragment wins on key collisions because it's the
    /// OAuth-canonical location for token responses.
    private static func collectParameters(from url: URL) -> [String: String] {
        var combined: [String: String] = [:]

        // Query string.
        if let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = comps.queryItems {
            for item in items {
                if let value = item.value, !value.isEmpty {
                    combined[item.name] = value
                }
            }
        }

        // Fragment ("#a=b&c=d"). URLComponents gives us the raw string;
        // parse it the same way as a query.
        if let fragment = URLComponents(url: url, resolvingAgainstBaseURL: false)?.fragment,
           !fragment.isEmpty {
            // Reuse URLComponents by stuffing the fragment into a fake
            // query — it's the cleanest way to inherit percent-decoding.
            var fakeComps = URLComponents()
            fakeComps.query = fragment
            for item in fakeComps.queryItems ?? [] {
                if let value = item.value, !value.isEmpty {
                    combined[item.name] = value
                }
            }
        }

        return combined
    }

    private static func firstNonEmpty(_ params: [String: String], keys: [String]) -> String? {
        for key in keys {
            if let value = params[key], !value.isEmpty {
                return value
            }
        }
        return nil
    }

    /// Resolves the access-token expiry, tried in order:
    ///
    ///   1. `expires_at` — absolute ISO 8601 (delegated to
    ///      `ISO8601Tolerant.parse` so 7-digit `.NET` fractional
    ///      seconds parse correctly), or a Unix epoch number.
    ///   2. `expires_in` — seconds-from-now.
    ///   3. JWT `exp` claim from the access token itself.
    ///   4. A 15-minute fallback so we never persist `Date.distantPast`.
    private static func parseExpiresAt(
        absolute: String?,
        relativeSeconds: String?,
        jwtFallback: Date?
    ) -> Date {
        if let absolute = absolute {
            if let date = ISO8601Tolerant.parse(absolute) {
                return date
            }
            // Unix seconds or milliseconds — auto-detect by magnitude.
            if let number = Double(absolute) {
                return number > 1_000_000_000_000
                    ? Date(timeIntervalSince1970: number / 1000)
                    : Date(timeIntervalSince1970: number)
            }
        }
        if let relativeSeconds, let seconds = TimeInterval(relativeSeconds) {
            return Date().addingTimeInterval(seconds)
        }
        if let jwtFallback {
            return jwtFallback
        }
        return Date().addingTimeInterval(15 * 60)
    }

    // MARK: - Logging

    private static func logCallback(_ url: URL) {
        // Strip values for known-sensitive keys so the log shows the
        // shape ("which keys came back, where") without printing the
        // raw bearer tokens to the device console.
        let sensitiveKeys: Set<String> = [
            "access_token", "accessToken", "token",
            "refresh_token", "refreshToken"
        ]
        let params = collectParameters(from: url)
        let summary = params
            .map { key, value in
                if sensitiveKeys.contains(key) {
                    return "\(key)=<\(value.count) chars>"
                }
                return "\(key)=\(value)"
            }
            .sorted()
            .joined(separator: ", ")
        let scheme = url.scheme ?? "(no scheme)"
        let host = url.host ?? "(no host)"
        let path = url.path
        let location = url.fragment != nil ? "fragment" : "query"

        APILog.note("[OAuth] Callback received  scheme=\(scheme)  host=\(host)  path=\(path)  via=\(location)")
        APILog.note("[OAuth] Params: \(summary)")
    }
}

// MARK: - Presentation context

extension OAuthService: ASWebAuthenticationPresentationContextProviding {
    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        // Pull the active foreground window so the auth sheet anchors
        // to the right scene when the app supports multiple windows.
        // Falls back to a fresh `UIWindow()` if nothing is foreground —
        // ASWebAuth tolerates that and just uses the default scene.
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
            let foreground = scenes.first { $0.activationState == .foregroundActive }
                ?? scenes.first
            let window = foreground?.windows.first { $0.isKeyWindow }
                ?? foreground?.windows.first
            return window ?? ASPresentationAnchor()
        }
    }
}

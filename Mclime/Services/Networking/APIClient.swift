import Foundation

// MARK: - APIClient
//
// Single networking entrypoint for the entire app. Responsibilities:
//
//   1. Build a `URLRequest` from an `Endpoint` (path resolution, query
//      string, JSON body encoding, headers).
//   2. Attach `Authorization: Bearer <accessToken>` when required, and
//      `X-Tenant-Id: <tenantId>` for tenant-scoped endpoints.
//   3. Send the request, then decode either a typed response or a
//      structured server error body. Empty 2xx bodies are accepted via
//      the `EmptyResponse` marker type.
//   4. On `401`, attempt a single refresh-and-retry. If refresh itself
//      fails with `401`, the user is signed out and the original error
//      is propagated as `.unauthorized`.
//
// Marked `@MainActor` to inherit the project's default actor isolation.
// URLSession does its own off-main I/O between awaits, so this doesn't
// block the main thread for the duration of a request — only for the
// (very fast) request build / decode steps.

@MainActor
final class APIClient {
    static let shared = APIClient()

    private let session: URLSession
    private let baseURL: URL
    private let auth: AuthSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let refreshCoordinator: RefreshCoordinator

    /// Default initializer wires the shared `URLSession`, the
    /// build-config base URL, and the singleton `AuthSession`. The
    /// shared `APIClient` instance uses this; tests construct their
    /// own client via `init(session:baseURL:auth:)` below.
    init() {
        self.session = .shared
        self.baseURL = APIConfig.baseURL
        self.auth = .shared

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601WithFractional
        self.decoder = dec

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601WithFractional
        self.encoder = enc

        self.refreshCoordinator = RefreshCoordinator()
    }

    /// Test-friendly initializer. Production code should use the
    /// parameterless `init()` (which the `shared` singleton uses).
    init(session: URLSession, baseURL: URL, auth: AuthSession) {
        self.session = session
        self.baseURL = baseURL
        self.auth = auth

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601WithFractional
        self.decoder = dec

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601WithFractional
        self.encoder = enc

        self.refreshCoordinator = RefreshCoordinator()
    }

    // MARK: - Public API

    /// Send a request and decode the response into `T`. Pass
    /// `EmptyResponse.self` for endpoints that return an empty body.
    func send<T: Decodable>(_ endpoint: Endpoint, as type: T.Type = T.self) async throws -> T {
        let data = try await sendRaw(endpoint)
        return try decode(data, as: T.self)
    }

    /// Convenience for `send(_:as:)` when the caller doesn't care about
    /// the response body.
    func sendIgnoringResponse(_ endpoint: Endpoint) async throws {
        _ = try await send(endpoint, as: EmptyResponse.self)
    }

    /// Sends a request and returns the raw response `Data`. Useful for
    /// callers that want to inspect the JSON shape directly (e.g. the
    /// Google sign-in tenant recovery path, which has to look for
    /// fields our typed DTOs intentionally don't model).
    func sendRaw(_ endpoint: Endpoint) async throws -> Data {
        let request = try buildRequest(endpoint, accessToken: auth.tokens?.accessToken)
        return try await performRaw(request: request, originalEndpoint: endpoint, hasRetried: false)
    }

    // MARK: - Core perform + 401 retry

    private func performRaw(
        request: URLRequest,
        originalEndpoint: Endpoint,
        hasRetried: Bool
    ) async throws -> Data {
        let urlString = request.url?.absoluteString ?? "<no-url>"
        let method = request.httpMethod ?? "GET"
        let started = Date()
        APILog.request(method: method, url: urlString, retried: hasRetried)

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch let urlError as URLError {
            APILog.transportError(method: method, url: urlString, error: urlError)
            throw APIError.transport(urlError)
        }

        let elapsedMs = Int(Date().timeIntervalSince(started) * 1000)

        guard let http = response as? HTTPURLResponse else {
            APILog.unexpectedResponseObject(method: method, url: urlString)
            throw APIError.unexpectedStatus(-1)
        }

        APILog.response(
            method: method,
            url: urlString,
            status: http.statusCode,
            elapsedMs: elapsedMs,
            byteCount: data.count
        )

        // Happy path — 2xx with a (possibly empty) body. Caller is
        // responsible for any further parsing.
        if (200..<300).contains(http.statusCode) {
            return data
        }

        // Single-shot refresh-and-retry on 401, only for endpoints
        // that required auth in the first place. `hasRetried` guard
        // prevents infinite loops if the refreshed token also bounces.
        if http.statusCode == 401, originalEndpoint.requiresAuth, !hasRetried {
            APILog.note("401 received — attempting token refresh and retry.")
            let refreshed = await refreshIfPossible()
            if refreshed {
                let retryRequest = try buildRequest(
                    originalEndpoint,
                    accessToken: auth.tokens?.accessToken
                )
                return try await performRaw(
                    request: retryRequest,
                    originalEndpoint: originalEndpoint,
                    hasRetried: true
                )
            }
            // Refresh failed — drop the user.
            APILog.note("Token refresh failed; clearing session.")
            auth.clear()
            throw APIError.unauthorized
        }

        // Non-2xx with a body. Try to parse as a structured server
        // error and surface its message; fall back to a generic
        // "unexpected status" if the body isn't recognizable.
        if let body = try? decoder.decode(ServerErrorBody.self, from: data),
           let message = body.bestMessage {
            APILog.serverError(
                method: method,
                url: urlString,
                status: http.statusCode,
                message: message,
                errorType: body.bestErrorType,
                traceId: body.traceId
            )
            throw APIError.server(
                status: body.status ?? http.statusCode,
                message: message,
                errorType: body.bestErrorType,
                traceId: body.traceId
            )
        }
        // No structured body — log whatever we got so the user can
        // see WHY it was a 4xx/5xx, even if just an HTML page.
        APILog.unstructuredError(
            method: method,
            url: urlString,
            status: http.statusCode,
            data: data
        )
        throw APIError.unexpectedStatus(http.statusCode)
    }

    // MARK: - Request builder

    private func buildRequest(_ endpoint: Endpoint, accessToken: String?) throws -> URLRequest {
        // `URL.appending(path:)` would re-encode reserved characters and
        // is overkill for our well-formed paths. A plain string concat
        // (with the leading slash normalized) is simpler and safer.
        var path = endpoint.path
        if !path.hasPrefix("/") { path = "/" + path }

        guard var components = URLComponents(
            url: baseURL.appendingPathComponent(path),
            resolvingAgainstBaseURL: false
        ) else {
            throw APIError.invalidRequest("Couldn't resolve URL for \(endpoint.path)")
        }
        if !endpoint.query.isEmpty {
            components.queryItems = endpoint.query
        }
        guard let url = components.url else {
            throw APIError.invalidRequest("Couldn't build URL for \(endpoint.path)")
        }

        var request = URLRequest(url: url)
        request.httpMethod = endpoint.method.rawValue
        request.timeoutInterval = endpoint.timeout ?? APIConfig.requestTimeout

        // Body encoding ----------------------------------------------------
        if let raw = endpoint.rawBody {
            request.httpBody = raw
            if let contentType = endpoint.contentType {
                request.setValue(contentType, forHTTPHeaderField: "Content-Type")
            }
        } else if let body = endpoint.body {
            if endpoint.bodyIsRawString {
                // Endpoints like `POST /api/auth/refresh` accept a plain
                // JSON-encoded string, not an object. We still want to
                // encode through `JSONEncoder` so quoting / escaping is
                // handled identically to every other call.
                request.httpBody = try encoder.encode(body)
            } else {
                request.httpBody = try encoder.encode(body)
            }
            request.setValue(
                endpoint.contentType ?? "application/json",
                forHTTPHeaderField: "Content-Type"
            )
        } else if let contentType = endpoint.contentType {
            request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        }

        request.setValue("application/json", forHTTPHeaderField: "Accept")

        // Auth + tenant ---------------------------------------------------
        if endpoint.requiresAuth {
            guard let token = accessToken, !token.isEmpty else {
                throw APIError.missingAuth
            }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if endpoint.requiresTenant {
            guard let tenant = auth.tokens?.tenantId, !tenant.isEmpty else {
                throw APIError.missingAuth
            }
            request.setValue(tenant, forHTTPHeaderField: "X-Tenant-Id")
        }

        return request
    }

    // MARK: - Decoding

    private func decode<T: Decodable>(_ data: Data, as type: T.Type) throws -> T {
        // Empty body short-circuit. Many `200 OK` responses on
        // documents/star, /trash, /restore, etc. return nothing.
        if T.self == EmptyResponse.self {
            return EmptyResponse() as! T
        }
        if data.isEmpty, let empty = EmptyResponse() as? T {
            return empty
        }
        do {
            return try decoder.decode(T.self, from: data)
        } catch let decodingError as DecodingError {
            APILog.decodeFailure(
                type: String(describing: T.self),
                error: decodingError,
                data: data
            )
            throw APIError.decoding(decodingError)
        } catch {
            throw APIError.invalidRequest("Unexpected decoding error: \(error)")
        }
    }

    // MARK: - Token refresh

    /// Attempts to refresh tokens using whatever refresh token is
    /// currently in `AuthSession`. Returns `true` if the session now
    /// holds a usable access token.
    ///
    /// Concurrent callers (multiple in-flight 401s) coalesce onto a
    /// single underlying refresh request via `RefreshCoordinator`.
    private func refreshIfPossible() async -> Bool {
        guard let current = auth.tokens else { return false }
        // Capture the work closure annotated `@MainActor` so it can
        // safely call back into our `@MainActor`-isolated state. The
        // coordinator just deduplicates concurrent in-flight tasks;
        // it doesn't try to drive the work itself.
        let work: @MainActor () async -> Bool = { [weak self] in
            guard let self else { return false }
            do {
                let request = try self.buildRefreshRequest(refreshToken: current.refreshToken)
                let (data, response) = try await self.session.data(for: request)
                guard let http = response as? HTTPURLResponse,
                      (200..<300).contains(http.statusCode) else {
                    return false
                }
                let dto = try self.decoder.decode(AuthResultDto.self, from: data)
                // Preserve the prior sign-in method through the
                // refresh — a Google session is still a Google
                // session after the access token rotates.
                try self.auth.setTokens(from: dto, method: current.effectiveMethod)
                return true
            } catch {
                return false
            }
        }
        return await refreshCoordinator.run(work)
    }

    private func buildRefreshRequest(refreshToken: String) throws -> URLRequest {
        let url = baseURL.appendingPathComponent("/api/auth/refresh")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // The refresh endpoint takes a *raw JSON string* per the doc
        // ("your-refresh-token-here"), not an object.
        request.httpBody = try encoder.encode(refreshToken)
        return request
    }
}

// MARK: - RefreshCoordinator
//
// Tiny actor that ensures only one refresh request is in flight at any
// given moment. Without this, a screen that fires three concurrent
// requests (Drive list + storage + categories, say) would issue three
// separate refresh calls on a 401 and likely have two of them fail with
// "refresh token already used" depending on backend semantics.
//
// The work closure is `@MainActor` so it can call back into the
// `APIClient` (which is itself `@MainActor`). The coordinator only
// owns the deduplication state — never the work execution.

actor RefreshCoordinator {
    private var inFlight: Task<Bool, Never>?

    func run(_ work: @escaping @MainActor () async -> Bool) async -> Bool {
        if let existing = inFlight {
            return await existing.value
        }
        let task = Task<Bool, Never> { @MainActor in
            await work()
        }
        inFlight = task
        let result = await task.value
        inFlight = nil
        return result
    }
}

// MARK: - JSONDecoder + ISO 8601 with fractional seconds
//
// API doc says dates are ISO 8601 ("2026-06-02T10:30:00Z"), but
// fractional seconds appear in some responses (e.g. `expiresAt`). The
// stock `.iso8601` strategy rejects fractional seconds, so we install
// a small custom strategy that tries both formats.

extension JSONDecoder.DateDecodingStrategy {
    static var iso8601WithFractional: JSONDecoder.DateDecodingStrategy {
        .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            if let date = ISO8601Tolerant.parse(raw) {
                return date
            }
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Date string `\(raw)` is not ISO 8601."
            )
        }
    }
}

extension JSONEncoder.DateEncodingStrategy {
    static var iso8601WithFractional: JSONEncoder.DateEncodingStrategy {
        .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(ISO8601DateFormatter.fractionalSeconds.string(from: date))
        }
    }
}

// MARK: - ISO8601Tolerant
//
// `ISO8601DateFormatter` with `.withFractionalSeconds` only parses 3
// fractional digits (millisecond precision). The MCLime backend is .NET
// and emits 7-digit fractional seconds via `DateTimeOffset.ToString("o")`
// — values like `2026-06-08T09:47:48.4922761Z` would otherwise fail to
// decode. This helper accepts the as-is value first; if that fails, it
// trims any over-long fractional run to 3 digits and retries.
//
// `internal` so `OAuthService` (which has to parse a date out of an
// OAuth callback URL) can reuse the same logic without duplicating it.

enum ISO8601Tolerant {
    static func parse(_ raw: String) -> Date? {
        if let date = ISO8601DateFormatter.fractionalSeconds.date(from: raw) { return date }
        if let date = ISO8601DateFormatter.standard.date(from: raw) { return date }

        let normalized = normalizeFractional(raw)
        if normalized != raw {
            if let date = ISO8601DateFormatter.fractionalSeconds.date(from: normalized) { return date }
            if let date = ISO8601DateFormatter.standard.date(from: normalized) { return date }
        }
        return nil
    }

    /// Replaces the first run of `.NNN…N` (≥4 digits) with `.NNN`. Leaves
    /// inputs with 0 or 3 fractional digits untouched. We compile the
    /// regex once via `Regex.fractional` so repeated decodes (every
    /// list response) don't re-compile.
    private static func normalizeFractional(_ s: String) -> String {
        let range = NSRange(s.startIndex..., in: s)
        return fractionalRegex.stringByReplacingMatches(
            in: s,
            range: range,
            withTemplate: ".$1"
        )
    }

    private static let fractionalRegex: NSRegularExpression = {
        // `.` followed by 4+ digits. Capture the first 3 so the
        // template `.$1` keeps milliseconds.
        // swiftlint:disable:next force_try
        return try! NSRegularExpression(pattern: #"\.(\d{3})\d+"#)
    }()
}

// `internal` (not `private`) so `OAuthService` can also use the
// same shared formatters without having to allocate its own.
extension ISO8601DateFormatter {
    static let standard: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
    static let fractionalSeconds: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
}

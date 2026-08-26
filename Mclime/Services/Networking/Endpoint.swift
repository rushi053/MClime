import Foundation

// MARK: - HTTPMethod

enum HTTPMethod: String {
    case GET, POST, PUT, DELETE, PATCH
}

// MARK: - Endpoint
//
// Declarative request descriptor. Lets call sites read like a route
// table instead of a `URLRequest` builder:
//
//     Endpoint(.POST, "/api/auth/login", body: LoginRequest(...))
//
// `RequestBody` is type-erased into `AnyEncodable` so the same
// `Endpoint` type can carry any `Encodable` payload without forcing
// every call site through a generic boundary.

struct Endpoint {
    let method: HTTPMethod
    let path: String
    var query: [URLQueryItem] = []
    var body: AnyEncodable?
    /// When `true`, the encoded body is a raw JSON string instead of a
    /// JSON object. Used by `POST /api/auth/refresh` and the folder
    /// rename endpoint, both of which take a bare string.
    var bodyIsRawString: Bool = false
    /// When `true`, `Authorization: Bearer <token>` is attached. Defaults
    /// to `true`; flip off for the public auth endpoints.
    var requiresAuth: Bool = true
    /// When `true`, the active session's tenant is sent as
    /// `X-Tenant-Id`. Required by the user-management endpoints.
    var requiresTenant: Bool = false
    /// Optional override for `Content-Type` (e.g. multipart). Defaults
    /// to `application/json`.
    var contentType: String? = nil
    /// Optional pre-built body (used by multipart and S3 PUT requests
    /// that bypass JSON encoding entirely).
    var rawBody: Data? = nil
    /// Per-request timeout override.
    var timeout: TimeInterval? = nil

    init<Body: Encodable>(
        _ method: HTTPMethod,
        _ path: String,
        query: [URLQueryItem] = [],
        body: Body,
        bodyIsRawString: Bool = false,
        requiresAuth: Bool = true,
        requiresTenant: Bool = false,
        contentType: String? = nil,
        rawBody: Data? = nil,
        timeout: TimeInterval? = nil
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.body = AnyEncodable(body)
        self.bodyIsRawString = bodyIsRawString
        self.requiresAuth = requiresAuth
        self.requiresTenant = requiresTenant
        self.contentType = contentType
        self.rawBody = rawBody
        self.timeout = timeout
    }

    /// Body-less convenience initializer for endpoints that take no
    /// request payload (most `GET` calls and a number of empty-body
    /// `POST`s like `/star`, `/trash`, `/restore`).
    init(
        _ method: HTTPMethod,
        _ path: String,
        query: [URLQueryItem] = [],
        requiresAuth: Bool = true,
        requiresTenant: Bool = false,
        contentType: String? = nil,
        rawBody: Data? = nil,
        timeout: TimeInterval? = nil
    ) {
        self.method = method
        self.path = path
        self.query = query
        self.body = nil
        self.bodyIsRawString = false
        self.requiresAuth = requiresAuth
        self.requiresTenant = requiresTenant
        self.contentType = contentType
        self.rawBody = rawBody
        self.timeout = timeout
    }
}

// MARK: - AnyEncodable
//
// Tiny existential wrapper. Avoids leaking generics through `Endpoint`
// while still letting `JSONEncoder.encode(_:)` work on the inner value.

struct AnyEncodable: Encodable {
    private let _encode: (Encoder) throws -> Void
    init<T: Encodable>(_ wrapped: T) {
        self._encode = { encoder in try wrapped.encode(to: encoder) }
    }
    func encode(to encoder: Encoder) throws {
        try _encode(encoder)
    }
}

// MARK: - EmptyResponse
//
// Marker for endpoints that return an empty body on success. Many
// `POST` actions on documents (star, trash, restore, …) reply with
// `200 OK` and no payload; the `APIClient` accepts this type and
// short-circuits decoding.

struct EmptyResponse: Decodable, Sendable {
    init() {}
    init(from decoder: Decoder) throws {}
}

import Foundation

// MARK: - APILog
//
// Single place to format every line we emit about a network request.
// All output is gated behind `#if DEBUG` so release builds stay quiet.
// Lines are prefixed with `[API]` so the user can filter the Xcode
// console down to just network traffic.
//
// Output shape:
//
//   [API] →  POST   /api/auth/login
//   [API] ←  200   /api/auth/login            142 ms   (843 B)
//   [API] ✗  404   /api/documents/abc/star    312 ms
//        └ message: Document not found
//        └ traceId: 0HN12345
//
// We deliberately log just the *path* (not the host) for non-error
// lines to keep the console readable. Errors include the full URL
// because they're rare and the host is useful when diagnosing
// staging vs production mismatches.

enum APILog {
    // MARK: - Request

    static func request(method: String, url: String, retried: Bool) {
        #if DEBUG
        let suffix = retried ? "  ↻ retry" : ""
        print("[API] →  \(method.padded(8))\(pathOnly(url))\(suffix)")
        #endif
    }

    // MARK: - Response (success path)

    static func response(method: String, url: String, status: Int, elapsedMs: Int, byteCount: Int) {
        #if DEBUG
        let glyph = (200..<300).contains(status) ? "←" : "✗"
        print("[API] \(glyph)  \(String(status).padded(5))\(pathOnly(url).padded(46))\(elapsedMs) ms   (\(formatBytes(byteCount)))")
        #endif
    }

    // MARK: - Errors

    static func transportError(method: String, url: String, error: URLError) {
        #if DEBUG
        print("[API] ✗  TRANSPORT  \(method) \(url)")
        print("       └ \(error.code.rawValue) \(error.localizedDescription)")
        #endif
    }

    static func unexpectedResponseObject(method: String, url: String) {
        #if DEBUG
        print("[API] ✗  UNKNOWN-RESPONSE  \(method) \(url)")
        #endif
    }

    static func serverError(
        method: String,
        url: String,
        status: Int,
        message: String,
        errorType: String?,
        traceId: String?
    ) {
        #if DEBUG
        print("[API] ✗  \(status)  \(method) \(url)")
        print("       └ message: \(message)")
        if let errorType { print("       └ errorType: \(errorType)") }
        if let traceId { print("       └ traceId: \(traceId)") }
        #endif
    }

    static func unstructuredError(method: String, url: String, status: Int, data: Data) {
        #if DEBUG
        print("[API] ✗  \(status)  \(method) \(url)")
        // Trim to first ~400 chars so a giant HTML 404 page doesn't
        // flood the console.
        if let body = String(data: data, encoding: .utf8) {
            let preview = body.count > 400
                ? String(body.prefix(400)) + "…(\(body.count - 400) more)"
                : body
            print("       └ body: \(preview)")
        } else {
            print("       └ body: <\(data.count) bytes, non-utf8>")
        }
        #endif
    }

    static func note(_ message: String) {
        #if DEBUG
        print("[API]    \(message)")
        #endif
    }

    /// Emitted when a 2xx response body fails to decode into the
    /// expected DTO. We dump the failure path *and* a preview of the
    /// raw body so the next "we couldn't read the response" can be
    /// diagnosed without round-tripping through curl.
    static func decodeFailure(
        type: String,
        error: DecodingError,
        data: Data
    ) {
        #if DEBUG
        print("[API] ✗  DECODE  \(type)")
        print("       └ \(decodingDetail(error))")
        if let body = String(data: data, encoding: .utf8) {
            let preview = body.count > 600
                ? String(body.prefix(600)) + "…(\(body.count - 600) more)"
                : body
            print("       └ body: \(preview)")
        } else {
            print("       └ body: <\(data.count) bytes, non-utf8>")
        }
        #endif
    }

    private static func decodingDetail(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, let ctx):
            return "keyNotFound `\(key.stringValue)` at \(pathString(ctx.codingPath)) — \(ctx.debugDescription)"
        case .typeMismatch(let type, let ctx):
            return "typeMismatch \(type) at \(pathString(ctx.codingPath)) — \(ctx.debugDescription)"
        case .valueNotFound(let type, let ctx):
            return "valueNotFound \(type) at \(pathString(ctx.codingPath)) — \(ctx.debugDescription)"
        case .dataCorrupted(let ctx):
            return "dataCorrupted at \(pathString(ctx.codingPath)) — \(ctx.debugDescription)"
        @unknown default:
            return error.localizedDescription
        }
    }

    private static func pathString(_ path: [CodingKey]) -> String {
        path.isEmpty ? "<root>" : path.map(\.stringValue).joined(separator: ".")
    }

    // MARK: - Internals

    private static func pathOnly(_ urlString: String) -> String {
        guard let url = URL(string: urlString) else { return urlString }
        let path = url.path
        if let q = url.query, !q.isEmpty {
            return "\(path)?\(q)"
        }
        return path
    }

    private static func formatBytes(_ count: Int) -> String {
        if count < 1024 { return "\(count) B" }
        let kb = Double(count) / 1024
        if kb < 1024 { return String(format: "%.1f KB", kb) }
        let mb = kb / 1024
        return String(format: "%.2f MB", mb)
    }
}

// MARK: - String padding helper

private extension String {
    func padded(_ width: Int) -> String {
        if count >= width { return self }
        return self + String(repeating: " ", count: width - count)
    }
}

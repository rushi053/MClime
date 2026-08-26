import Foundation

// MARK: - JWTPayload
//
// Tiny base64url-tolerant JWT payload reader. Used as a *fallback* when
// the backend sends an access token but doesn't separately surface
// every claim we need (e.g. the Google sign-in callback URL omits
// `tenant_id` and `role`, but both are present inside the JWT itself).
//
// We never validate the signature here — the backend is the source of
// truth, and we only trust the token because we just received it from
// the backend over TLS. This is purely a "look at what's already in
// the bearer we hold" helper.

enum JWTPayload {
    /// Decodes the middle segment of a JWT (`header.payload.signature`)
    /// into a JSON dictionary. Returns `nil` for any malformed input.
    static func decode(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        let payload = String(parts[1])

        // Base64url → base64: swap chars and pad to a multiple of 4.
        var base64 = payload
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }

        guard
            let data = Data(base64Encoded: base64),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return json
    }

    /// Returns the first non-empty string value found at any of `keys`.
    /// Accepts `String`, single-element `[String]`, and numeric values
    /// (some backends serialize ids as numbers); converts everything to
    /// `String` so callers can treat the result uniformly.
    static func string(_ token: String, anyOf keys: [String]) -> String? {
        guard let payload = decode(token) else { return nil }
        for key in keys {
            if let value = payload[key] {
                if let s = value as? String, !s.isEmpty {
                    return s
                }
                if let arr = value as? [String], let first = arr.first(where: { !$0.isEmpty }) {
                    return first
                }
                if let arr = value as? [Any], let first = arr.first {
                    let s = "\(first)"
                    if !s.isEmpty { return s }
                }
                if let n = value as? NSNumber {
                    return n.stringValue
                }
            }
        }
        return nil
    }

    /// Convenience: pulls the `exp` claim (seconds since epoch) and
    /// returns it as a `Date`. Returns `nil` if the claim is missing
    /// or non-numeric.
    static func expiration(_ token: String) -> Date? {
        guard let payload = decode(token), let exp = payload["exp"] else { return nil }
        if let n = exp as? NSNumber {
            return Date(timeIntervalSince1970: n.doubleValue)
        }
        if let s = exp as? String, let n = Double(s) {
            return Date(timeIntervalSince1970: n)
        }
        return nil
    }
}

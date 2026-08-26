import Foundation

// MARK: - APIConfig
//
// Static configuration for the API layer. The base URL is read from
// `Info.plist` at runtime via the `MCLIMEBaseURL` key, which itself is
// driven by the `MCLIME_BASE_URL` build setting in the Xcode project.
// That indirection means a Debug/Release URL swap is a one-line change
// in build settings — we never have to touch this file.
//
// All endpoints are expressed as relative paths and resolved against
// `baseURL`, so a future migration (e.g. tenant-specific subdomains) is
// also self-contained.

// All members are `nonisolated` so the network layer (which may run
// off `MainActor` in some places) can read configuration without a
// hop. Values are pure functions of `Bundle.main`, which is itself
// safe to read from any context.
enum APIConfig {
    /// Resolved base URL for all REST endpoints. We canonicalise to
    /// the **host root** — e.g. `https://api.mclime.ai` — and
    /// every `Endpoint` carries a path that starts with `/api/...`.
    /// This way the build setting can be either form
    /// (`https://host` or `https://host/api`) and we resolve the
    /// same final URL: trailing slashes and a trailing `/api` are
    /// stripped on the way in.
    ///
    /// Without this normalisation, having both the build setting AND
    /// the path strings include `/api/` would produce a double
    /// segment (`https://host/api/api/documents/...`) and 404 every
    /// request.
    nonisolated static let baseURL: URL = {
        guard
            let raw = Bundle.main.object(forInfoDictionaryKey: "MCLIMEBaseURL") as? String,
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).nonEmptyOrNil
        else {
            // Fail loudly in development if the build setting is missing
            // — a silently-empty base URL would manifest as a confusing
            // network error instead of a clear configuration problem.
            // The fallback is PRODUCTION so that, in the unlikely event
            // the build setting is missing in a Release build (where
            // `assertionFailure` is a no-op), we never silently point a
            // shipping app at staging.
            assertionFailure("MCLIMEBaseURL is missing from Info.plist; check MCLIME_BASE_URL build setting.")
            return URL(string: "https://api.mclime.ai")!
        }
        let normalized = canonicalize(trimmed)
        guard let url = URL(string: normalized) else {
            assertionFailure("MCLIMEBaseURL '\(trimmed)' isn't a valid URL.")
            return URL(string: "https://api.mclime.ai")!
        }
        #if DEBUG
        if normalized != trimmed {
            print("[APIConfig] Normalised base URL '\(trimmed)' → '\(normalized)'.")
        }
        print("[APIConfig] baseURL = \(normalized)")
        #endif
        return url
    }()

    /// Default timeout for individual REST requests. Matches the iOS
    /// system default; raised separately for upload tasks where 5MB+
    /// chunks routinely take longer than this.
    nonisolated static let requestTimeout: TimeInterval = 30

    /// Custom URL scheme used for password-reset and email-verification
    /// deep links. Registered in `Info.plist` under `CFBundleURLTypes`.
    nonisolated static let urlScheme = "mclime"

    /// Strips any trailing `/`, then a trailing `/api` segment, so
    /// `https://host/api/` and `https://host` both canonicalise to
    /// `https://host`.
    private static func canonicalize(_ input: String) -> String {
        var s = input
        while s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix("/api") {
            s.removeLast("/api".count)
        }
        return s
    }
}

private extension String {
    var nonEmptyOrNil: String? {
        isEmpty ? nil : self
    }
}

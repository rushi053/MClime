import Foundation
import Combine

// MARK: - AuthMethod
//
// Tracks how the *current* session was established. Persisted alongside
// the tokens so the UI can branch on it after a relaunch — most
// importantly, "Change Password" needs to show a different surface for
// users who signed in with Google (and therefore don't have a M'Clime
// password to swap out).
//
// Defaults to `.password` for backward compatibility with keychain
// entries written before this field existed.

enum AuthMethod: String, Codable, Sendable {
    case password
    case google
}

// MARK: - AuthTokens
//
// Plain-data token bundle persisted in the Keychain. Mirrors the
// fields returned by `POST /api/auth/login` (and family).

struct AuthTokens: Codable, Equatable, Sendable {
    var accessToken: String
    var refreshToken: String
    var expiresAt: Date
    var userId: String
    var role: String
    var tenantId: String
    /// Sign-in method that produced this session. Optional in the
    /// stored shape so older keychain entries still decode; missing
    /// values fall back to `.password` via `effectiveMethod`.
    var method: AuthMethod?

    /// Non-optional accessor: `nil` is treated as `.password` because
    /// that was the only flow before the field was added.
    var effectiveMethod: AuthMethod { method ?? .password }

    init(from dto: AuthResultDto, method: AuthMethod) {
        self.accessToken = dto.accessToken
        self.refreshToken = dto.refreshToken
        self.expiresAt = dto.expiresAt
        self.userId = dto.userId
        self.role = dto.role
        self.tenantId = dto.tenantId
        self.method = method
    }

    init(
        accessToken: String,
        refreshToken: String,
        expiresAt: Date,
        userId: String,
        role: String,
        tenantId: String,
        method: AuthMethod = .password
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.userId = userId
        self.role = role
        self.tenantId = tenantId
        self.method = method
    }

    /// `true` if `expiresAt` is in the past or within a small grace
    /// window. Lets the network layer pre-emptively refresh instead of
    /// waiting for the inevitable 401.
    var isExpired: Bool {
        // 30s grace so we don't fire requests with a token that will
        // expire mid-flight on the server side.
        Date().addingTimeInterval(30) >= expiresAt
    }
}

// MARK: - AuthSession
//
// Single source of truth for "who's signed in". Owns the in-memory
// `AuthTokens`, persists them to the Keychain, and exposes a
// `@Published` flag that the UI can observe to decide between auth
// flow and main shell.
//
// `@MainActor` because it publishes state that drives SwiftUI; calls
// from background contexts (e.g. the network layer) bridge through
// `await MainActor.run` automatically when reading `currentTokens`.

@MainActor
final class AuthSession: ObservableObject {
    static let shared = AuthSession()

    /// Currently authenticated tokens, or `nil` if signed out.
    @Published private(set) var tokens: AuthTokens?

    /// True once the launch-time keychain restore has finished. UI uses
    /// this to keep the splash showing until we know whether to land on
    /// the auth flow or the main shell — otherwise there's a 1-frame
    /// flash of the auth screen for already-signed-in users.
    @Published private(set) var didCompleteInitialLoad: Bool = false

    private let keychain: KeychainStore
    private let tokenKey = "auth.tokens.v1"

    /// Default initializer used by the `shared` singleton and most
    /// callers. Tests can pass an in-memory keychain via
    /// `init(keychain:)` below.
    init() {
        self.keychain = KeychainStore()
    }

    init(keychain: KeychainStore) {
        self.keychain = keychain
    }

    // MARK: - Lifecycle

    /// Load any persisted tokens at launch. Called once from
    /// `MclimeApp` before the first frame is shown.
    func bootstrap() {
        do {
            self.tokens = try keychain.get(AuthTokens.self, forKey: tokenKey)
        } catch {
            // A keychain error here is rare (e.g. data corruption) but
            // recoverable — we just treat it as "signed out" and let
            // the user sign in again.
            self.tokens = nil
        }
        didCompleteInitialLoad = true
    }

    // MARK: - Mutations

    /// Persists a freshly issued auth result. Called by `AuthService`
    /// after register / login / refresh. Defaults `method` to
    /// `.password` so legacy call sites don't need to change.
    func setTokens(from dto: AuthResultDto, method: AuthMethod = .password) throws {
        let tokens = AuthTokens(from: dto, method: method)
        try keychain.set(tokens, forKey: tokenKey)
        self.tokens = tokens
    }

    /// Persists a tokens value directly. Used by the refresh path
    /// where we already have an `AuthTokens` instance.
    func updateTokens(_ tokens: AuthTokens) throws {
        try keychain.set(tokens, forKey: tokenKey)
        self.tokens = tokens
    }

    /// Clears the keychain entry and in-memory state. Called by
    /// `signOut()` and by the network layer when refresh fails.
    /// Also wipes user-scoped on-device caches (search recents) so a
    /// new sign-in doesn't inherit the previous user's history.
    func clear() {
        try? keychain.delete(forKey: tokenKey)
        self.tokens = nil
        RecentSearchStore.shared.clear()
    }
}

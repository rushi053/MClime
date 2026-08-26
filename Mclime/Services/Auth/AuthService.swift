import Foundation

// MARK: - AuthService
//
// Wraps the `/api/auth/*` endpoints in typed methods. Every call that
// returns an `AuthResultDto` also persists tokens into `AuthSession`
// before returning, so call sites don't have to remember to do it.
//
// Methods that don't change auth state (forgot / reset / verify /
// resend) just hit the API and return the message string for display.

@MainActor
final class AuthService {
    static let shared = AuthService()

    private let client: APIClient
    private let session: AuthSession
    private let oauth: OAuthService
    private let profile: ProfileService

    init() {
        self.client = .shared
        self.session = .shared
        self.oauth = .shared
        self.profile = .shared
    }

    init(
        client: APIClient,
        session: AuthSession,
        oauth: OAuthService = .shared,
        profile: ProfileService = .shared
    ) {
        self.client = client
        self.session = session
        self.oauth = oauth
        self.profile = profile
    }

    // MARK: - Register

    /// Registers a brand-new user + tenant.
    ///
    /// The live backend requires email verification: a successful
    /// registration returns `{ "message": "..." }` with NO tokens, and
    /// the user must click the email link before they can sign in.
    /// Older deployments (and the API doc) returned a full
    /// `AuthResultDto`. We handle both by decoding the raw body:
    ///   • tokens present → sign the user straight in (`.authenticated`)
    ///   • message only   → `.verificationRequired`
    ///
    /// Previously this method decoded straight into `AuthResultDto`,
    /// which failed on the verification response ("We couldn't read the
    /// response from the server") even though the account WAS created —
    /// hence the misleading "email already exists" when the user
    /// retried.
    @discardableResult
    func register(
        firstName: String,
        lastName: String,
        email: String,
        password: String,
        tenantName: String
    ) async throws -> RegisterOutcome {
        let body = RegisterRequest(
            firstName: firstName,
            lastName: lastName,
            email: email,
            password: password,
            tenantName: tenantName
        )
        // Non-2xx (e.g. "email already exists") is thrown as
        // `APIError.server` by the client, so we only reach here on a
        // genuine 2xx and just need to figure out which body shape it is.
        let data = try await client.sendRaw(
            Endpoint(.POST, "/api/auth/register",
                     body: body,
                     requiresAuth: false)
        )

        if let dto = try? Self.responseDecoder.decode(AuthResultDto.self, from: data),
           !dto.accessToken.isEmpty {
            try session.setTokens(from: dto, method: .password)
            return .authenticated(dto)
        }

        let message = (try? Self.responseDecoder.decode(MessageResponse.self, from: data))?.message
            ?? "Registration successful. Please check your email to verify your account."
        return .verificationRequired(message: message)
    }

    /// Decoder matching `APIClient`'s date strategy, used for the manual
    /// body inspection in `register(...)`.
    private static let responseDecoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601WithFractional
        return decoder
    }()

    // MARK: - Login

    @discardableResult
    func login(email: String, password: String) async throws -> AuthResultDto {
        let body = LoginRequest(email: email, password: password)
        let dto: AuthResultDto = try await client.send(
            Endpoint(.POST, "/api/auth/login",
                     body: body,
                     requiresAuth: false)
        )
        try session.setTokens(from: dto, method: .password)
        return dto
    }

    // MARK: - Google Sign-In
    //
    // Backend-relay flow: opens `/api/auth/google/login?platform=ios`
    // in `ASWebAuthenticationSession`, lets the backend complete the
    // OAuth handshake, and consumes the tokens that come back via the
    // `com.mclime.app://…` redirect. Persists the result before
    // returning so call sites can flip the UI immediately.
    //
    // Tenant recovery: as observed on staging, the OAuth callback URL
    // delivers `access_token` / `refresh_token` / `expires_at` /
    // `user_id` but does NOT include `tenant_id`, and the JWT itself
    // doesn't carry it either. The X-Tenant-Id header is required by
    // every protected document/folder/search endpoint, so without it
    // the user would be effectively signed in but unable to load
    // anything. We work around it by hitting `/api/users/me/plan`
    // (which is bearer-scoped, no tenant header needed) right after
    // sign-in and copying `PlanDto.tenantId` into `AuthSession`. The
    // step is silent: if the plan call itself fails (rare, transient),
    // we keep the session as-is and let the next protected call
    // surface the error normally.
    //
    // Errors:
    //   • `APIError.userCancelled` — user dismissed the sheet. UI
    //     should typically not show an error banner for this.
    //   • Anything else — surface verbatim like other auth failures.

    @discardableResult
    func signInWithGoogle() async throws -> AuthResultDto {
        let dto = try await oauth.signInWithGoogle()
        try session.setTokens(from: dto, method: .google)

        APILog.note("[OAuth] Post-setTokens — dto.tenantId='\(dto.tenantId)' (empty=\(dto.tenantId.isEmpty)). Tenant recovery \(dto.tenantId.isEmpty ? "WILL run" : "is not needed").")

        if dto.tenantId.isEmpty {
            let recovered = await recoverTenantIdFromPlan()
            if !recovered {
                // The backend minted a token but left this user in an
                // orphaned state — no Tenant record means every
                // protected call will 404. Roll back the partial
                // sign-in so the user lands cleanly back on the auth
                // screen with a clear message instead of a broken
                // main shell.
                session.clear()
                throw APIError.server(
                    status: 0,
                    message: "We couldn't finish setting up your Google account. Please sign in with email and password for now, or contact support if this keeps happening.",
                    errorType: "google_no_tenant",
                    traceId: nil
                )
            }
        }
        return dto
    }

    /// Tries every reasonable path to recover `tenantId` after a
    /// Google sign-in that didn't include one. Order:
    ///
    ///   1. `GET /api/users/me/plan` — primary path per the API doc.
    ///      Observed on staging to 404 when the user has no Tenant.
    ///   2. `GET /api/profile` raw — our typed DTO doesn't model
    ///      `tenantId` but the response might carry one. We decode the
    ///      body as a generic JSON dict, log the keys we see, and look
    ///      for any tenant-shaped field.
    ///
    /// Returns `true` only when a non-empty `tenantId` was successfully
    /// persisted to `AuthSession`. The caller treats `false` as a hard
    /// failure that voids the whole sign-in.
    private func recoverTenantIdFromPlan() async -> Bool {
        // ---- Attempt 1: /api/users/me/plan -----------------------------
        APILog.note("[OAuth] Recovery: trying GET /api/users/me/plan …")
        do {
            let plan = try await profile.getPlan()
            APILog.note("[OAuth] Recovery: plan replied — tenantId='\(plan.tenantId)'")
            if persistTenant(plan.tenantId, source: "plan endpoint") { return true }
        } catch {
            APILog.note("[OAuth] Recovery: plan endpoint failed — \(error.localizedDescription)")
        }

        // ---- Attempt 2: /api/profile raw inspection --------------------
        APILog.note("[OAuth] Recovery: trying GET /api/profile and inspecting raw keys …")
        do {
            let data = try await client.sendRaw(Endpoint(.GET, "/api/profile"))
            guard let dict = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                APILog.note("[OAuth] Recovery: /api/profile body wasn't a JSON object.")
                return false
            }
            let keys = dict.keys.sorted()
            APILog.note("[OAuth] Recovery: /api/profile keys = \(keys)")

            let tenantCandidateKeys = [
                "tenantId", "tenant_id", "tenantID", "tenant",
                "currentTenantId", "current_tenant_id",
                "activeTenantId", "active_tenant_id"
            ]
            for key in tenantCandidateKeys {
                if let value = dict[key] {
                    if let s = value as? String, !s.isEmpty,
                       persistTenant(s, source: "/api/profile.\(key)") {
                        return true
                    }
                    // Some backends nest tenant info under an object.
                    if let nested = value as? [String: Any],
                       let id = nested["id"] as? String, !id.isEmpty,
                       persistTenant(id, source: "/api/profile.\(key).id") {
                        return true
                    }
                }
            }
            APILog.note("[OAuth] Recovery: /api/profile didn't surface a tenant id.")
            return false
        } catch {
            APILog.note("[OAuth] Recovery: /api/profile probe failed — \(error.localizedDescription)")
            return false
        }
    }

    /// Helper: writes the recovered `tenantId` into the persisted
    /// token bundle and logs the source. Returns `true` if persisted,
    /// `false` if the input was empty or the session was cleared
    /// between calls.
    private func persistTenant(_ tenantId: String, source: String) -> Bool {
        guard !tenantId.isEmpty else { return false }
        guard var tokens = session.tokens else {
            APILog.note("[OAuth] Recovery: session.tokens is nil — aborting persist (\(source)).")
            return false
        }
        tokens.tenantId = tenantId
        do {
            try session.updateTokens(tokens)
            APILog.note("[OAuth] Recovery: ✓ tenantId persisted from \(source).")
            return true
        } catch {
            APILog.note("[OAuth] Recovery: keychain write failed (\(source)) — \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Sign Out
    //
    // No backend logout endpoint — signing out is purely a local
    // operation: drop the keychain entry, clear the published tokens,
    // and let the auth flow take over.

    func signOut() {
        session.clear()
    }

    // MARK: - Forgot / Reset / Set Password

    /// Returns the server-provided confirmation message (intentionally
    /// generic — "If that email exists, a reset link has been sent.").
    func forgotPassword(email: String) async throws -> String {
        let body = ForgotPasswordRequest(email: email)
        let response: MessageResponse = try await client.send(
            Endpoint(.POST, "/api/auth/forgot-password",
                     body: body,
                     requiresAuth: false)
        )
        return response.message
    }

    /// Used by the deep-link Reset Password flow. The `token` here is
    /// the value extracted from the email link's query string.
    func resetPassword(token: String, newPassword: String) async throws -> String {
        let body = ResetPasswordRequest(token: token, newPassword: newPassword)
        let response: MessageResponse = try await client.send(
            Endpoint(.POST, "/api/auth/reset-password",
                     body: body,
                     requiresAuth: false)
        )
        return response.message
    }

    /// Completes an invite. The response is an `AuthResultDto` so we
    /// also persist tokens before returning, mirroring the register/
    /// login flow.
    @discardableResult
    func setPassword(token: String, password: String) async throws -> AuthResultDto {
        let body = SetPasswordRequest(token: token, password: password)
        let dto: AuthResultDto = try await client.send(
            Endpoint(.POST, "/api/auth/set-password",
                     body: body,
                     requiresAuth: false)
        )
        try session.setTokens(from: dto, method: .password)
        return dto
    }

    // MARK: - Email verification

    func resendVerification(email: String) async throws -> String {
        let body = ResendVerificationRequest(email: email)
        let response: MessageResponse = try await client.send(
            Endpoint(.POST, "/api/auth/resend-verification",
                     body: body,
                     requiresAuth: false)
        )
        return response.message
    }

    func verifyEmail(token: String) async throws -> String {
        let response: MessageResponse = try await client.send(
            Endpoint(.GET, "/api/auth/verify-email",
                     query: [URLQueryItem(name: "token", value: token)],
                     requiresAuth: false)
        )
        return response.message
    }
}

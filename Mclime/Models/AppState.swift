import SwiftUI
import UIKit
import Combine

// MARK: - AppAppearance
//
// Tri-state appearance preference, modeled after the same control in
// iOS Settings → Display & Brightness:
//
//   • `.system` — follow the iOS-level Light/Dark setting and react live
//                 to system changes (Control Center, Settings, schedule).
//   • `.light`  — force light, regardless of the system setting.
//   • `.dark`   — force dark, regardless of the system setting.

enum AppAppearance: String, CaseIterable, Identifiable, Codable {
    case system, light, dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "System"
        case .light:  return "Light"
        case .dark:   return "Dark"
        }
    }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light:  return "sun.max"
        case .dark:   return "moon.stars"
        }
    }

    /// SwiftUI scheme override. `nil` means "follow the system" — when
    /// passed to `.preferredColorScheme(_)` SwiftUI will track live
    /// system changes for us.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }

    /// UIKit-side override. `.unspecified` lets a window inherit from
    /// its scene, which is the canonical way to "follow the system" at
    /// the window level.
    var uiInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

// MARK: - AppState
//
// Top-level observable that drives the root navigation switch (auth
// flow vs main shell), holds the authenticated user's profile + storage
// plan, and persists the appearance preference.
//
// Phase 1 wires the auth side: real keychain-backed token restore on
// launch, real `signIn(email:password:)` and `signUp(...)` calls into
// `AuthService`, real `signOut()` that clears the session. The
// `documents` / `trashedDocuments` mock arrays are kept until Phase 2
// migrates Drive over to live API data so the existing UI continues
// to render.

@MainActor
final class AppState: ObservableObject {
    /// `true` once we've finished restoring tokens from the keychain
    /// and (if found) hydrating the profile. Used by `RootView` to keep
    /// a small splash visible during the bootstrap so the auth flow
    /// doesn't flash for already-signed-in users.
    @Published private(set) var isLaunching: Bool = true

    /// Drives the root-level switch between the auth flow and the main
    /// app shell. Mirrors `AuthSession.tokens != nil` once bootstrap
    /// has completed; flipped via `signIn` / `signUp` / `signOut`.
    @Published var isAuthenticated: Bool = false

    /// Currently authenticated user. Defaults to `placeholder` so the
    /// few UI sites that read it before hydration (e.g. previews) get
    /// a sane value; replaced with a real profile by `bootstrap()` /
    /// after every successful auth call.
    @Published var currentUser: User = .placeholder

    /// Tenant storage usage. Hydrated from `GET /api/users/me/plan`
    /// on every Drive list load + pull-to-refresh. Starts at the
    /// placeholder so the storage card still has a shape to render
    /// during the first fetch.
    @Published var storageUsage: StorageUsage = .placeholder

    /// User's appearance preference. Persisted via `UserDefaults` so the
    /// choice survives a relaunch.
    @Published var appearanceMode: AppAppearance {
        didSet {
            UserDefaults.standard.set(appearanceMode.rawValue, forKey: AppState.appearanceKey)
        }
    }

    /// `true` once the user has progressed through the first-launch
    /// onboarding carousel. Persisted in `UserDefaults` so the
    /// flow only fires once per install.
    ///
    /// Existing users whose data predates this flag have it default
    /// to `false`, which means they'd see onboarding on the first
    /// upgrade — that's the right call for an early-stage app where
    /// the carousel introduces foundational concepts (semantic
    /// search) that many users don't immediately associate with M'Clime.
    @Published var hasCompletedOnboarding: Bool {
        didSet {
            UserDefaults.standard.set(hasCompletedOnboarding, forKey: AppState.onboardingKey)
        }
    }

    @Published var selectedTab: TabSelection = .search

    /// Cross-tab cache of the current tenant's documents and trash.
    /// `DriveViewModel` is the source of truth; it writes here so that
    /// other tabs (Search source previews, future widgets) can read
    /// without re-fetching. Empty until the first network load lands.
    @Published var documents: [Document] = []
    @Published var trashedDocuments: [Document] = []

    /// Pending deep-link payload (reset password / verify email).
    /// `MclimeApp` writes this when the app is opened via a `mclime://`
    /// URL; the auth flow reads + clears it as soon as it can route.
    @Published var pendingDeepLink: AuthDeepLink?

    /// One-shot toast text used by the auth flow to surface a success
    /// message after a deep-link verify or reset. Cleared by the view
    /// after it's been displayed.
    @Published var transientStatusMessage: String?

    // MARK: - Dependencies

    private let authService: AuthService
    private let profileService: ProfileService
    private let session: AuthSession
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init

    init() {
        self.authService = .shared
        self.profileService = .shared
        self.session = .shared

        let raw = UserDefaults.standard.string(forKey: AppState.appearanceKey)
        self.appearanceMode = raw.flatMap(AppAppearance.init(rawValue:)) ?? .system
        self.hasCompletedOnboarding = UserDefaults.standard.bool(forKey: AppState.onboardingKey)

        wireAuthMirror()
    }

    /// Test/preview-friendly initializer.
    init(authService: AuthService, profileService: ProfileService, session: AuthSession) {
        self.authService = authService
        self.profileService = profileService
        self.session = session

        let raw = UserDefaults.standard.string(forKey: AppState.appearanceKey)
        self.appearanceMode = raw.flatMap(AppAppearance.init(rawValue:)) ?? .system
        self.hasCompletedOnboarding = UserDefaults.standard.bool(forKey: AppState.onboardingKey)

        wireAuthMirror()
    }

    /// Mirrors the auth session's published tokens onto our own
    /// `isAuthenticated` flag so any future code path that mutates
    /// tokens directly (e.g. the network layer dropping a session
    /// after a failed refresh) automatically routes the UI back to
    /// the auth flow.
    private func wireAuthMirror() {
        session.$tokens
            .map { $0 != nil }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] authed in
                guard let self else { return }
                if self.isAuthenticated != authed {
                    withAnimation(.smooth(duration: 0.45)) {
                        self.isAuthenticated = authed
                    }
                }
                if !authed {
                    // Reset to a clean slate so the next signed-in user
                    // doesn't briefly see the previous user's data.
                    self.currentUser = .placeholder
                    self.selectedTab = .search
                }
            }
            .store(in: &cancellables)
    }

    private static let appearanceKey = "Mclime.appearanceMode"
    private static let onboardingKey = "Mclime.hasCompletedOnboarding"
    /// One-shot migration marker so the upgrader-skip logic in
    /// `bootstrap()` only runs the very first time the app launches
    /// with the onboarding flag in place. Once it's set, the
    /// `hasCompletedOnboarding` flag is honored exactly as it appears.
    private static let onboardingMigratedKey = "Mclime.onboardingMigrated"

    /// Marks the first-launch onboarding as done. Animated so the
    /// transition into the auth flow / main shell uses the same fade
    /// the rest of the launch chain does.
    func markOnboardingComplete() {
        guard !hasCompletedOnboarding else { return }
        withAnimation(.smooth(duration: 0.45)) {
            hasCompletedOnboarding = true
        }
    }

    // MARK: - Bootstrap
    //
    // Called once at launch from `MclimeApp`. Restores any persisted
    // tokens from the keychain and, if found, refreshes the profile so
    // the UI lands on accurate data.

    func bootstrap() async {
        session.bootstrap()

        // One-shot migration for users upgrading from a build that
        // predates the onboarding flag. If a session is already
        // restored from the keychain, they've clearly been past any
        // onboarding the app may have once shown, so we skip the
        // carousel for them. Brand-new installs (no session) fall
        // through with the flag default of `false` and see the
        // carousel exactly once on first launch.
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: AppState.onboardingMigratedKey) {
            if session.tokens != nil && !hasCompletedOnboarding {
                hasCompletedOnboarding = true
            }
            defaults.set(true, forKey: AppState.onboardingMigratedKey)
        }

        if session.tokens != nil {
            await refreshProfile()
        }
        isLaunching = false
    }

    // MARK: - Auth

    /// Real sign-in flow. Throws `APIError` on any failure (transport,
    /// 401 invalid credentials, etc.) so the SignIn screen can surface
    /// the message verbatim.
    func signIn(email: String, password: String) async throws {
        try await authService.login(email: email, password: password)
        await refreshProfile()
        // `isAuthenticated` is driven by `session.$tokens` above; no
        // need to flip it manually.
    }

    /// Real sign-up flow. Splits a single "Full name" string on the
    /// first whitespace into `firstName` / `lastName` and auto-derives
    /// a workspace name from the first name (per UX decision).
    ///
    /// Returns `true` when the backend requires email verification
    /// (the common case now): the caller should show a "check your
    /// email" confirmation rather than expecting the app to sign the
    /// user in. Returns `false` when tokens came back and the user is
    /// already authenticated (`RootView` crossfades to the main shell).
    @discardableResult
    func signUp(fullName: String, email: String, password: String) async throws -> Bool {
        let (first, last) = AppState.splitName(fullName)
        let workspace = "\(first.isEmpty ? "My" : first)'s Workspace"
        let outcome = try await authService.register(
            firstName: first.isEmpty ? "User" : first,
            lastName: last,
            email: email,
            password: password,
            tenantName: workspace
        )
        switch outcome {
        case .authenticated:
            await refreshProfile()
            return false
        case .verificationRequired:
            return true
        }
    }

    /// Google sign-in, browser-relay variant. Same post-conditions as
    /// `signIn(...)` — tokens land in `AuthSession`, `currentUser` is
    /// hydrated, the combine subscription flips `isAuthenticated`.
    /// Throws `APIError.userCancelled` if the user dismissed the
    /// sheet so callers can swallow that case silently.
    func signInWithGoogle() async throws {
        try await authService.signInWithGoogle()
        await refreshProfile()
    }

    func signOut() {
        HapticManager.shared.medium()
        // Stop any in-flight uploads and wipe the persisted record
        // store so the next user can't pick up the previous one's
        // half-finished work. Done before the auth clear so the
        // upload-cancel path can still see who's signed in if it
        // ever needs to call out (currently doesn't).
        UploadCoordinator.shared.cancelAll()
        UploadRecordStore.shared.clear()
        // Clear AI data-sharing consent so the next user who signs in on
        // this device must agree before any of their data is sent to the
        // third-party AI service (Guideline 5.1.1(i)/5.1.2(i)).
        AIDisclosureStore.shared.revokeConsent()
        authService.signOut()
        // The combine subscription wired in `init` will flip
        // `isAuthenticated` to false and reset `currentUser`.
        NotificationCenterStore.shared.reset()
    }

    /// Files an in-app account-deletion request.
    ///
    /// The backend doesn't expose a direct delete endpoint yet, so we
    /// submit a tracked request through the existing Contact Us channel
    /// (`POST /api/contact-us`). This gives the user a working in-app
    /// way to initiate permanent deletion — what App Store Review
    /// Guideline 5.1.1(v) requires — and gives the team an actionable,
    /// referenced ticket to process per the Privacy Policy. The account
    /// stays usable until the team completes the deletion, so we do not
    /// sign the user out here. Returns the support reference id when the
    /// server provides one. Swap to `ProfileService.deleteAccount()`
    /// once the direct endpoint ships.
    @discardableResult
    func requestAccountDeletion() async throws -> String? {
        let user = currentUser
        let emailLine = user.email.isEmpty ? "(not available)" : user.email
        let message = """
        The account holder has requested permanent deletion of their M'Clime account and all associated data, initiated from within the iOS app.

        Account email: \(emailLine)
        User ID: \(user.id)

        Please permanently delete this account and its data in accordance with the M'Clime Privacy Policy, and confirm to the account email once complete.
        """
        let response = try await ContactUsService.shared.submit(
            category: .inquiry,
            subject: "Account Deletion Request",
            message: message
        )
        HapticManager.shared.success()
        return response.requestId
    }

    // MARK: - Profile

    /// Re-fetch `/api/profile` and update `currentUser`. Tolerates
    /// failure quietly — the user is still signed in, we just keep the
    /// previous profile (or placeholder) until the next refresh.
    func refreshProfile() async {
        do {
            let dto = try await profileService.getProfile()
            self.currentUser = User(from: dto)
            // Profile is the canonical "user just signed in or
            // returned to the app" signal — piggyback on it to keep
            // the global notification badge fresh.
            NotificationCenterStore.shared.refreshUnreadCount()
        } catch {
            // Network blip during launch shouldn't kick the user back
            // to the auth flow — only `APIError.unauthorized` does, and
            // the network layer surfaces that by clearing tokens
            // (which our combine subscription observes).
            if case APIError.unauthorized = error {
                authService.signOut()
            }
        }
    }

    /// Pulls the storage plan and copies it into `storageUsage`.
    /// Tolerates failure quietly so the previous numbers stay on
    /// screen rather than being wiped to placeholder values.
    func refreshPlan() async {
        do {
            let plan = try await profileService.getPlan()
            self.storageUsage = StorageUsage(from: plan)
        } catch {
            #if DEBUG
            print("[AppState] refreshPlan failed — \(error.localizedDescription)")
            #endif
        }
    }

    /// Triggers a server-side recompute of storage usage. Used after
    /// destructive operations (large bulk delete, permanent purge).
    /// Throws so the calling UI can surface a precise error.
    func refreshStorageOnServer() async throws {
        let plan = try await profileService.refreshStorage()
        self.storageUsage = StorageUsage(from: plan)
    }

    // MARK: - Deep Linking

    /// Called from `MclimeApp.onOpenURL`. Parses a `mclime://` URL into
    /// the appropriate destination and stores it for the auth flow to
    /// pick up. Returns `true` if the URL was recognized.
    @discardableResult
    func handleIncomingURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == APIConfig.urlScheme else { return false }
        guard let link = AuthDeepLink(url: url) else { return false }
        pendingDeepLink = link
        return true
    }

    func consumeDeepLink() -> AuthDeepLink? {
        defer { pendingDeepLink = nil }
        return pendingDeepLink
    }

    func showTransientStatus(_ message: String) {
        transientStatusMessage = message
    }

    func clearTransientStatus() {
        transientStatusMessage = nil
    }

    // MARK: - Helpers

    /// Splits "Jane Doe" into `("Jane", "Doe")`. Anything after the
    /// first whitespace becomes the last-name part, so multi-word
    /// surnames are preserved ("María del Carmen" → ("María", "del
    /// Carmen")). Returns empty strings for empty input.
    static func splitName(_ raw: String) -> (firstName: String, lastName: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return ("", "") }

        if let firstSpace = trimmed.firstIndex(where: { $0.isWhitespace }) {
            let first = String(trimmed[..<firstSpace])
            let rest = trimmed[trimmed.index(after: firstSpace)...]
                .trimmingCharacters(in: .whitespaces)
            return (first, rest)
        }
        return (trimmed, "")
    }
}

// MARK: - AuthDeepLink

enum AuthDeepLink: Equatable {
    case resetPassword(token: String)
    case verifyEmail(token: String)

    init?(url: URL) {
        // Treat the host as the "action" and the `token` query param
        // as the payload, matching the documented link shapes:
        //   mclime://reset?token=...
        //   mclime://verify?token=...
        let host = url.host?.lowercased()
        let token = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first(where: { $0.name.lowercased() == "token" })?
            .value

        switch host {
        case "reset", "reset-password":
            guard let token, !token.isEmpty else { return nil }
            self = .resetPassword(token: token)
        case "verify", "verify-email":
            guard let token, !token.isEmpty else { return nil }
            self = .verifyEmail(token: token)
        default:
            return nil
        }
    }
}

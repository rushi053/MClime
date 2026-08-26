import SwiftUI

// MARK: - AuthFlowView
//
// Root of the auth surface. Hosts a `NavigationStack` with the welcome
// screen at its base and pushes Sign In / Sign Up / Forgot Password /
// Reset Password / Verify Email on demand.
//
// Owning the navigation here (rather than inside each screen) keeps the
// back-button behavior consistent across the entire flow and lets a
// deep-link arrival reset the stack to a single destination cleanly.

struct AuthFlowView: View {
    @EnvironmentObject private var appState: AppState
    @State private var path: [AuthDestination] = []

    var body: some View {
        NavigationStack(path: $path) {
            WelcomeView(
                onGetStarted: { path.append(.signUp) },
                onSignIn: { path.append(.signIn) }
            )
            .navigationDestination(for: AuthDestination.self) { destination in
                switch destination {
                case .signIn:
                    SignInView(
                        switchToSignUp: { path = [.signUp] },
                        onForgotPassword: { path.append(.forgotPassword) }
                    )
                case .signUp:
                    SignUpView(switchToSignIn: { path = [.signIn] })
                case .forgotPassword:
                    ForgotPasswordView()
                case .resetPassword(let token):
                    ResetPasswordView(token: token) {
                        // After a successful reset, drop the user on
                        // Sign In so they can use the new password.
                        path = [.signIn]
                    }
                case .verifyEmail(let token):
                    VerifyEmailView(token: token) {
                        // Verify is a one-shot screen — back to root
                        // (Welcome) afterwards.
                        path.removeAll()
                    }
                }
            }
        }
        // Banner-style toast for transient confirmations bubbled up by
        // deep-link screens (e.g. "Email verified successfully.").
        .overlay(alignment: .top) {
            if let message = appState.transientStatusMessage {
                AuthStatusBanner(message: message)
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, Spacing.sm)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .task {
                        try? await Task.sleep(nanoseconds: 3_500_000_000)
                        appState.clearTransientStatus()
                    }
            }
        }
        .animation(.smooth(duration: 0.3), value: appState.transientStatusMessage)
        // Deep-link routing. We push the appropriate destination as
        // soon as a `mclime://` URL arrives, replacing whatever else
        // was on the stack so the link can never be hidden behind a
        // pre-existing flow.
        .onChange(of: appState.pendingDeepLink) { _, link in
            guard let link = appState.consumeDeepLink() else { return }
            switch link {
            case .resetPassword(let token):
                path = [.resetPassword(token: token)]
            case .verifyEmail(let token):
                path = [.verifyEmail(token: token)]
            }
        }
        .onAppear {
            // Cover the case where a deep link landed during launch —
            // it'll be sitting in `pendingDeepLink` waiting for a
            // consumer.
            if let link = appState.consumeDeepLink() {
                switch link {
                case .resetPassword(let token):
                    path = [.resetPassword(token: token)]
                case .verifyEmail(let token):
                    path = [.verifyEmail(token: token)]
                }
            }
        }
    }
}

// MARK: - AuthDestination

enum AuthDestination: Hashable {
    case signIn
    case signUp
    case forgotPassword
    case resetPassword(token: String)
    case verifyEmail(token: String)
}

// MARK: - WelcomeView

private struct WelcomeView: View {
    let onGetStarted: () -> Void
    let onSignIn: () -> Void

    private let highlights: [(icon: String, title: String, detail: String)] = [
        (
            "sparkle.magnifyingglass",
            "Ask anything",
            "Get answers from your documents in plain language."
        ),
        (
            "folder.badge.gearshape",
            "Smart organization",
            "Files sort themselves into the categories that matter."
        ),
        (
            "bolt.fill",
            "Instant retrieval",
            "Find any quote, number, or detail in seconds."
        )
    ]

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer(minLength: Spacing.xxl)

                // MARK: Hero
                VStack(spacing: Spacing.lg) {
                    Image("mcLogo")
                        .resizable()
                        .scaledToFit()
                        .frame(height: 48)
                        .accessibilityLabel("M'Clime")

                    VStack(spacing: Spacing.sm) {
                        Text("Your documents, understood.")
                            .font(.system(size: 30, weight: .bold))
                            .foregroundStyle(Color.mcTextPrimary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, Spacing.lg)

                        Text("Ask questions, find what matters,\nall in one place.")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.mcTextSecondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(2)
                    }
                }

                Spacer(minLength: Spacing.xxl)

                // MARK: Highlights
                VStack(spacing: Spacing.lg) {
                    ForEach(highlights, id: \.title) { item in
                        HighlightRow(
                            icon: item.icon,
                            title: item.title,
                            detail: item.detail
                        )
                    }
                }
                .padding(.horizontal, Spacing.xl)

                Spacer(minLength: Spacing.xxl)

                // MARK: Bottom CTAs
                VStack(spacing: Spacing.md) {
                    MCPrimaryButton(title: "Get Started") {
                        onGetStarted()
                    }

                    AuthFooterLink(
                        prompt: "Already have an account?",
                        actionTitle: "Sign in",
                        action: onSignIn
                    )
                    .padding(.top, 4)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, Spacing.lg)
            }
        }
        .navigationBarHidden(true)
    }
}

// MARK: - HighlightRow

private struct HighlightRow: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.base) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
                .frame(width: 40, height: 40)
                .background(Color.mcAccent.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)

                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.mcTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(1)
            }

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - AuthStatusBanner

private struct AuthStatusBanner: View {
    let message: String

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.mcPrimary)
            Text(message)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.mcTextPrimary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(Color.mcDivider.opacity(0.6), lineWidth: 0.6)
        )
        .cardShadow()
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    AuthFlowView()
        .environmentObject(AppState())
}

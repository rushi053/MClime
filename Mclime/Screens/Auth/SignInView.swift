import SwiftUI

// MARK: - SignInView
//
// Email + password form wired to `AppState.signIn(email:password:)`.
// Real network call, real loading state, real inline error display.
//
// The Apple button is gone (no backend support); Google stays visible
// as `Coming soon` until the iOS callback scheme is confirmed with the
// backend team.

struct SignInView: View {
    let switchToSignUp: () -> Void
    let onForgotPassword: () -> Void

    @EnvironmentObject private var appState: AppState

    @State private var email: String = ""
    @State private var password: String = ""
    @State private var passwordRevealed: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var isGoogleSubmitting: Bool = false
    @State private var errorMessage: String?

    /// Set when sign-in fails specifically because the email hasn't
    /// been verified yet, so we can offer a one-tap resend.
    @State private var unverifiedEmail: String?
    @State private var isResending: Bool = false
    @State private var resendNotice: String?

    @FocusState private var focus: Field?

    private enum Field { case email, password }

    private var canSubmit: Bool {
        !email.trimmingCharacters(in: .whitespaces).isEmpty &&
        !password.isEmpty &&
        !isSubmitting &&
        !isGoogleSubmitting
    }

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    AuthHeader(
                        title: "Welcome back",
                        subtitle: "Sign in to continue to M'Clime"
                    )
                    .padding(.top, Spacing.xl)

                    // MARK: Form
                    VStack(spacing: Spacing.md) {
                        AuthTextField(
                            icon: "envelope",
                            placeholder: "Email",
                            text: $email,
                            keyboardType: .emailAddress,
                            textContentType: .username,
                            submitLabel: .next,
                            onSubmit: { focus = .password }
                        )
                        .focused($focus, equals: .email)
                        .disabled(isSubmitting)

                        AuthTextField(
                            icon: "lock",
                            placeholder: "Password",
                            text: $password,
                            textContentType: .password,
                            submitLabel: .go,
                            isSecure: !passwordRevealed,
                            onSubmit: { submit() },
                            trailing: { PasswordRevealButton(isRevealed: $passwordRevealed) }
                        )
                        .focused($focus, equals: .password)
                        .disabled(isSubmitting)

                        HStack {
                            Spacer()
                            Button("Forgot password?") {
                                HapticManager.shared.light()
                                onForgotPassword()
                            }
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.mcAccent)
                            .disabled(isSubmitting)
                        }
                        .padding(.top, 2)
                    }

                    // MARK: Error
                    if let errorMessage {
                        VStack(spacing: Spacing.sm) {
                            AuthErrorBanner(message: errorMessage)

                            if let unverifiedEmail {
                                Button {
                                    resendVerification(to: unverifiedEmail)
                                } label: {
                                    Group {
                                        if isResending {
                                            ProgressView()
                                        } else {
                                            Text("Resend verification email")
                                                .font(.system(size: 14, weight: .semibold))
                                                .foregroundStyle(Color.mcAccent)
                                        }
                                    }
                                    .frame(height: 20)
                                }
                                .disabled(isResending)
                            }

                            if let resendNotice {
                                Text(resendNotice)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.mcTextSecondary)
                                    .multilineTextAlignment(.center)
                            }
                        }
                        .transition(.opacity.combined(with: .offset(y: -4)))
                    }

                    // MARK: Primary CTA
                    AuthLoadingButton(
                        title: "Sign In",
                        isLoading: isSubmitting,
                        isEnabled: canSubmit
                    ) {
                        submit()
                    }

                    // MARK: Social
                    // Hidden while `socialLoginEnabled` is false (App
                    // Store Guideline 4.8 — Google requires Sign in with
                    // Apple to also be offered). Re-appears automatically
                    // when the flag is flipped back on.
                    if AuthFeatureFlags.socialLoginEnabled {
                        VStack(spacing: Spacing.md) {
                            OrDivider()
                                .padding(.vertical, 4)

                            SocialAuthButton(
                                provider: .google,
                                state: isGoogleSubmitting ? .loading : .enabled
                            ) {
                                submitGoogle()
                            }
                            .disabled(isSubmitting || isGoogleSubmitting)
                        }
                    }

                    Spacer(minLength: Spacing.xl)

                    AuthFooterLink(
                        prompt: "Don't have an account?",
                        actionTitle: "Sign up",
                        action: switchToSignUp
                    )
                    .padding(.bottom, Spacing.lg)
                }
                .padding(.horizontal, Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Sign in")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
            }
        }
        .animation(.smooth(duration: 0.25), value: errorMessage)
        .animation(.smooth(duration: 0.2), value: resendNotice)
        .onAppear {
            // Focus the first empty field automatically. Small UX touch
            // that saves the user one tap on cold open.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                focus = email.isEmpty ? .email : .password
            }
        }
        .onChange(of: email) { _, _ in
            if errorMessage != nil { errorMessage = nil }
            unverifiedEmail = nil
            resendNotice = nil
        }
        .onChange(of: password) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        errorMessage = nil
        unverifiedEmail = nil
        resendNotice = nil
        isSubmitting = true
        HapticManager.shared.light()

        Task {
            do {
                try await appState.signIn(email: trimmedEmail, password: password)
                HapticManager.shared.success()
                // No need to flip any local state — `RootView` will
                // crossfade to the main shell as soon as
                // `AuthSession.tokens` becomes non-nil.
            } catch {
                isSubmitting = false
                let message = (error as? APIError)?.userMessage(in: .signIn)
                    ?? error.localizedDescription
                errorMessage = message
                // The backend returns "Email not verified" when the
                // account exists but hasn't confirmed its email yet.
                // Offer a resend link in that specific case.
                let lowered = message.lowercased()
                if lowered.contains("not verified") || lowered.contains("verify your") {
                    unverifiedEmail = trimmedEmail
                }
                HapticManager.shared.error()
            }
        }
    }

    private func resendVerification(to email: String) {
        guard !isResending else { return }
        isResending = true
        resendNotice = nil
        HapticManager.shared.light()

        Task {
            do {
                _ = try await AuthService.shared.resendVerification(email: email)
                resendNotice = "We sent a new link to \(email). Check your inbox."
                HapticManager.shared.success()
            } catch {
                resendNotice = (error as? APIError)?.userMessage(in: .signIn)
                    ?? "Couldn't resend right now. Please try again."
                HapticManager.shared.error()
            }
            isResending = false
        }
    }

    private func submitGoogle() {
        guard !isSubmitting, !isGoogleSubmitting else { return }
        focus = nil
        errorMessage = nil
        isGoogleSubmitting = true

        Task {
            do {
                try await appState.signInWithGoogle()
                HapticManager.shared.success()
            } catch APIError.userCancelled {
                // User backed out of the consent sheet — keep the
                // form pristine and don't beep at them.
                isGoogleSubmitting = false
            } catch {
                isGoogleSubmitting = false
                let message = (error as? APIError)?.userMessage(in: .signIn)
                    ?? error.localizedDescription
                errorMessage = message
                HapticManager.shared.error()
            }
        }
    }
}

#Preview {
    NavigationStack {
        SignInView(switchToSignUp: {}, onForgotPassword: {})
    }
    .environmentObject(AppState())
}

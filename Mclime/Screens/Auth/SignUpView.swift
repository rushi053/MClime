import SwiftUI

// MARK: - SignUpView
//
// Full Name + Email + Password form, wired to
// `AppState.signUp(fullName:email:password:)`.
//
// Per UX decision: the user types one "Full name", which we split on
// the first whitespace into `firstName` / `lastName` for the API
// payload, and we auto-derive the workspace name (`<First>'s Workspace`)
// rather than asking for it explicitly. Multi-word last names are
// preserved ("María del Carmen" → first: "María", last: "del Carmen").

struct SignUpView: View {
    let switchToSignIn: () -> Void

    @EnvironmentObject private var appState: AppState

    @State private var name: String = ""
    @State private var email: String = ""
    @State private var password: String = ""
    @State private var passwordRevealed: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var isGoogleSubmitting: Bool = false
    @State private var errorMessage: String?

    /// Set once registration succeeds and the backend asks the user to
    /// verify their email. Swaps the form out for a confirmation screen.
    @State private var verificationSentTo: String?
    @State private var isResending: Bool = false
    @State private var resendNotice: String?

    @FocusState private var focus: Field?

    private enum Field { case name, email, password }

    private var canSubmit: Bool {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmedName.isEmpty &&
            isValidEmail(trimmedEmail) &&
            password.count >= 8 &&
            !isSubmitting &&
            !isGoogleSubmitting
    }

    /// What we'll send as `tenantName`. Surfaced under the Name field
    /// so the user knows the workspace is auto-derived rather than
    /// being silently invented behind their back.
    private var workspaceHint: String? {
        let (first, _) = AppState.splitName(name)
        guard !first.isEmpty else { return nil }
        return "Your workspace will be called \(first)'s Workspace."
    }

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            if let verificationSentTo {
                verificationConfirmation(email: verificationSentTo)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            } else {
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    AuthHeader(
                        title: "Create your account",
                        subtitle: "Get started with M'Clime in seconds"
                    )
                    .padding(.top, Spacing.xl)

                    // MARK: Form
                    VStack(spacing: Spacing.md) {
                        VStack(alignment: .leading, spacing: Spacing.xs) {
                            AuthTextField(
                                icon: "person",
                                placeholder: "Full name",
                                text: $name,
                                textContentType: .name,
                                autocapitalization: .words,
                                submitLabel: .next,
                                onSubmit: { focus = .email }
                            )
                            .focused($focus, equals: .name)
                            .disabled(isSubmitting)

                            if let workspaceHint {
                                Text(workspaceHint)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.mcTextSecondary)
                                    .padding(.leading, 4)
                                    .transition(.opacity.combined(with: .offset(y: -2)))
                            }
                        }
                        .animation(.smooth(duration: 0.2), value: workspaceHint)

                        AuthTextField(
                            icon: "envelope",
                            placeholder: "Email",
                            text: $email,
                            keyboardType: .emailAddress,
                            textContentType: .emailAddress,
                            submitLabel: .next,
                            onSubmit: { focus = .password }
                        )
                        .focused($focus, equals: .email)
                        .disabled(isSubmitting)

                        AuthTextField(
                            icon: "lock",
                            placeholder: "Password",
                            text: $password,
                            textContentType: .newPassword,
                            submitLabel: .go,
                            isSecure: !passwordRevealed,
                            onSubmit: { submit() },
                            trailing: { PasswordRevealButton(isRevealed: $passwordRevealed) }
                        )
                        .focused($focus, equals: .password)
                        .disabled(isSubmitting)

                        // Inline password helper. Stays passive (gray)
                        // until the user types fewer than 8 chars and
                        // moves on, at which point the inline validation
                        // turns it red.
                        Text("Use at least 8 characters.")
                            .font(.system(size: 12))
                            .foregroundStyle(
                                passwordTooShort ? Color.mcDestructive : Color.mcTextSecondary
                            )
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.leading, 4)
                    }

                    // MARK: Error
                    if let errorMessage {
                        AuthErrorBanner(message: errorMessage)
                            .transition(.opacity.combined(with: .offset(y: -4)))
                    }

                    // MARK: Primary CTA
                    AuthLoadingButton(
                        title: "Create Account",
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
                            OrDivider(label: "or sign up with")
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

                    // MARK: Terms
                    TermsDisclosure()
                        .padding(.top, Spacing.sm)

                    Spacer(minLength: Spacing.lg)

                    AuthFooterLink(
                        prompt: "Already have an account?",
                        actionTitle: "Sign in",
                        action: switchToSignIn
                    )
                    .padding(.bottom, Spacing.lg)
                }
                .padding(.horizontal, Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            }
        }
        .animation(.smooth(duration: 0.3), value: verificationSentTo)
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Create account")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
            }
        }
        .animation(.smooth(duration: 0.25), value: errorMessage)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if name.isEmpty { focus = .name }
            }
        }
        .onChange(of: email) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
        .onChange(of: password) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
        .onChange(of: name) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
    }

    private var passwordTooShort: Bool {
        !password.isEmpty && password.count < 8
    }

    private func isValidEmail(_ value: String) -> Bool {
        // Lightweight client-side check. The backend is the real
        // authority — we just want to keep an obvious typo from
        // round-tripping.
        let pattern = "^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$"
        return value.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        errorMessage = nil
        isSubmitting = true
        HapticManager.shared.light()

        Task {
            do {
                let needsVerification = try await appState.signUp(
                    fullName: trimmedName,
                    email: trimmedEmail,
                    password: password
                )
                HapticManager.shared.success()
                isSubmitting = false
                if needsVerification {
                    // Backend created the account and emailed a
                    // verification link. Show the confirmation screen;
                    // the user verifies, then signs in.
                    withAnimation { verificationSentTo = trimmedEmail }
                }
                // Otherwise tokens landed in `AuthSession` and
                // `RootView` crossfades to the main shell on its own.
            } catch {
                isSubmitting = false
                let message = (error as? APIError)?.userMessage(in: .signUp)
                    ?? error.localizedDescription
                errorMessage = message
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Email verification confirmation

    @ViewBuilder
    private func verificationConfirmation(email: String) -> some View {
        VStack(spacing: Spacing.lg) {
            Spacer(minLength: Spacing.xxl)

            ZStack {
                Circle()
                    .fill(Color.mcAccent.opacity(0.12))
                    .frame(width: 96, height: 96)
                Image(systemName: "envelope.badge")
                    .font(.system(size: 40, weight: .medium))
                    .foregroundStyle(Color.mcAccent)
            }

            VStack(spacing: Spacing.sm) {
                Text("Check your email")
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(Color.mcTextPrimary)

                Text("We sent a verification link to \(email). Open it to activate your account, then sign in.")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, Spacing.md)
            }

            if let resendNotice {
                Text(resendNotice)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Spacing.md)
                    .transition(.opacity)
            }

            VStack(spacing: Spacing.md) {
                AuthLoadingButton(
                    title: "Go to Sign In",
                    isLoading: false,
                    isEnabled: true
                ) {
                    switchToSignIn()
                }

                Button {
                    resendVerification(to: email)
                } label: {
                    Group {
                        if isResending {
                            ProgressView()
                        } else {
                            Text("Resend email")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Color.mcAccent)
                        }
                    }
                    .frame(height: 24)
                }
                .disabled(isResending)
            }
            .padding(.top, Spacing.sm)

            Spacer()
        }
        .padding(.horizontal, Spacing.lg)
        .animation(.smooth(duration: 0.2), value: resendNotice)
    }

    private func resendVerification(to email: String) {
        guard !isResending else { return }
        isResending = true
        resendNotice = nil
        HapticManager.shared.light()

        Task {
            do {
                _ = try await AuthService.shared.resendVerification(email: email)
                resendNotice = "We sent another link to \(email)."
                HapticManager.shared.success()
            } catch {
                resendNotice = (error as? APIError)?.userMessage(in: .signUp)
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
                isGoogleSubmitting = false
            } catch {
                isGoogleSubmitting = false
                let message = (error as? APIError)?.userMessage(in: .signUp)
                    ?? error.localizedDescription
                errorMessage = message
                HapticManager.shared.error()
            }
        }
    }
}

// MARK: - TermsDisclosure
//
// Static legal copy with two pseudo-link callouts. Wired to no-op
// alerts for now — when the marketing site is up, swap them for
// `Link(destination:)` to the public URLs.

private struct TermsDisclosure: View {
    var body: some View {
        // Built as a single multi-segment text so it wraps naturally.
        (
            Text("By creating an account you agree to our ")
                .foregroundStyle(Color.mcTextSecondary)
            +
            Text("Terms")
                .foregroundStyle(Color.mcAccent)
                .fontWeight(.semibold)
            +
            Text(" and ")
                .foregroundStyle(Color.mcTextSecondary)
            +
            Text("Privacy Policy")
                .foregroundStyle(Color.mcAccent)
                .fontWeight(.semibold)
            +
            Text(".")
                .foregroundStyle(Color.mcTextSecondary)
        )
        .font(.system(size: 12))
        .multilineTextAlignment(.center)
        .lineSpacing(2)
        .padding(.horizontal, Spacing.md)
        .accessibilityLabel("By creating an account you agree to our Terms and Privacy Policy")
    }
}

#Preview {
    NavigationStack {
        SignUpView(switchToSignIn: {})
    }
    .environmentObject(AppState())
}

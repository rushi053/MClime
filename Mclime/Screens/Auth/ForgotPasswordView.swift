import SwiftUI

// MARK: - ForgotPasswordView
//
// Single-field "enter your email" screen. Calls
// `POST /api/auth/forgot-password` and shows the server's confirmation
// message inline. The endpoint is intentionally vague ("If that email
// exists, a reset link has been sent.") so that an attacker can't
// probe for valid accounts — we surface that message verbatim.
//
// On success the form transitions to a confirmation state with a
// "Back to Sign In" affordance; on failure the inline error banner
// surfaces the server's reason.

struct ForgotPasswordView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var email: String = ""
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    @FocusState private var emailFocused: Bool

    private var canSubmit: Bool {
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !isSubmitting && successMessage == nil
    }

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    AuthHeader(
                        title: "Reset your password",
                        subtitle: "We'll send you a link to set a new one."
                    )
                    .padding(.top, Spacing.xl)

                    if let successMessage {
                        successContent(message: successMessage)
                    } else {
                        formContent
                    }

                    Spacer(minLength: Spacing.xl)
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
                Text("Forgot password")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
            }
        }
        .animation(.smooth(duration: 0.3), value: successMessage)
        .animation(.smooth(duration: 0.25), value: errorMessage)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if email.isEmpty { emailFocused = true }
            }
        }
        .onChange(of: email) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
    }

    // MARK: - Form

    @ViewBuilder
    private var formContent: some View {
        VStack(spacing: Spacing.md) {
            AuthTextField(
                icon: "envelope",
                placeholder: "Email",
                text: $email,
                keyboardType: .emailAddress,
                textContentType: .emailAddress,
                submitLabel: .send,
                onSubmit: { submit() }
            )
            .focused($emailFocused)
            .disabled(isSubmitting)
        }

        if let errorMessage {
            AuthErrorBanner(message: errorMessage)
                .transition(.opacity.combined(with: .offset(y: -4)))
        }

        AuthLoadingButton(
            title: "Send Reset Link",
            isLoading: isSubmitting,
            isEnabled: canSubmit
        ) {
            submit()
        }
    }

    // MARK: - Success

    private func successContent(message: String) -> some View {
        VStack(spacing: Spacing.lg) {
            ZStack {
                Circle()
                    .fill(Color.mcPrimary.opacity(0.14))
                    .frame(width: 96, height: 96)
                Circle()
                    .strokeBorder(Color.mcPrimary.opacity(0.35), lineWidth: 1.5)
                    .frame(width: 96, height: 96)
                Image(systemName: "envelope.badge.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(Color.mcPrimary)
            }

            VStack(spacing: Spacing.sm) {
                Text("Check your inbox")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color.mcTextPrimary)

                Text(message)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, Spacing.lg)
            }

            VStack(spacing: Spacing.sm) {
                MCPrimaryButton(title: "Back to Sign In") {
                    dismiss()
                }

                Button {
                    HapticManager.shared.light()
                    successMessage = nil
                    email = ""
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                        emailFocused = true
                    }
                } label: {
                    Text("Try a different email")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.mcAccent)
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Submit

    private func submit() {
        guard canSubmit else { return }
        emailFocused = false
        let trimmed = email.trimmingCharacters(in: .whitespacesAndNewlines)
        errorMessage = nil
        isSubmitting = true
        HapticManager.shared.light()

        Task {
            do {
                let message = try await AuthService.shared.forgotPassword(email: trimmed)
                isSubmitting = false
                successMessage = message
                HapticManager.shared.success()
            } catch {
                isSubmitting = false
                errorMessage = (error as? APIError)?.userMessage(in: .forgotPassword)
                    ?? error.localizedDescription
                HapticManager.shared.error()
            }
        }
    }
}

#Preview {
    NavigationStack {
        ForgotPasswordView()
    }
    .environmentObject(AppState())
}

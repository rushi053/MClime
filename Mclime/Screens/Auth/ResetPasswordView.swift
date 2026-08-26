import SwiftUI

// MARK: - ResetPasswordView
//
// Reached by deep link (`mclime://reset?token=…`) from the email
// reset flow. The token has already been parsed out of the URL by
// `AppState.handleIncomingURL` and handed to us via `init(token:)`.
//
// The form collects a new password (with confirm), calls
// `POST /api/auth/reset-password`, and on success transitions to a
// confirmation that surfaces the server message and routes the user
// back to Sign In.

struct ResetPasswordView: View {
    let token: String
    let onCompletion: () -> Void

    @EnvironmentObject private var appState: AppState

    @State private var newPassword: String = ""
    @State private var confirmPassword: String = ""
    @State private var passwordRevealed: Bool = false
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @State private var successMessage: String?

    @FocusState private var focus: Field?
    private enum Field { case new, confirm }

    private var passwordsMatch: Bool {
        !newPassword.isEmpty && newPassword == confirmPassword
    }

    private var passwordTooShort: Bool {
        !newPassword.isEmpty && newPassword.count < 8
    }

    private var canSubmit: Bool {
        newPassword.count >= 8 &&
        passwordsMatch &&
        !isSubmitting &&
        successMessage == nil
    }

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    AuthHeader(
                        title: "Set a new password",
                        subtitle: "Enter and confirm your new password to finish resetting."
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
                Text("Reset password")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
            }
        }
        .animation(.smooth(duration: 0.3), value: successMessage)
        .animation(.smooth(duration: 0.25), value: errorMessage)
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                if newPassword.isEmpty { focus = .new }
            }
        }
        .onChange(of: newPassword) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
        .onChange(of: confirmPassword) { _, _ in
            if errorMessage != nil { errorMessage = nil }
        }
    }

    // MARK: - Form

    @ViewBuilder
    private var formContent: some View {
        VStack(spacing: Spacing.md) {
            AuthTextField(
                icon: "lock",
                placeholder: "New password",
                text: $newPassword,
                textContentType: .newPassword,
                submitLabel: .next,
                isSecure: !passwordRevealed,
                onSubmit: { focus = .confirm },
                trailing: { PasswordRevealButton(isRevealed: $passwordRevealed) }
            )
            .focused($focus, equals: .new)
            .disabled(isSubmitting)

            AuthTextField(
                icon: "lock.shield",
                placeholder: "Confirm new password",
                text: $confirmPassword,
                textContentType: .newPassword,
                submitLabel: .go,
                isSecure: !passwordRevealed,
                onSubmit: { submit() }
            )
            .focused($focus, equals: .confirm)
            .disabled(isSubmitting)

            // Single-line guidance that switches between three states:
            // resting, "too short", or "doesn't match". Keeping it in
            // one slot prevents layout from jumping as the user types.
            Text(helperText)
                .font(.system(size: 12))
                .foregroundStyle(helperTint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)
        }

        if let errorMessage {
            AuthErrorBanner(message: errorMessage)
                .transition(.opacity.combined(with: .offset(y: -4)))
        }

        AuthLoadingButton(
            title: "Update Password",
            isLoading: isSubmitting,
            isEnabled: canSubmit
        ) {
            submit()
        }
    }

    private var helperText: String {
        if passwordTooShort { return "Use at least 8 characters." }
        if !confirmPassword.isEmpty && newPassword != confirmPassword {
            return "Passwords don't match."
        }
        return "Use at least 8 characters."
    }

    private var helperTint: Color {
        if passwordTooShort { return Color.mcDestructive }
        if !confirmPassword.isEmpty && newPassword != confirmPassword {
            return Color.mcDestructive
        }
        return Color.mcTextSecondary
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
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(Color.mcPrimary)
            }

            VStack(spacing: Spacing.sm) {
                Text("Password updated")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(Color.mcTextPrimary)

                Text(message)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .padding(.horizontal, Spacing.lg)
            }

            MCPrimaryButton(title: "Sign In") {
                appState.showTransientStatus(message)
                onCompletion()
            }
        }
    }

    // MARK: - Submit

    private func submit() {
        guard canSubmit else { return }
        focus = nil
        errorMessage = nil
        isSubmitting = true
        HapticManager.shared.light()

        Task {
            do {
                let message = try await AuthService.shared.resetPassword(
                    token: token,
                    newPassword: newPassword
                )
                isSubmitting = false
                successMessage = message
                HapticManager.shared.success()
            } catch {
                isSubmitting = false
                errorMessage = (error as? APIError)?.userMessage(in: .resetPassword)
                    ?? error.localizedDescription
                HapticManager.shared.error()
            }
        }
    }
}

#Preview {
    NavigationStack {
        ResetPasswordView(token: "preview-token", onCompletion: {})
    }
    .environmentObject(AppState())
}

import SwiftUI

// MARK: - ChangePasswordView
//
// Two-mode screen wired to `POST /api/profile/change-password`:
//
//   • Password sign-in users  → classic three-field form (old / new /
//     confirm). Confirm is checked client-side; the server only sees
//     `oldPassword` / `newPassword`.
//
//   • Google sign-in users    → no current password to swap out, so
//     showing the form would lead to a confusing "old password is
//     incorrect" failure on submit. We replace the form with an
//     explanation card and a "Send setup link" CTA that triggers the
//     existing `/api/auth/forgot-password` flow against their account
//     email — once they tap the email link they can set a M'Clime
//     password via the standard reset screen and have a way back in
//     even if Google sign-in ever fails them.

struct ChangePasswordView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var session = AuthSession.shared

    @State private var oldPassword: String = ""
    @State private var newPassword: String = ""
    @State private var confirmPassword: String = ""

    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var didSucceed = false

    // Google-mode state.
    @State private var isSendingResetLink = false
    @State private var didSendResetLink = false
    @State private var resetLinkMessage: String?

    @FocusState fileprivate var focusedField: Field?

    fileprivate enum Field: Hashable { case current, new, confirm }

    private var canSubmit: Bool {
        !oldPassword.isEmpty &&
        newPassword.count >= 8 &&
        newPassword == confirmPassword &&
        !isSubmitting
    }

    /// Inline mismatch hint, only shown once the user has typed in
    /// the confirm field — avoids a "passwords don't match" warning
    /// on the very first keystroke.
    private var mismatch: Bool {
        !confirmPassword.isEmpty && confirmPassword != newPassword
    }

    /// Driven by the persisted sign-in method. Falls back to
    /// `.password` when `tokens` is missing (which shouldn't happen
    /// inside Settings but keeps the view safe to construct).
    private var isGoogleSession: Bool {
        session.tokens?.effectiveMethod == .google
    }

    var body: some View {
        DetailScreen("Change Password") {
            ScrollView {
                if isGoogleSession {
                    googleModeContent
                } else {
                    passwordModeContent
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: - Password mode

    @ViewBuilder
    private var passwordModeContent: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            SecureFieldRow(
                label: "Current Password",
                text: $oldPassword,
                textContentType: .password,
                focusedField: $focusedField,
                field: .current
            )

            SecureFieldRow(
                label: "New Password",
                text: $newPassword,
                textContentType: .newPassword,
                focusedField: $focusedField,
                field: .new,
                helper: "At least 8 characters."
            )

            SecureFieldRow(
                label: "Confirm New Password",
                text: $confirmPassword,
                textContentType: .newPassword,
                focusedField: $focusedField,
                field: .confirm,
                helper: mismatch ? "Passwords don't match." : nil,
                helperIsError: mismatch
            )

            if let errorMessage {
                errorBanner(errorMessage)
            }

            if didSucceed {
                successCard(
                    title: "Password updated",
                    detail: "Use your new password the next time you sign in."
                )
            } else {
                submitButton
                    .padding(.top, Spacing.sm)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, 120)
    }

    // MARK: - Google mode

    @ViewBuilder
    private var googleModeContent: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            googleInfoCard

            if let resetLinkMessage, didSendResetLink {
                successCard(
                    title: "Check your inbox",
                    detail: resetLinkMessage
                )
            } else {
                if let errorMessage {
                    errorBanner(errorMessage)
                }
                sendResetLinkButton
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.top, Spacing.lg)
        .padding(.bottom, 120)
    }

    private var googleInfoCard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "person.badge.key")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcAccent)
                Text("You signed in with Google")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                Spacer(minLength: 0)
            }

            Text("Your Google account doesn't have a M'Clime password yet. We can email you a one-time link to set one — after that you'll be able to sign in with either Google or your password.")
                .font(.system(size: 14))
                .foregroundStyle(Color.mcTextSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: Spacing.sm) {
                Image(systemName: "envelope")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)
                Text(appState.currentUser.email)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(Spacing.sm + 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.mcAccent.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(Color.mcDivider.opacity(0.5), lineWidth: 0.6)
        )
    }

    private var sendResetLinkButton: some View {
        Button(action: sendResetLink) {
            HStack(spacing: Spacing.sm) {
                if isSendingResetLink {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(isSendingResetLink ? "Sending…" : "Send setup link")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .fill(canSendResetLink ? Color.mcAccent : Color.mcAccent.opacity(0.35))
            )
        }
        .disabled(!canSendResetLink)
        .pressAnimation()
    }

    private var canSendResetLink: Bool {
        !appState.currentUser.email.isEmpty &&
        !isSendingResetLink &&
        !didSendResetLink
    }

    // MARK: - Submit (password mode)

    private var submitButton: some View {
        Button(action: submit) {
            HStack(spacing: Spacing.sm) {
                if isSubmitting {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "checkmark.shield")
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(isSubmitting ? "Updating…" : "Update Password")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .fill(canSubmit ? Color.mcAccent : Color.mcAccent.opacity(0.35))
            )
        }
        .disabled(!canSubmit)
        .pressAnimation()
    }

    // MARK: - Shared visuals

    private func successCard(title: String, detail: String) -> some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.mcPrimary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcPrimary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
    }

    private func errorBanner(_ message: String) -> some View {
        Text(message)
            .font(.system(size: 13))
            .foregroundStyle(Color.mcDestructive)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.mcDestructive.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
    }

    // MARK: - Submit (password mode)

    private func submit() {
        guard canSubmit else { return }
        HapticManager.shared.medium()
        focusedField = nil
        errorMessage = nil
        isSubmitting = true

        let oldPwd = oldPassword
        let newPwd = newPassword

        Task {
            do {
                _ = try await ProfileService.shared.changePassword(
                    oldPassword: oldPwd,
                    newPassword: newPwd
                )
                HapticManager.shared.success()
                withAnimation(.smooth(duration: 0.3)) {
                    didSucceed = true
                    oldPassword = ""
                    newPassword = ""
                    confirmPassword = ""
                }
                isSubmitting = false
            } catch {
                #if DEBUG
                print("[ChangePassword] failed — \(error.localizedDescription)")
                #endif
                errorMessage = (error as? APIError)?.userMessage(in: .changePassword)
                    ?? error.localizedDescription
                HapticManager.shared.error()
                isSubmitting = false
            }
        }
    }

    // MARK: - Submit (Google mode)

    private func sendResetLink() {
        guard canSendResetLink else { return }
        HapticManager.shared.medium()
        errorMessage = nil
        isSendingResetLink = true

        let email = appState.currentUser.email

        Task {
            do {
                let message = try await AuthService.shared.forgotPassword(email: email)
                HapticManager.shared.success()
                withAnimation(.smooth(duration: 0.3)) {
                    resetLinkMessage = message
                    didSendResetLink = true
                }
                isSendingResetLink = false
            } catch {
                #if DEBUG
                print("[ChangePassword/Google] forgot-password failed — \(error.localizedDescription)")
                #endif
                errorMessage = (error as? APIError)?.userMessage(in: .forgotPassword)
                    ?? error.localizedDescription
                HapticManager.shared.error()
                isSendingResetLink = false
            }
        }
    }
}

// MARK: - SecureFieldRow

private struct SecureFieldRow: View {
    let label: String
    @Binding var text: String
    let textContentType: UITextContentType
    var focusedField: FocusState<ChangePasswordView.Field?>.Binding
    let field: ChangePasswordView.Field
    var helper: String? = nil
    var helperIsError: Bool = false

    @State private var isVisible = false

    private var isFocused: Bool { focusedField.wrappedValue == field }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.mcTextSecondary)
                .kerning(0.5)
                .textCase(.uppercase)

            HStack(spacing: Spacing.sm) {
                Group {
                    if isVisible {
                        TextField("", text: $text)
                    } else {
                        SecureField("", text: $text)
                    }
                }
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)
                .tint(Color.mcAccent)
                .textContentType(textContentType)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .focused(focusedField, equals: field)

                Button {
                    isVisible.toggle()
                } label: {
                    Image(systemName: isVisible ? "eye.slash" : "eye")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.mcTextSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isVisible ? "Hide password" : "Show password")
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.sm + 2)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .fill(Color.mcSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .stroke(isFocused ? Color.mcAccent.opacity(0.5) : Color.mcDivider.opacity(0.6),
                            lineWidth: isFocused ? 1.0 : 0.6)
            )
            .animation(.easeInOut(duration: 0.18), value: isFocused)

            if let helper {
                Text(helper)
                    .font(.system(size: 12))
                    .foregroundStyle(helperIsError ? Color.mcDestructive : Color.mcTextSecondary)
            }
        }
    }
}

#Preview {
    NavigationStack { ChangePasswordView() }
        .environmentObject(AppState())
}

import SwiftUI

// MARK: - DeleteAccountView
//
// In-app account deletion, required by App Store Review Guideline
// 5.1.1(v). Deliberately high-friction: the user must read what gets
// removed and type "DELETE" to confirm before the destructive button
// enables.
//
// Until the backend exposes a direct delete endpoint, submitting this
// form files a tracked deletion request through Contact Us (see
// `AppState.requestAccountDeletion()`). That's a working in-app way to
// initiate permanent deletion; the account stays usable until the team
// completes it and emails a confirmation. Once a direct endpoint ships
// this screen can switch to immediate deletion + session teardown.

struct DeleteAccountView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var appState: AppState

    @State private var confirmText: String = ""
    @State private var isDeleting = false
    @State private var errorMessage: String?
    @State private var showConfirmAlert = false
    @State private var didSubmit = false
    @State private var requestReference: String?

    @FocusState private var fieldFocused: Bool

    private let confirmationPhrase = "DELETE"

    private var canDelete: Bool {
        confirmText.trimmingCharacters(in: .whitespaces).uppercased() == confirmationPhrase
            && !isDeleting
    }

    var body: some View {
        DetailScreen("Delete Account") {
            Group {
                if didSubmit {
                    successContent
                } else {
                    formContent
                }
            }
        }
        .alert("Request account deletion?", isPresented: $showConfirmAlert) {
            Button("Request Deletion", role: .destructive) { performDelete() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This submits a request to permanently delete your M'Clime account and your documents. This cannot be undone.")
        }
    }

    private var formContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.lg) {
                warningHeader
                consequencesCard
                confirmField

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcDestructive)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                        .background(Color.mcDestructive.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
                }

                deleteButton
                    .padding(.top, Spacing.xs)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, 120)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: Sections

    private var warningHeader: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            ZStack {
                Circle()
                    .fill(Color.mcDestructive.opacity(0.12))
                    .frame(width: 64, height: 64)
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(Color.mcDestructive)
            }

            Text("This action is permanent")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Color.mcTextPrimary)

            Text("Deleting your account permanently removes your profile and your data from M'Clime. This cannot be undone. We'll process your request and email a confirmation once it's complete.")
                .font(.system(size: 15))
                .foregroundStyle(Color.mcTextSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var consequencesCard: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            consequenceRow("All uploaded documents and folders")
            consequenceRow("Your search history and saved items")
            consequenceRow("Your profile, workspace, and sign-in")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .fill(Color.mcSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(Color.mcDivider.opacity(0.6), lineWidth: 0.6)
        )
    }

    private func consequenceRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.mcDestructive.opacity(0.85))
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Color.mcTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private var confirmField: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("Type \(confirmationPhrase) to confirm")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)

            TextField(confirmationPhrase, text: $confirmText)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.mcTextPrimary)
                .tint(Color.mcDestructive)
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled(true)
                .focused($fieldFocused)
                .padding(.horizontal, Spacing.md)
                .frame(height: 48)
                .background(
                    RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                        .fill(Color.mcSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                        .stroke(fieldFocused ? Color.mcDestructive.opacity(0.5) : Color.mcDivider.opacity(0.6),
                                lineWidth: fieldFocused ? 1.0 : 0.6)
                )
        }
    }

    private var deleteButton: some View {
        Button {
            fieldFocused = false
            HapticManager.shared.medium()
            showConfirmAlert = true
        } label: {
            HStack(spacing: Spacing.sm) {
                if isDeleting {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                } else {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(isDeleting ? "Submitting…" : "Delete My Account")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .fill(canDelete ? Color.mcDestructive : Color.mcDestructive.opacity(0.35))
            )
        }
        .disabled(!canDelete)
        .pressAnimation()
        .accessibilityLabel("Delete my account")
    }

    // MARK: Success state

    private var successContent: some View {
        ScrollView {
            VStack(spacing: Spacing.lg) {
                ZStack {
                    Circle()
                        .fill(Color.mcAccent.opacity(0.12))
                        .frame(width: 96, height: 96)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(Color.mcAccent)
                }
                .padding(.top, Spacing.xl)

                VStack(spacing: Spacing.sm) {
                    Text("Deletion requested")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)
                    Text("We've received your request to delete your account. We'll permanently remove your account and data, and email you a confirmation once it's done. You can keep using M'Clime until then.")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.mcTextSecondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    if let requestReference {
                        Text("Reference: \(requestReference)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.mcAccent)
                            .padding(.top, 4)
                    }
                }

                Button {
                    HapticManager.shared.light()
                    dismiss()
                } label: {
                    Text("Done")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                                .fill(Color.mcAccent)
                        )
                }
                .pressAnimation()
                .padding(.top, Spacing.sm)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, 120)
        }
    }

    // MARK: Actions

    private func performDelete() {
        guard canDelete else { return }
        isDeleting = true
        errorMessage = nil

        Task {
            do {
                let reference = try await appState.requestAccountDeletion()
                requestReference = reference
                isDeleting = false
                withAnimation(.smooth(duration: 0.35)) { didSubmit = true }
            } catch {
                if isCancellationError(error) {
                    isDeleting = false
                    return
                }
                #if DEBUG
                print("[DeleteAccount] request failed — \(error.localizedDescription)")
                #endif
                errorMessage = (error as? APIError)?.errorDescription
                    ?? "We couldn't submit your deletion request just now. Please try again, or contact notifications@mclime.ai."
                isDeleting = false
                HapticManager.shared.error()
            }
        }
    }
}

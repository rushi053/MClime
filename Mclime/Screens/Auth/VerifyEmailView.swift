import SwiftUI

// MARK: - VerifyEmailView
//
// Reached by deep link (`mclime://verify?token=…`). Verification is a
// one-shot server call — there's no form, just a "verifying…" state
// that resolves into success or error. Success surfaces the server's
// confirmation and bubbles a transient banner up to the auth root so
// the user sees confirmation regardless of where they land next
// (Sign In, Welcome, etc.).

struct VerifyEmailView: View {
    let token: String
    let onCompletion: () -> Void

    @EnvironmentObject private var appState: AppState

    private enum Phase: Equatable {
        case verifying
        case success(String)
        case failure(String)
    }

    @State private var phase: Phase = .verifying

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    Spacer(minLength: Spacing.xl)
                    content
                    Spacer(minLength: Spacing.xl)
                }
                .padding(.horizontal, Spacing.lg)
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Verify email")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
            }
        }
        .animation(.smooth(duration: 0.3), value: phase)
        .task {
            await verify()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch phase {
        case .verifying:
            VStack(spacing: Spacing.xl) {
                Image("mcLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 36)

                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(Color.mcAccent)
                    .scaleEffect(1.2)

                Text("Verifying your email…")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.mcTextSecondary)
            }

        case .success(let message):
            VStack(spacing: Spacing.lg) {
                ZStack {
                    Circle()
                        .fill(Color.mcPrimary.opacity(0.14))
                        .frame(width: 96, height: 96)
                    Circle()
                        .strokeBorder(Color.mcPrimary.opacity(0.35), lineWidth: 1.5)
                        .frame(width: 96, height: 96)
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(Color.mcPrimary)
                }

                VStack(spacing: Spacing.sm) {
                    Text("Email verified")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)

                    Text(message)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.mcTextSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .padding(.horizontal, Spacing.lg)
                }

                MCPrimaryButton(title: "Continue") {
                    appState.showTransientStatus(message)
                    onCompletion()
                }
            }

        case .failure(let message):
            VStack(spacing: Spacing.lg) {
                ZStack {
                    Circle()
                        .fill(Color.mcDestructive.opacity(0.12))
                        .frame(width: 96, height: 96)
                    Circle()
                        .strokeBorder(Color.mcDestructive.opacity(0.35), lineWidth: 1.5)
                        .frame(width: 96, height: 96)
                    Image(systemName: "xmark.octagon.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(Color.mcDestructive)
                }

                VStack(spacing: Spacing.sm) {
                    Text("Verification failed")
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
                    MCPrimaryButton(title: "Try Again") {
                        Task { await verify() }
                    }

                    Button {
                        HapticManager.shared.light()
                        onCompletion()
                    } label: {
                        Text("Back")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.mcAccent)
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func verify() async {
        phase = .verifying
        do {
            let message = try await AuthService.shared.verifyEmail(token: token)
            phase = .success(message)
            HapticManager.shared.success()
        } catch {
            let message = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
            phase = .failure(message)
            HapticManager.shared.error()
        }
    }
}

#Preview {
    NavigationStack {
        VerifyEmailView(token: "preview-token", onCompletion: {})
    }
    .environmentObject(AppState())
}

import SwiftUI

// MARK: - PermissionPrimingSheet
//
// Reusable bottom sheet that *primes* the user before we ever ask iOS
// for a permission. The pattern is well established for a reason: the
// system permission prompt only fires once per install, and a cold
// "Allow X to access Y?" alert with no preceding context is the
// fastest way to earn a "Don't Allow" tap that you can never recover
// from in-app.
//
// Convention used here (App Store Guideline 5.1.1(iv) compliant):
//
//   • Show the priming sheet only when authorization is `.notDetermined`.
//   • The sheet has a SINGLE "Continue" button. Tapping it closes the
//     sheet and the caller fires the *real* iOS request
//     (`AVCaptureDevice.requestAccess`, etc.). There is no
//     "Not now" / exit button: Apple requires that a pre-permission
//     message always proceeds to the system prompt and does not use
//     action words like "Allow"/"Open"/"Enable" on the button. The
//     user can still dismiss the informational sheet with the standard
//     swipe-down gesture, which simply doesn't burn the prompt.
//   • For `.denied` / `.restricted` we skip the priming sheet and
//     surface a short "open Settings" affordance instead — those
//     states can't be flipped from inside the app anyway.

struct PermissionPrimingSheet: View {
    let icon: String
    let accentColor: Color
    let title: String
    /// Sub-headline shown below the title. Renamed from `body` to
    /// avoid colliding with `View`'s `var body: some View` requirement
    /// — Swift treats the protocol witness and the stored property as
    /// the same identifier inside the conforming type.
    let message: String
    let bullets: [Bullet]
    /// Title of the single primary button. Must be a neutral,
    /// non-action word ("Continue" / "Next") per Guideline 5.1.1(iv)
    /// — never "Allow" / "Open Camera" / "Enable Microphone".
    var continueTitle: String = "Continue"

    /// Invoked when the user taps "Continue". The caller is
    /// responsible for dismissing the sheet (typically by clearing
    /// the `@State` flag that drives `.sheet(isPresented:)`) and then
    /// firing the real iOS permission request.
    let onContinue: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: Spacing.xl) {
                heroBadge
                    .padding(.top, Spacing.xl)

                VStack(spacing: Spacing.sm) {
                    Text(title)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                    Text(message)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.mcTextSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if !bullets.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        ForEach(bullets) { bullet in
                            BulletRow(bullet: bullet, accent: accentColor)
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.horizontal, Spacing.lg)

            Spacer(minLength: Spacing.xl)

            VStack(spacing: Spacing.sm) {
                MCPrimaryButton(title: continueTitle) {
                    HapticManager.shared.light()
                    onContinue()
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.xl)
        }
        .frame(maxWidth: .infinity)
        .background(Color.mcBackground.ignoresSafeArea())
    }

    private var heroBadge: some View {
        ZStack {
            Circle()
                .fill(accentColor.opacity(0.12))
                .frame(width: 88, height: 88)

            Image(systemName: icon)
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(accentColor)
                .symbolRenderingMode(.hierarchical)
        }
        .accessibilityHidden(true)
    }

    // MARK: - Bullet

    struct Bullet: Identifiable, Hashable {
        let id = UUID()
        let icon: String
        let text: String
    }
}

private struct BulletRow: View {
    let bullet: PermissionPrimingSheet.Bullet
    let accent: Color

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: bullet.icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 24, alignment: .center)
                .padding(.top, 1)

            Text(bullet.text)
                .font(.system(size: 14))
                .foregroundStyle(Color.mcTextPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
    }
}

// MARK: - Convenience presets

extension PermissionPrimingSheet {
    /// Camera priming used by the upload sheet. Body / bullets are
    /// kept intentionally short: the user already tapped "Take photo"
    /// and is one button away from the iOS prompt.
    static func camera(
        onContinue: @escaping () -> Void
    ) -> PermissionPrimingSheet {
        PermissionPrimingSheet(
            icon: "camera.fill",
            accentColor: .mcAccent,
            title: "Capture documents",
            message: "Next, iOS will ask for camera access so you can snap a receipt, contract, or whiteboard and add it straight to your library.",
            bullets: [
                Bullet(icon: "lock.fill", text: "Photos are uploaded only when you tap save."),
                Bullet(icon: "eye.slash.fill", text: "M'Clime never accesses the camera in the background.")
            ],
            continueTitle: "Continue",
            onContinue: onContinue
        )
    }
}

#Preview {
    Color.mcBackground
        .ignoresSafeArea()
        .sheet(isPresented: .constant(true)) {
            PermissionPrimingSheet.camera(
                onContinue: {}
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
}

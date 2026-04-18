import SwiftUI

// MARK: - UploadSheetView

struct UploadSheetView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: Spacing.xxl) {
                    ZStack {
                        Circle()
                            .fill(Color.mcSurface)
                            .frame(width: 88, height: 88)

                        Circle()
                            .strokeBorder(Color.mcAccent.opacity(0.2), lineWidth: 1.5)
                            .frame(width: 88, height: 88)

                        Image(systemName: "arrow.up.doc.fill")
                            .font(.system(size: 32, weight: .medium))
                            .foregroundStyle(Color.mcAccent)
                    }
                    .cardShadowLight()
                    .padding(.top, Spacing.xxxl)

                    VStack(spacing: Spacing.sm) {
                        Text("Upload Document")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Color.mcTextPrimary)

                        Text("Supported formats: PDF, Word, Excel, Images")
                            .font(.system(size: 15))
                            .foregroundStyle(Color.mcTextSecondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 0) {
                        UploadOptionRow(
                            icon: "photo.on.rectangle",
                            title: "Select from Files",
                            subtitle: "Browse your device storage",
                            isEnabled: false
                        )

                        MCDivider().padding(.horizontal, Spacing.lg)

                        UploadOptionRow(
                            icon: "camera",
                            title: "Take Photo",
                            subtitle: "Capture a document with camera",
                            isEnabled: false
                        )

                        MCDivider().padding(.horizontal, Spacing.lg)

                        UploadOptionRow(
                            icon: "icloud.and.arrow.down",
                            title: "Import from iCloud",
                            subtitle: "Access your iCloud Drive files",
                            isEnabled: false
                        )
                    }
                    .background(Color.mcSurface)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardShadow()
                    .padding(.horizontal, Spacing.lg)

                    Text("Document uploading will be available in Phase 2 after API integration.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, Spacing.xxl)
                }
                .padding(.bottom, Spacing.xxl)
            }
            .safeAreaInset(edge: .bottom) {
                MCSecondaryButton(title: "Cancel") {
                    dismiss()
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.lg)
                .background(Color.mcBackground)
            }
            .background(Color.mcBackground.ignoresSafeArea())
            .navigationBarHidden(true)
        }
    }
}

// MARK: - UploadOptionRow

private struct UploadOptionRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let isEnabled: Bool

    var body: some View {
        Button(action: {
            guard isEnabled else { return }
            HapticManager.shared.light()
        }) {
            HStack(spacing: Spacing.md) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(isEnabled ? Color.mcAccent : Color.mcTextSecondary)
                    .frame(width: 28)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(title)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(isEnabled ? Color.mcTextPrimary : Color.mcTextSecondary)

                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                }

                Spacer()

                if isEnabled {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.mcTextSecondary)
                } else {
                    Text("Soon")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.mcTextSecondary)
                        .padding(.horizontal, Spacing.sm)
                        .padding(.vertical, Spacing.xs)
                        .background(Color.mcDivider)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.lg)
        }
        .disabled(!isEnabled)
        .accessibilityLabel(title)
        .accessibilityHint(isEnabled ? subtitle : "Coming in Phase 2")
    }
}

#Preview {
    UploadSheetView()
}

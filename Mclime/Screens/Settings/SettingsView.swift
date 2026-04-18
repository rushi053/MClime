import SwiftUI

// MARK: - SettingsView

struct SettingsView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var viewModel = SettingsViewModel()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Title
                    Text("Settings")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .padding(.horizontal, Spacing.lg)
                        .padding(.top, Spacing.xl)
                        .padding(.bottom, Spacing.xxl)

                    // MARK: Account
                    SettingsSectionHeader("Account")
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.md)

                    VStack(spacing: 0) {
                        SettingsNavigationRow(
                            label: "Email",
                            value: appState.currentUser.email,
                            icon: "envelope"
                        ) {
                            HapticManager.shared.light()
                        }

                        MCDivider().padding(.horizontal, Spacing.base)

                        APIKeyRow(
                            apiKey: appState.currentUser.apiKey,
                            isVisible: viewModel.isAPIKeyVisible,
                            maskedKey: viewModel.maskedAPIKey(appState.currentUser.apiKey)
                        ) {
                            HapticManager.shared.selection()
                            withAnimation(.easeInOut(duration: 0.15)) {
                                viewModel.isAPIKeyVisible.toggle()
                            }
                        } onCopy: {
                            viewModel.copyAPIKey(appState.currentUser.apiKey)
                        }
                    }
                    .background(Color.mcSurface)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardShadow()
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)

                    // MARK: Appearance
                    SettingsSectionHeader("Appearance")
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.md)

                    HStack {
                        SettingsRowLabel(icon: "moon.stars", title: "Dark Mode")
                        Spacer()
                        Toggle("", isOn: $appState.forceDarkMode)
                            .labelsHidden()
                            .tint(Color.mcAccent)
                            .onChange(of: appState.forceDarkMode) {
                                HapticManager.shared.selection()
                            }
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.base)
                    .background(Color.mcSurface)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardShadow()
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)
                    .accessibilityLabel("Dark mode toggle")
                    .accessibilityHint("Currently \(appState.forceDarkMode ? "on" : "off")")

                    // MARK: Storage
                    SettingsSectionHeader("Storage")
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.md)

                    VStack(spacing: 0) {
                        Button {
                            viewModel.showClearCacheConfirm = true
                        } label: {
                            HStack {
                                SettingsRowLabel(
                                    icon: viewModel.cacheCleared ? "checkmark.circle.fill" : "xmark.bin",
                                    title: "Clear Cache",
                                    iconColor: viewModel.cacheCleared ? Color.mcAccent : Color.mcTextSecondary
                                )
                                Spacer()
                                if viewModel.cacheCleared {
                                    Text("Cleared!")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color.mcAccent)
                                } else {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color.mcTextSecondary)
                                }
                            }
                            .padding(.horizontal, Spacing.lg)
                            .padding(.vertical, Spacing.base)
                        }
                        .foregroundStyle(Color.mcTextPrimary)
                        .accessibilityLabel("Clear cache")

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink {
                            TrashView(viewModel: DriveViewModel(appState: appState))
                        } label: {
                            HStack {
                                SettingsRowLabel(icon: "trash", title: "Trash")
                                Spacer()
                                Text("\(appState.trashedDocuments.count) item\(appState.trashedDocuments.count == 1 ? "" : "s")")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.mcTextSecondary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.mcTextSecondary)
                            }
                            .padding(.horizontal, Spacing.lg)
                            .padding(.vertical, Spacing.base)
                        }
                        .accessibilityLabel("Trash, \(appState.trashedDocuments.count) items")
                    }
                    .background(Color.mcSurface)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardShadow()
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)

                    // MARK: About
                    SettingsSectionHeader("About")
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.md)

                    VStack(spacing: 0) {
                        NavigationLink(destination: AppVersionView()) {
                            SettingsValueRow(icon: "info.circle", title: "Version", value: "1.0.0")
                        }

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink(destination: PrivacyPolicyView()) {
                            SettingsSimpleRow(icon: "lock.shield", title: "Privacy Policy")
                        }

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink(destination: TermsView()) {
                            SettingsSimpleRow(icon: "doc.text", title: "Terms of Service")
                        }

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink(destination: FeedbackView()) {
                            SettingsSimpleRow(icon: "bubble.left.and.bubble.right", title: "Feedback & Support")
                        }
                    }
                    .background(Color.mcSurface)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardShadow()
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)

                    // MARK: Sign Out
                    Button {
                        viewModel.showSignOutConfirm = true
                    } label: {
                        HStack {
                            Spacer()
                            Text("Sign Out")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.mcDestructive)
                            Spacer()
                        }
                        .padding(.vertical, Spacing.base)
                        .background(Color.mcSurface)
                        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                        .cardShadow()
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xl)
                    .accessibilityLabel("Sign out")

                    Spacer().frame(height: 100)
                }
            }
            .background(Color.mcBackground.ignoresSafeArea())
        }
        .alert("Clear Cache", isPresented: $viewModel.showClearCacheConfirm) {
            Button("Clear", role: .destructive) { viewModel.clearCache() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will remove all locally cached data. Your documents will remain on the server.")
        }
        .alert("Sign Out?", isPresented: $viewModel.showSignOutConfirm) {
            Button("Sign Out", role: .destructive) { viewModel.signOut() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll need to sign in again to access your documents.")
        }
    }
}

// MARK: - Supporting Views

private struct SettingsSectionHeader: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(Color.mcTextSecondary)
            .kerning(0.8)
    }
}

private struct SettingsRowLabel: View {
    let icon: String
    let title: String
    var iconColor: Color = Color.mcTextSecondary

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 26)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)
        }
    }
}

private struct SettingsValueRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
                .frame(width: 26)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)

            Spacer()

            Text(value)
                .font(.system(size: 15))
                .foregroundStyle(Color.mcTextSecondary)

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.base)
    }
}

private struct SettingsSimpleRow: View {
    let icon: String
    let title: String

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
                .frame(width: 26)
                .accessibilityHidden(true)

            Text(title)
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.base)
    }
}

private struct SettingsNavigationRow: View {
    let label: String
    let value: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.md) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)
                    .frame(width: 26)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text(label)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                    Text(value)
                        .font(.system(size: 16))
                        .foregroundStyle(Color.mcTextPrimary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.base)
        }
        .accessibilityLabel("\(label): \(value)")
    }
}

private struct APIKeyRow: View {
    let apiKey: String
    let isVisible: Bool
    let maskedKey: String
    let onToggle: () -> Void
    let onCopy: () -> Void

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "key")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
                .frame(width: 26)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("API Key")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
                Text(isVisible ? apiKey : maskedKey)
                    .font(.system(size: 14, design: .monospaced))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer()

            HStack(spacing: Spacing.md) {
                Button(action: onToggle) {
                    Image(systemName: isVisible ? "eye.slash" : "eye")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.mcTextSecondary)
                }
                .accessibilityLabel(isVisible ? "Hide API key" : "Show API key")

                Button(action: onCopy) {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 17))
                        .foregroundStyle(Color.mcAccent)
                }
                .accessibilityLabel("Copy API key")
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.base)
    }
}

#Preview {
    SettingsView()
        .environmentObject(AppState())
}

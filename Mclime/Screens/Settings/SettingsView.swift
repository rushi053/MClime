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
                        NavigationLink(destination: EditProfileView()) {
                            SettingsAccountHeaderRow(user: appState.currentUser)
                        }
                        .navHaptic()

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink(destination: ChangePasswordView()) {
                            SettingsSimpleRow(icon: "lock", title: "Change Password")
                        }
                        .navHaptic()

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink(destination: NotificationsView()) {
                            SettingsNotificationsRow()
                        }
                        .navHaptic()

                        MCDivider().padding(.horizontal, Spacing.base)

                        SettingsValueRowStatic(
                            icon: "envelope",
                            title: "Email",
                            value: appState.currentUser.email.isEmpty ? "—" : appState.currentUser.email
                        )

                        MCDivider().padding(.horizontal, Spacing.base)

                        // Required by App Store Review Guideline 5.1.1(v):
                        // an app that supports account creation must let
                        // users initiate account deletion from within the
                        // app.
                        NavigationLink(destination: DeleteAccountView()) {
                            HStack(spacing: Spacing.md) {
                                Image(systemName: "person.crop.circle.badge.xmark")
                                    .font(.system(size: 17, weight: .medium))
                                    .foregroundStyle(Color.mcDestructive)
                                    .frame(width: 26)
                                    .accessibilityHidden(true)
                                Text("Delete Account")
                                    .font(.system(size: 16))
                                    .foregroundStyle(Color.mcDestructive)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.mcTextSecondary)
                            }
                            .padding(.horizontal, Spacing.lg)
                            .padding(.vertical, Spacing.base)
                        }
                        .navHaptic()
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

                    // Tri-state appearance picker — same model the iOS
                    // Settings app uses for Display & Brightness. Stacked
                    // vertically so the segmented control gets full row
                    // width rather than competing with the leading label
                    // for horizontal space.
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        SettingsRowLabel(
                            icon: "circle.lefthalf.filled",
                            title: "Appearance"
                        )

                        Picker("Appearance", selection: $appState.appearanceMode) {
                            ForEach(AppAppearance.allCases) { mode in
                                Text(mode.label).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: appState.appearanceMode) {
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
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Appearance, currently \(appState.appearanceMode.label)")
                    .accessibilityHint("Choose System, Light, or Dark")

                    // MARK: Storage
                    SettingsSectionHeader("Storage")
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.md)

                    VStack(spacing: 0) {
                        NavigationLink(destination: StorageView()) {
                            HStack {
                                SettingsRowLabel(icon: "internaldrive", title: "Storage Plan")
                                Spacer()
                                Text(appState.storageUsage.isPlaceholder ? "—" : "\(Int(appState.storageUsage.percentUsed.rounded()))% used")
                                    .font(.system(size: 13))
                                    .foregroundStyle(Color.mcTextSecondary)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(Color.mcTextSecondary)
                            }
                            .padding(.horizontal, Spacing.lg)
                            .padding(.vertical, Spacing.base)
                        }
                        .navHaptic()

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink {
                            TrashView(appState: appState)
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
                        .navHaptic()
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
                            SettingsValueRow(
                                icon: "info.circle",
                                title: "Version",
                                value: AppInfo.shortVersion
                            )
                        }
                        .navHaptic()

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink(destination: TermsView()) {
                            SettingsSimpleRow(icon: "doc.text", title: "Terms of Service")
                        }
                        .navHaptic()

                        MCDivider().padding(.horizontal, Spacing.base)

                        // Privacy Policy is required by the App Store
                        // review guidelines and is the natural neighbor
                        // to Terms. Renders the published policy text
                        // fully in-app (see `LegalDocumentView`).
                        NavigationLink(destination: PrivacyPolicyView()) {
                            SettingsSimpleRow(icon: "hand.raised", title: "Privacy Policy")
                        }
                        .navHaptic()

                        MCDivider().padding(.horizontal, Spacing.base)

                        NavigationLink(destination: FeedbackView()) {
                            SettingsSimpleRow(icon: "bubble.left.and.bubble.right", title: "Feedback & Support")
                        }
                        .navHaptic()
                    }
                    .background(Color.mcSurface)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardShadow()
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)

                    // MARK: Sign Out
                    Button {
                        HapticManager.shared.light()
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
                }
            }
            .background(Color.mcBackground.ignoresSafeArea())
        }
        .alert("Sign Out?", isPresented: $viewModel.showSignOutConfirm) {
            Button("Sign Out", role: .destructive) {
                // Drop the user back to the auth flow. `appState.signOut()`
                // also fires the haptic, so we don't double-call the VM.
                appState.signOut()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll need to sign in again to access your documents.")
        }
    }
}

// MARK: - AppInfo
//
// Wraps `Bundle.main.infoDictionary` reads so the Settings row and
// the About detail screen render the actual shipped version rather
// than a hardcoded string. Falls back to "—" if either key is
// missing — that should only ever happen in unit-test bundles.

enum AppInfo {
    static var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    static var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }

    /// "1.2.3 (45)" — the canonical "humans recognize this" string
    /// used in About screens and bug reports.
    static var fullVersion: String {
        "\(shortVersion) (\(buildNumber))"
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

/// Notifications row with an unread-count badge sourced from the
/// global `NotificationCenterStore`. Tapping the row pushes
/// `NotificationsView`.
private struct SettingsNotificationsRow: View {
    @ObservedObject private var store: NotificationCenterStore = .shared

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: "bell")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
                .frame(width: 26)
                .accessibilityHidden(true)

            Text("Notifications")
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)

            Spacer()

            if store.unreadCount > 0 {
                Text(store.unreadCount > 99 ? "99+" : String(store.unreadCount))
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.mcDestructive))
            }

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.base)
        .accessibilityLabel(
            store.unreadCount == 0
                ? "Notifications"
                : "Notifications, \(store.unreadCount) unread"
        )
    }
}

/// Read-only value row (no chevron). Used for fields that aren't
/// user-editable from this screen — e.g. the email address, which
/// only the backend admin can change.
private struct SettingsValueRowStatic: View {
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
                .font(.system(size: 14))
                .foregroundStyle(Color.mcTextSecondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.base)
    }
}

/// Compact "current user" tile shown at the top of the Account
/// section. Tapping it opens the Edit Profile screen.
private struct SettingsAccountHeaderRow: View {
    let user: User

    /// Falls back to a neutral label while the profile is still
    /// hydrating (placeholder user has empty name + email).
    private var displayName: String {
        if !user.fullName.isEmpty { return user.fullName }
        if !user.email.isEmpty { return user.email }
        return "Your account"
    }

    var body: some View {
        HStack(spacing: Spacing.md) {
            avatar
                .frame(width: 44, height: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(displayName)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineLimit(1)
                Text("Edit profile")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.mcTextSecondary)
            }

            Spacer()

            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.base)
        .accessibilityLabel("Edit profile, currently \(displayName)")
    }

    @ViewBuilder
    private var avatar: some View {
        if let urlString = user.profilePictureUrl, let url = URL(string: urlString) {
            AsyncImage(url: url) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().scaledToFill()
                default:
                    initialsCircle
                }
            }
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.mcDivider, lineWidth: 0.5))
        } else {
            initialsCircle
        }
    }

    private var initialsCircle: some View {
        ZStack {
            Circle().fill(Color.mcAccent.opacity(0.12))
            Text(initials)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
        }
        .overlay(Circle().stroke(Color.mcDivider, lineWidth: 0.5))
    }

    private var initials: String {
        let f = user.firstName.first.map(String.init) ?? ""
        let l = user.lastName.first.map(String.init) ?? ""
        let combined = (f + l).uppercased()
        if !combined.isEmpty { return combined }
        return user.email.first.map { String($0).uppercased() } ?? "?"
    }
}

#Preview {
    SettingsView()
        .environmentObject(AppState())
}

import SwiftUI

// MARK: - NotificationsView
//
// Standalone screen — used both as a sheet from the Drive header bell
// and as a navigation destination from Settings. Self-contained
// `NavigationStack` so the sheet variant gets its own toolbar.

struct NotificationsView: View {
    @StateObject private var viewModel = NotificationsViewModel()
    @Environment(\.dismiss) private var dismiss

    /// The notification whose full message is being shown in the
    /// detail sheet. Set when the user taps a row.
    @State private var selectedNotification: NotificationDto?

    /// When `true`, the screen renders a Close toolbar item suitable
    /// for sheet presentation. Push presentations leave it false.
    var presentedAsSheet: Bool = false

    var body: some View {
        Group {
            if presentedAsSheet {
                NavigationStack { content }
            } else {
                content
            }
        }
        .task {
            if viewModel.notifications.isEmpty { await viewModel.load() }
        }
    }

    @ViewBuilder
    private var content: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            if viewModel.isLoading && viewModel.notifications.isEmpty {
                loadingState
            } else if viewModel.notifications.isEmpty {
                emptyState
            } else {
                listContent
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarItems }
        .alert(
            "Couldn't load notifications",
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            ),
            presenting: viewModel.errorMessage
        ) { _ in
            Button("OK", role: .cancel) { viewModel.errorMessage = nil }
        } message: { message in
            Text(message)
        }
        .sheet(item: $selectedNotification) { note in
            NotificationDetailView(notification: note)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbarItems: some ToolbarContent {
        if presentedAsSheet {
            ToolbarItem(placement: .topBarLeading) {
                Button("Close") { dismiss() }
                    .foregroundStyle(Color.mcAccent)
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button {
                viewModel.markAllRead()
            } label: {
                Text("Mark all read")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(viewModel.unreadCount > 0 ? Color.mcAccent : Color.mcTextSecondary)
            }
            .disabled(viewModel.unreadCount == 0)
            .accessibilityLabel("Mark all notifications as read")
        }
    }

    // MARK: Sections

    private var listContent: some View {
        ScrollView {
            LazyVStack(spacing: Spacing.sm) {
                ForEach(viewModel.notifications) { notification in
                    NotificationRow(notification: notification) {
                        viewModel.markRead(notification)
                        selectedNotification = notification
                        HapticManager.shared.light()
                    }
                    .padding(.horizontal, Spacing.lg)
                }
            }
            .padding(.top, Spacing.md)
            .padding(.bottom, 80)
        }
        .refreshable { await viewModel.refresh() }
    }

    private var loadingState: some View {
        VStack(spacing: Spacing.md) {
            ForEach(0..<5, id: \.self) { _ in
                NotificationSkeletonRow()
                    .padding(.horizontal, Spacing.lg)
            }
            Spacer()
        }
        .padding(.top, Spacing.md)
    }

    private var emptyState: some View {
        // Unified treatment via `EmptyStateView` so the inbox doesn't
        // feel like a different surface from Drive / Trash. Same icon
        // weight, same typography hierarchy.
        EmptyStateView.noNotifications()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - NotificationRow

private struct NotificationRow: View {
    let notification: NotificationDto
    let onTap: () -> Void

    private var iconName: String {
        switch notification.type.lowercased() {
        case let t where t.contains("fail"): return "exclamationmark.triangle.fill"
        case let t where t.contains("processed"), let t where t.contains("complete"):
            return "checkmark.circle.fill"
        case let t where t.contains("upload"): return "arrow.up.doc.fill"
        case let t where t.contains("share"): return "person.2.fill"
        case let t where t.contains("storage"): return "internaldrive.fill"
        default: return "bell.fill"
        }
    }

    private var iconColor: Color {
        switch notification.type.lowercased() {
        case let t where t.contains("fail"): return Color.mcDestructive
        case let t where t.contains("processed"), let t where t.contains("complete"):
            return Color.mcPrimary
        default: return Color.mcAccent
        }
    }

    private var displayTitle: String {
        if let title = notification.title?.strippingHTML(), !title.isEmpty { return title }
        return notification.type
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .capitalized
    }

    /// Body copy with any HTML the backend sends stripped out.
    private var displayMessage: String? {
        guard let cleaned = notification.message?.strippingHTML(), !cleaned.isEmpty else {
            return nil
        }
        return cleaned
    }

    var body: some View {
        Button(action: onTap) {
            HStack(alignment: .top, spacing: Spacing.md) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: iconName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(iconColor)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(iconColor.opacity(0.12)))

                    if !notification.isRead {
                        Circle()
                            .fill(Color.mcAccent)
                            .frame(width: 8, height: 8)
                            .overlay(
                                Circle().stroke(Color.mcSurface, lineWidth: 1.5)
                            )
                            .offset(x: 2, y: -2)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(displayTitle)
                            .font(.system(size: 15, weight: notification.isRead ? .medium : .semibold))
                            .foregroundStyle(Color.mcTextPrimary)
                            .lineLimit(2)

                        Spacer()

                        if let createdAt = notification.createdAt {
                            Text(createdAt.relativeString())
                                .font(.system(size: 12))
                                .foregroundStyle(Color.mcTextSecondary)
                                .layoutPriority(1)
                        }
                    }

                    if let message = displayMessage {
                        Text(message)
                            .font(.system(size: 13))
                            .foregroundStyle(Color.mcTextSecondary)
                            .multilineTextAlignment(.leading)
                            .lineLimit(3)
                    }
                }
            }
            .padding(Spacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .stroke(Color.mcDivider.opacity(0.6), lineWidth: 0.5)
            )
            .cardShadowLight()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(notification.isRead ? "Read" : "Unread"). \(displayTitle). \(displayMessage ?? "")"
        )
        .accessibilityHint(notification.isRead ? "" : "Tap to mark as read")
    }
}

// MARK: - NotificationDetailView
//
// Opened when the user taps a row. Renders the full notification
// message as clean, readable text (the backend sends it as an HTML
// email template; `htmlToPlainText()` strips the markup and CSS while
// keeping paragraph breaks). Presented as a sheet so it reads like a
// focused "open the message" action.

private struct NotificationDetailView: View {
    let notification: NotificationDto
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        if let t = notification.title?.strippingHTML(), !t.isEmpty { return t }
        return notification.type
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .capitalized
    }

    private var bodyText: String {
        notification.message?.htmlToPlainText() ?? ""
    }

    private var iconName: String {
        switch notification.type.lowercased() {
        case let t where t.contains("fail"): return "exclamationmark.triangle.fill"
        case let t where t.contains("processed"), let t where t.contains("complete"):
            return "checkmark.circle.fill"
        case let t where t.contains("upload"): return "arrow.up.doc.fill"
        case let t where t.contains("share"): return "person.2.fill"
        case let t where t.contains("storage"): return "internaldrive.fill"
        case let t where t.contains("verif"), let t where t.contains("email"):
            return "envelope.fill"
        default: return "bell.fill"
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.mcBackground.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.lg) {
                        HStack(alignment: .top, spacing: Spacing.md) {
                            Image(systemName: iconName)
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(Color.mcAccent)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Color.mcAccent.opacity(0.12)))

                            VStack(alignment: .leading, spacing: 4) {
                                Text(title)
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(Color.mcTextPrimary)
                                    .fixedSize(horizontal: false, vertical: true)

                                if let createdAt = notification.createdAt {
                                    Text(createdAt.relativeString())
                                        .font(.system(size: 13))
                                        .foregroundStyle(Color.mcTextSecondary)
                                }
                            }
                        }

                        Divider().background(Color.mcDivider)

                        if bodyText.isEmpty {
                            Text("No additional details.")
                                .font(.system(size: 15))
                                .foregroundStyle(Color.mcTextSecondary)
                        } else {
                            Text(bodyText)
                                .font(.system(size: 15))
                                .foregroundStyle(Color.mcTextPrimary)
                                .lineSpacing(4)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(Spacing.lg)
                }
            }
            .navigationTitle("Notification")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Color.mcAccent)
                }
            }
        }
    }
}

private struct NotificationSkeletonRow: View {
    var body: some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Circle()
                .fill(Color.mcDivider.opacity(0.4))
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: 6) {
                SkeletonBlock(width: nil, height: 14)
                SkeletonBlock(width: nil, height: 12)
                SkeletonBlock(width: 200, height: 12)
            }
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
    }
}

#Preview("Notifications") {
    NotificationsView(presentedAsSheet: true)
        .environmentObject(AppState())
}

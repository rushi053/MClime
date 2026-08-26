import SwiftUI

// MARK: - NotificationsBellButton
//
// Tappable bell with an unread-count badge sourced from the global
// `NotificationCenterStore`. Designed to sit in a screen header (Drive
// / Search), but works anywhere a SwiftUI `View` does.
//
// Tap opens `NotificationsView` as a sheet so the user can scan their
// notifications without losing their place in the underlying screen.

struct NotificationsBellButton: View {
    @ObservedObject private var store: NotificationCenterStore = .shared
    @State private var showSheet = false

    var body: some View {
        Button {
            HapticManager.shared.light()
            showSheet = true
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "bell")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.mcTextPrimary)
                    .frame(width: 40, height: 40)
                    .background(
                        Circle().fill(Color.mcSurface)
                    )
                    .overlay(
                        Circle().stroke(Color.mcDivider.opacity(0.5), lineWidth: 0.5)
                    )
                    .cardShadowLight()

                if store.unreadCount > 0 {
                    Text(badgeText)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(minWidth: 18, minHeight: 18)
                        .padding(.horizontal, 4)
                        .background(
                            Capsule().fill(Color.mcDestructive)
                        )
                        .overlay(
                            Capsule().stroke(Color.mcSurface, lineWidth: 1.5)
                        )
                        .offset(x: 4, y: -4)
                        .accessibilityHidden(true)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.7), value: store.unreadCount)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens notifications")
        .sheet(isPresented: $showSheet) {
            NotificationsView(presentedAsSheet: true)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .onAppear {
            store.refreshUnreadCount()
        }
    }

    /// Caps the visual badge at "9+" so the row layout doesn't shift
    /// when an overzealous user accumulates 100+ unread notifications.
    private var badgeText: String {
        store.unreadCount > 9 ? "9+" : String(store.unreadCount)
    }

    private var accessibilityLabel: String {
        let count = store.unreadCount
        if count == 0 { return "Notifications" }
        if count == 1 { return "Notifications, 1 unread" }
        return "Notifications, \(count) unread"
    }
}

#Preview {
    NotificationsBellButton()
        .padding()
        .background(Color.mcBackground)
}

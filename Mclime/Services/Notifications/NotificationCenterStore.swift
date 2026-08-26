import SwiftUI
import Combine

// MARK: - NotificationCenterStore
//
// App-wide source of truth for the unread-count badge and the most
// recent notifications snapshot. Lives as a `@MainActor` singleton so
// the Drive header (and any future widget) can observe it without
// each surface running its own poll loop.
//
// Refresh strategy:
//   • Cold launch / sign-in    → call `refresh()` once.
//   • App moved to foreground  → `refresh()` again.
//   • Notifications screen     → calls back with `applyAuthoritative()`
//                                so the badge stays in lockstep.
//
// The store does *not* poll on a timer. Push notifications (out of
// scope for the MVP) and active screen interactions are enough to
// keep state fresh; a polling loop would burn battery for marginal
// freshness gain.

@MainActor
final class NotificationCenterStore: ObservableObject {
    static let shared = NotificationCenterStore()

    /// Most recently fetched unread count. The badge reads off this
    /// directly — keep it as the canonical "Is there anything new?"
    /// signal even when `recent` is empty (e.g. before the first list
    /// fetch lands).
    @Published private(set) var unreadCount: Int = 0
    /// Cached snapshot of the most recent list payload. Used to seed
    /// the Notifications screen on first open so it doesn't show a
    /// blank skeleton while the network call lands.
    @Published private(set) var recent: [NotificationDto] = []
    @Published private(set) var lastRefreshedAt: Date?

    private let service: NotificationsService
    /// Inflight refresh task — re-entrant `refresh()` calls coalesce
    /// onto whichever attempt is already running.
    private var inflight: Task<Void, Never>?

    init() {
        self.service = .shared
    }

    init(service: NotificationsService) {
        self.service = service
    }

    /// Fire-and-forget unread-count refresh. Cheap (< 1 KB response)
    /// and safe to call from `onAppear` / scene phase changes.
    func refreshUnreadCount() {
        if inflight != nil { return }
        inflight = Task { [service] in
            defer { self.inflight = nil }
            do {
                let count = try await service.unreadCount()
                self.unreadCount = count
                self.lastRefreshedAt = Date()
            } catch {
                // Stay silent on the badge — a transient blip
                // shouldn't make the app shout.
                #if DEBUG
                print("[NotificationStore] unread refresh failed — \(error.localizedDescription)")
                #endif
            }
        }
    }

    /// Full refresh — list + unread count. Used on cold launch and
    /// when the user opens the notifications screen via deep link.
    func refresh() async {
        do {
            async let listTask = service.list()
            async let countTask = service.unreadCount()
            let (list, count) = try await (listTask, countTask)
            applyAuthoritative(unreadCount: count, notifications: list)
        } catch {
            #if DEBUG
            print("[NotificationStore] refresh failed — \(error.localizedDescription)")
            #endif
        }
    }

    /// Mirrors a fresh server fetch into the store. Called by the
    /// Notifications screen after every successful list / mark-read
    /// roundtrip so the global state stays in lockstep.
    func applyAuthoritative(unreadCount: Int, notifications: [NotificationDto]) {
        self.unreadCount = max(0, unreadCount)
        self.recent = notifications
        self.lastRefreshedAt = Date()
    }

    /// Optimistic single-row mark-read. Decrements the badge locally
    /// without waiting for the network round-trip.
    func markReadLocally(id: String) {
        if let index = recent.firstIndex(where: { $0.id == id }), !recent[index].isRead {
            recent[index] = NotificationDto(
                id: recent[index].id,
                userId: recent[index].userId,
                type: recent[index].type,
                title: recent[index].title,
                message: recent[index].message,
                isRead: true,
                createdAt: recent[index].createdAt,
                readAt: Date(),
                metadata: recent[index].metadata
            )
        }
        if unreadCount > 0 { unreadCount -= 1 }
    }

    /// Wipes local state. Called on sign-out so the next signed-in
    /// user doesn't briefly see the previous account's badge.
    func reset() {
        unreadCount = 0
        recent = []
        lastRefreshedAt = nil
        inflight?.cancel()
        inflight = nil
    }
}

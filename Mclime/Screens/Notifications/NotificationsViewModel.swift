import SwiftUI
import Combine

// MARK: - NotificationsViewModel
//
// Drives the list / mark-read flow for the Notifications screen.
// Mirrors `NotificationCenterStore` so the global unread count stays
// in sync with the user's local mark-read actions.

@MainActor
final class NotificationsViewModel: ObservableObject {
    @Published var notifications: [NotificationDto] = []
    @Published var isLoading: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var errorMessage: String?
    /// Optional server-side type filter ("DocumentProcessed", etc.).
    /// `nil` means "all types".
    @Published var typeFilter: String?

    private let service: NotificationsService
    private let store: NotificationCenterStore

    init() {
        self.service = .shared
        self.store = .shared
    }

    init(service: NotificationsService, store: NotificationCenterStore) {
        self.service = service
        self.store = store
    }

    /// Initial load. Calls in parallel: list + unread count refresh.
    func load() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        await fetch()
        isLoading = false
    }

    /// Pull-to-refresh handler. Doesn't dim the list while running.
    func refresh() async {
        isRefreshing = true
        await fetch()
        isRefreshing = false
    }

    private func fetch() async {
        do {
            async let listTask = service.list(type: typeFilter)
            async let countTask = service.unreadCount()
            let (list, count) = try await (listTask, countTask)
            notifications = list
            store.applyAuthoritative(unreadCount: count, notifications: list)
        } catch {
            #if DEBUG
            print("[NotificationsVM] fetch failed — \(error.localizedDescription)")
            #endif
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Marks a single notification as read. Optimistic — flips the
    /// row in-memory immediately, rolls back on failure.
    func markRead(_ notification: NotificationDto) {
        guard !notification.isRead else { return }
        let id = notification.id
        guard let index = notifications.firstIndex(where: { $0.id == id }) else { return }

        var optimistic = notification
        optimistic = NotificationDto(
            id: notification.id,
            userId: notification.userId,
            type: notification.type,
            title: notification.title,
            message: notification.message,
            isRead: true,
            createdAt: notification.createdAt,
            readAt: Date(),
            metadata: notification.metadata
        )
        notifications[index] = optimistic
        store.markReadLocally(id: id)
        HapticManager.shared.selection()

        Task {
            do {
                try await service.markRead(id: id)
            } catch {
                #if DEBUG
                print("[NotificationsVM] markRead failed — \(error.localizedDescription)")
                #endif

                // Marking-as-read is a low-stakes, optimistic action.
                // A failure here must NOT hijack the screen with the
                // "Couldn't load notifications" alert — loading worked
                // fine. Two cases:
                //
                //  • 404 → the row is already gone server-side (or the
                //    write route differs); leave the optimistic "read"
                //    state in place so the tap still feels like it
                //    worked, and don't alarm the user.
                //  • Any other error (offline, 5xx) → quietly roll the
                //    single row back to unread so a later refresh can
                //    reconcile. Still no blocking alert.
                let statusCode = (error as? APIError)?.statusCode
                if statusCode == 404 || isCancellationError(error) {
                    return
                }
                if let i = notifications.firstIndex(where: { $0.id == id }) {
                    notifications[i] = notification
                }
                store.applyAuthoritative(
                    unreadCount: notifications.filter { !$0.isRead }.count,
                    notifications: notifications
                )
            }
        }
    }

    /// Marks every notification as read. Optimistic; rolls back on
    /// failure (which is rare — this endpoint is idempotent server-side).
    func markAllRead() {
        guard notifications.contains(where: { !$0.isRead }) else { return }
        HapticManager.shared.medium()

        let snapshot = notifications
        notifications = notifications.map { dto in
            guard !dto.isRead else { return dto }
            return NotificationDto(
                id: dto.id,
                userId: dto.userId,
                type: dto.type,
                title: dto.title,
                message: dto.message,
                isRead: true,
                createdAt: dto.createdAt,
                readAt: Date(),
                metadata: dto.metadata
            )
        }
        store.applyAuthoritative(unreadCount: 0, notifications: notifications)

        Task {
            do {
                try await service.markAllRead()
            } catch {
                #if DEBUG
                print("[NotificationsVM] markAllRead failed — \(error.localizedDescription)")
                #endif
                notifications = snapshot
                store.applyAuthoritative(
                    unreadCount: snapshot.filter { !$0.isRead }.count,
                    notifications: snapshot
                )
                errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    /// Filter handler. Re-runs the fetch with the chosen `type`. The
    /// caller is responsible for passing nil to clear.
    func setTypeFilter(_ type: String?) async {
        guard typeFilter != type else { return }
        typeFilter = type
        await load()
    }

    var unreadCount: Int {
        notifications.reduce(0) { $0 + ($1.isRead ? 0 : 1) }
    }
}

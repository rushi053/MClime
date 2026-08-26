import Combine
import SwiftUI

// MARK: - TrashViewModel
//
// Dedicated ViewModel for the Trash surface. Originally these
// operations lived on `DriveViewModel`, which meant the Settings
// → Trash navigation entry had to construct a *fresh* `DriveViewModel`
// just to call `loadTrash` / `restoreDocument` / etc. — and that
// fresh VM had its own empty `documents` array, so optimistic
// restore mutations would clobber the cross-tab cache with a list
// containing only the just-restored doc.
//
// Pulling trash management into its own VM:
//
//   • Removes the bug above (this VM never touches `appState.documents`
//     — restores get reflected in the Drive tab via a notification).
//   • Decouples Settings → Trash from the Drive tab's full VM, so we
//     don't pay the cost of allocating a paged-document VM just to
//     show a list of trashed items.
//   • Stays in sync with Drive-tab move-to-trash actions by observing
//     `AppState.$trashedDocuments`.
//
// Concurrency: `@MainActor` like every other VM in the project. Only
// the Combine pipe needs explicit `.receive(on:)`, which we route to
// the main queue so SwiftUI updates land on the right thread.

@MainActor
final class TrashViewModel: ObservableObject {
    // MARK: - Published state

    @Published private(set) var trashedDocuments: [Document]
    @Published private(set) var isLoading: Bool = false
    @Published private(set) var isRefreshing: Bool = false

    /// Inline error toast surfaced at the top of the Trash screen.
    /// Mirrors the same pattern used by `DriveViewModel.transientError`.
    @Published var transientError: String?

    // MARK: - Dependencies

    private let appState: AppState
    private let documentService: DocumentService
    private var cancellables = Set<AnyCancellable>()

    /// Cap on the trash page size. The trash list isn't paginated in
    /// the UI today; this just bounds the single fetch so a tenant
    /// with thousands of trashed docs doesn't pull the entire history
    /// into memory at once.
    private static let pageSize = 200

    // MARK: - Init

    init(appState: AppState, documentService: DocumentService = .shared) {
        self.appState = appState
        self.documentService = documentService
        // Hydrate from the cross-tab cache so the screen is never
        // momentarily blank — `load()` refreshes from the network
        // immediately after.
        self.trashedDocuments = appState.trashedDocuments

        wireAppStateMirror()
    }

    /// Mirrors the cross-tab cache into our local `trashedDocuments`
    /// so move-to-trash mutations performed elsewhere (e.g. from the
    /// Drive tab's `DriveViewModel`) show up immediately in any open
    /// Trash screen. The equality guard avoids a redundant
    /// `objectWillChange` round-trip when *we* are the source of the
    /// update.
    private func wireAppStateMirror() {
        appState.$trashedDocuments
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newValue in
                guard let self, self.trashedDocuments != newValue else { return }
                self.trashedDocuments = newValue
            }
            .store(in: &cancellables)
    }

    // MARK: - Network

    func load() async {
        isLoading = true
        defer { isLoading = false }
        await fetchTrash()
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        HapticManager.shared.light()
        await fetchTrash()
        isRefreshing = false
    }

    private func fetchTrash() async {
        do {
            let dtos = try await documentService.trash(
                DocumentSearchQuery(limit: Self.pageSize, offset: 0)
            )
            let mapped = dtos.map(Document.init(from:))
            trashedDocuments = mapped
            appState.trashedDocuments = mapped
        } catch {
            handle(error, prefix: "Couldn't load trash")
        }
    }

    // MARK: - Mutations
    //
    // Each mutation is optimistic-with-rollback: we mutate the local
    // array immediately so the UI animates without waiting for the
    // network round-trip, then snap back if the API rejects.

    /// Restore a single document from trash → active list. On success
    /// we post `.driveDocumentsChanged` so any open Drive / Folder VM
    /// refreshes its document list and the restored doc reappears
    /// without the user having to pull-to-refresh.
    func restore(_ document: Document) {
        guard let index = trashedDocuments.firstIndex(where: { $0.id == document.id }) else { return }
        let snapshot = trashedDocuments

        withAnimation {
            trashedDocuments.remove(at: index)
            appState.trashedDocuments = trashedDocuments
        }
        HapticManager.shared.success()

        Task { [documentService] in
            do {
                try await documentService.restore(id: document.id)
                Self.notifyDocumentsChanged()
            } catch {
                withAnimation {
                    trashedDocuments = snapshot
                    appState.trashedDocuments = snapshot
                }
                handle(error, prefix: "Couldn't restore")
                HapticManager.shared.error()
            }
        }
    }

    /// Permanently delete a single document. Doesn't fire the
    /// documents-changed notification — the doc is gone in *both*
    /// active and trash lists, so neither VM has anything to
    /// refresh.
    func permanentlyDelete(_ document: Document) {
        guard let index = trashedDocuments.firstIndex(where: { $0.id == document.id }) else { return }
        let snapshot = trashedDocuments

        withAnimation {
            trashedDocuments.remove(at: index)
            appState.trashedDocuments = trashedDocuments
        }
        HapticManager.shared.medium()

        Task { [documentService] in
            do {
                try await documentService.permanentlyDelete(id: document.id)
            } catch {
                withAnimation {
                    trashedDocuments = snapshot
                    appState.trashedDocuments = snapshot
                }
                handle(error, prefix: "Couldn't delete")
                HapticManager.shared.error()
            }
        }
    }

    /// Empty the entire trash via the bulk-permanent endpoint.
    func emptyTrash() {
        guard !trashedDocuments.isEmpty else { return }
        let snapshot = trashedDocuments
        let ids = snapshot.map(\.id)

        withAnimation {
            trashedDocuments = []
            appState.trashedDocuments = []
        }
        HapticManager.shared.heavy()

        Task { [documentService] in
            do {
                _ = try await documentService.bulkPermanentlyDelete(ids: ids)
            } catch {
                withAnimation {
                    trashedDocuments = snapshot
                    appState.trashedDocuments = snapshot
                }
                handle(error, prefix: "Couldn't empty trash")
                HapticManager.shared.error()
            }
        }
    }

    /// Bulk-restore. Same notification-on-success contract as
    /// `restore(_:)` so the Drive tab picks up the new documents.
    func bulkRestore(ids: [String]) async {
        let removed = trashedDocuments.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let snapshot = trashedDocuments

        withAnimation {
            trashedDocuments.removeAll { ids.contains($0.id) }
            appState.trashedDocuments = trashedDocuments
        }
        HapticManager.shared.success()

        do {
            _ = try await documentService.bulkRestore(ids: removed.map(\.id))
            Self.notifyDocumentsChanged()
        } catch {
            withAnimation {
                trashedDocuments = snapshot
                appState.trashedDocuments = snapshot
            }
            handle(error, prefix: "Couldn't restore \(removed.count) item\(removed.count == 1 ? "" : "s")")
            HapticManager.shared.error()
        }
    }

    /// Bulk permanent delete. Used by the multi-select trash flow.
    func bulkPermanentlyDelete(ids: [String]) async {
        let removed = trashedDocuments.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let snapshot = trashedDocuments

        withAnimation {
            trashedDocuments.removeAll { ids.contains($0.id) }
            appState.trashedDocuments = trashedDocuments
        }
        HapticManager.shared.heavy()

        do {
            _ = try await documentService.bulkPermanentlyDelete(ids: removed.map(\.id))
        } catch {
            withAnimation {
                trashedDocuments = snapshot
                appState.trashedDocuments = snapshot
            }
            handle(error, prefix: "Couldn't delete \(removed.count) item\(removed.count == 1 ? "" : "s")")
            HapticManager.shared.error()
        }
    }

    // MARK: - Notification

    /// Posts the cross-VM "documents list changed" event. Any
    /// `DriveViewModel` / `FolderViewModel` instance subscribed to
    /// `.driveDocumentsChanged` will refresh its list — the right
    /// approach because we (the Trash VM) don't know which folder
    /// the restored docs live in, and we'd rather let the host
    /// VM ask the server than try to splice into its in-memory state.
    private static func notifyDocumentsChanged() {
        NotificationCenter.default.post(
            name: .driveDocumentsChanged,
            object: nil
        )
    }

    // MARK: - Error plumbing

    private func handle(_ error: Error, prefix: String? = nil) {
        // Same reasoning as `DriveViewModel.handle` — pull-to-refresh
        // tasks get torn down by SwiftUI on view churn and surface as
        // `URLError(.cancelled)`. Don't show that to the user.
        if isCancellationError(error) {
            #if DEBUG
            print("[TrashVM] \(prefix ?? "Action") cancelled — swallowed.")
            #endif
            return
        }

        #if DEBUG
        if let apiError = error as? APIError {
            print("[TrashVM] \(prefix ?? "Action") failed — \(apiError.errorDescription ?? "?") (status=\(apiError.statusCode.map(String.init) ?? "n/a"))")
        } else {
            print("[TrashVM] \(prefix ?? "Action") failed — \(error.localizedDescription)")
        }
        #endif

        let message = (error as? APIError)?.errorDescription ?? error.localizedDescription
        let composed = prefix.map { "\($0): \(message)" } ?? message
        transientError = composed

        // Auto-clear after 4s so a stale toast doesn't linger across
        // navigations. The id-equality check guards against clobbering
        // a *newer* toast that landed in the meantime.
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await MainActor.run {
                if self?.transientError == composed {
                    self?.transientError = nil
                }
            }
        }
    }
}

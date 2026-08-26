import SwiftUI
import Combine

// MARK: - DriveViewModel
//
// Drives the Drive tab. Phase 2 wires real network calls behind every
// observable property:
//
//   • `documents`            ← `GET /api/documents/search` (paginated)
//   • `categories`           ← `GET /api/categories`
//   • `appState.storageUsage`← `GET /api/users/me/plan` (refreshed on
//                              every successful list load + pull-down)
//   • Per-document operations route through `DocumentService`.
//   • Documents in `Queued` / `Processing` AI state get a per-id
//     polling task that re-fetches `/api/documents/{id}` until they
//     reach a terminal state (or the user leaves the screen).
//
// Trash management lives in its own `TrashViewModel` — see that file
// for the loadTrash / restore / permanent-delete flows. The Drive
// tab still routes move-to-trash mutations through the shared
// `appState.trashedDocuments` cache so any open `TrashView` reflects
// the change immediately.

@MainActor
final class DriveViewModel: ObservableObject {
    // MARK: - Published state

    @Published var documents: [Document] = []

    /// Folders at root (parentFolderId == nil). Surfaced as a
    /// horizontal scroll section above the document list. Hidden
    /// when empty.
    @Published var rootFolders: [FolderDto] = []

    /// Active categories the tenant has defined. Empty until the
    /// initial load completes; the pill row hides itself when empty.
    @Published var categories: [CategoryDto] = []

    @Published var isLoading: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var isLoadingMore: Bool = false
    @Published var canLoadMore: Bool = false

    @Published var showUploadSheet: Bool = false
    @Published var showTrash: Bool = false
    @Published var documentToDelete: Document?
    @Published var showDeleteConfirm: Bool = false

    /// Inline error message surfaced as a toast at the top of the
    /// view. Auto-clears after a few seconds.
    @Published var transientError: String?

    /// Free-text search filter. Empty string = no filter. Debounced
    /// inside `onChange` at the call site — every keystroke shouldn't
    /// trigger a network round-trip.
    @Published var searchText: String = ""

    @Published var category: DriveCategory = .all
    @Published var sort: DriveSort = .recent
    @Published var statusFilter: DriveStatusFilter = .all
    @Published var fileTypeFilter: DriveFileTypeFilter = .all
    @Published var layout: DriveLayout = .list

    // MARK: - Derived

    var filteredDocuments: [Document] {
        var result = documents

        // Server-side filtering covers the search query and (when a
        // backend category is picked) `categoryId`. The remaining
        // filters here are local refinements layered on top — they
        // narrow the page that's already on-screen rather than
        // re-querying. That keeps scroll position stable while the
        // user toggles facets.

        switch fileTypeFilter {
        case .all: break
        case .pdfs: result = result.filter { $0.fileType == .pdf }
        case .spreadsheets: result = result.filter { $0.fileType == .excel }
        case .images: result = result.filter { $0.fileType == .image }
        case .docs: result = result.filter { $0.fileType == .word }
        }

        switch statusFilter {
        case .all: break
        case .ready: result = result.filter { $0.status == .ready }
        case .processing: result = result.filter { $0.status == .processing }
        case .failed: result = result.filter { $0.status == .failed }
        }

        switch sort {
        case .recent:
            result.sort { $0.uploadedAt > $1.uploadedAt }
        case .oldest:
            result.sort { $0.uploadedAt < $1.uploadedAt }
        case .nameAZ:
            result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .nameZA:
            result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
        case .largest:
            result.sort { $0.fileSize > $1.fileSize }
        case .smallest:
            result.sort { $0.fileSize < $1.fileSize }
        }

        return result
    }

    // MARK: - Dependencies

    private let documentService: DocumentService
    private let folderService: FolderService
    private let categoriesService: CategoriesService
    private let profileService: ProfileService
    private let appState: AppState

    // MARK: - Pagination state

    private static let pageSize = 50
    private var currentOffset: Int = 0

    // MARK: - Polling state
    //
    // One Task per in-flight document. Keyed by id so we don't spawn
    // duplicates if the same doc shows up in successive list pages.
    private var pollingTasks: [String: Task<Void, Never>] = [:]

    /// Combine subscriptions kept alive for the VM's lifetime. The
    /// only subscription today is the `.driveDocumentsChanged`
    /// observer that fires after a successful trash restore so we
    /// can refresh the active list — see `wireExternalChangeObserver`.
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init / deinit

    init(appState: AppState) {
        self.appState = appState
        self.documentService = .shared
        self.folderService = .shared
        self.categoriesService = .shared
        self.profileService = .shared
        wireExternalChangeObserver()
    }

    /// Test/preview-friendly initializer.
    init(
        appState: AppState,
        documentService: DocumentService,
        folderService: FolderService,
        categoriesService: CategoriesService,
        profileService: ProfileService
    ) {
        self.appState = appState
        self.documentService = documentService
        self.folderService = folderService
        self.categoriesService = categoriesService
        self.profileService = profileService
        wireExternalChangeObserver()
    }

    /// Listens for cross-VM "documents may have changed" events
    /// (currently only fired by `TrashViewModel` after a successful
    /// restore) and refreshes our list from the server. We refresh
    /// rather than splice because the trash VM doesn't know which
    /// folder a restored doc belongs to — the server is the only
    /// authoritative answer.
    private func wireExternalChangeObserver() {
        NotificationCenter.default
            .publisher(for: .driveDocumentsChanged)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                Task { @MainActor [weak self] in
                    guard let self, !self.isRefreshing, !self.isLoading else { return }
                    await self.loadFirstPage()
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Initial / refresh load

    /// First load when the view appears. Skipped if we already have
    /// data (e.g. user just toggled tabs and came back).
    func loadIfNeeded() async {
        guard documents.isEmpty, !isLoading else { return }
        await initialLoad()
    }

    /// Pull-to-refresh handler. Resets offset and re-pulls page 1
    /// alongside the storage card / categories / folders.
    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        HapticManager.shared.light()

        async let docs: () = loadFirstPage()
        async let cats: () = loadCategories()
        async let plan: () = refreshStorage()
        async let folders: () = loadRootFolders()
        _ = await (docs, cats, plan, folders)

        isRefreshing = false
    }

    /// Used by the initial load. Runs everything in parallel so the
    /// UI shows up as fast as possible — the user doesn't see a
    /// blocking spinner waiting for, say, categories.
    private func initialLoad() async {
        isLoading = true
        async let docs: () = loadFirstPage()
        async let cats: () = loadCategories()
        async let plan: () = refreshStorage()
        async let folders: () = loadRootFolders()
        _ = await (docs, cats, plan, folders)
        isLoading = false
    }

    // MARK: - List

    private func loadFirstPage() async {
        currentOffset = 0
        let query = buildSearchQuery(offset: 0)
        do {
            let dtos = try await documentService.search(query)
            applyPage(dtos, replace: true)
        } catch {
            handle(error)
        }
    }

    /// Called by the row-appearance handler when the user scrolls
    /// near the end of the current page.
    func loadMoreIfNeeded(currentDocument: Document) async {
        guard canLoadMore, !isLoadingMore else { return }
        // Only fire when the *visually last* document appears.
        guard documents.last?.id == currentDocument.id else { return }

        isLoadingMore = true
        let nextOffset = currentOffset + Self.pageSize
        let query = buildSearchQuery(offset: nextOffset)
        do {
            let dtos = try await documentService.search(query)
            applyPage(dtos, replace: false)
            currentOffset = nextOffset
        } catch {
            handle(error)
        }
        isLoadingMore = false
    }

    /// Builds a `DocumentSearchQuery` from the current view-model
    /// filters. The search query / categoryId go to the backend; the
    /// status + file-type facets stay client-side because they read
    /// fields the search endpoint doesn't expose as filters.
    private func buildSearchQuery(offset: Int) -> DocumentSearchQuery {
        DocumentSearchQuery(
            query: searchText.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            contentType: nil,
            categoryId: categoryIdForCurrentPill,
            from: nil,
            to: nil,
            limit: Self.pageSize,
            offset: offset
        )
    }

    /// Maps the selected pill back to a backend category id (when the
    /// pill came from the API). The hardcoded `.all` and any
    /// hardcoded fallback values produce `nil`, which the server
    /// treats as "no filter".
    private var categoryIdForCurrentPill: String? {
        guard category != .all else { return nil }
        return categories.first { $0.name == category.rawValue }?.id
    }

    private func applyPage(_ dtos: [DocumentMetadataDto], replace: Bool) {
        let mapped = dtos.map(Document.init(from:))
        canLoadMore = dtos.count >= Self.pageSize

        withAnimation(.easeInOut(duration: 0.2)) {
            if replace {
                documents = mapped
            } else {
                // De-dupe by id — paginated APIs occasionally repeat
                // a row at the page boundary if the underlying set
                // changes mid-scroll.
                let existingIds = Set(documents.map(\.id))
                let new = mapped.filter { !existingIds.contains($0.id) }
                documents.append(contentsOf: new)
            }
            appState.documents = documents
        }

        // Reconcile polling tasks against what's now on screen.
        scheduleAIPolling(for: mapped)
    }

    // MARK: - Categories

    private func loadCategories() async {
        do {
            let cats = try await categoriesService.list()
            self.categories = cats
        } catch {
            // A failed or (very commonly) cancelled refresh must NOT
            // blank the category pills — that makes the row collapse
            // and the screen "jump". Keep whatever we already had;
            // only a successful response above replaces the list.
            #if DEBUG
            if !isCancellationError(error) {
                print("[DriveVM] categories load failed — \(error.localizedDescription)")
            }
            #endif
        }
    }

    // MARK: - Storage

    private func refreshStorage() async {
        do {
            let plan = try await profileService.getPlan()
            appState.storageUsage = StorageUsage(from: plan)
        } catch {
            // Stale storage card is fine — leave whatever we had.
        }
    }

    // MARK: - Rename

    /// Optimistic rename: update the in-memory model immediately,
    /// fire the API call, roll back on failure.
    func renameDocument(_ document: Document, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != document.title else { return }

        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        let original = documents[index]

        withAnimation(.easeInOut(duration: 0.2)) {
            documents[index].title = trimmed
            appState.documents = documents
        }
        HapticManager.shared.success()

        Task {
            do {
                _ = try await documentService.rename(id: document.id, to: trimmed)
            } catch {
                // Roll back.
                if let i = documents.firstIndex(where: { $0.id == original.id }) {
                    documents[i] = original
                    appState.documents = documents
                }
                handle(error, prefix: "Couldn't rename")
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Trash / Delete

    func confirmDelete(_ document: Document) {
        documentToDelete = document
        showDeleteConfirm = true
        HapticManager.shared.medium()
    }

    /// Optimistically removes the document from the active list and
    /// folds it into the cross-tab trash cache (`appState.trashedDocuments`)
    /// so any open `TrashView` picks it up via its `appState.$trashedDocuments`
    /// subscription. Fires the API call; rolls back on failure.
    func deleteDocument(_ document: Document) {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        let removed = documents[index]

        withAnimation {
            documents.remove(at: index)
            appState.trashedDocuments.insert(removed, at: 0)
            appState.documents = documents
        }
        HapticManager.shared.success()

        Task {
            do {
                try await documentService.moveToTrash(id: document.id)
            } catch {
                withAnimation {
                    if !documents.contains(where: { $0.id == removed.id }) {
                        let safeIndex = min(index, documents.count)
                        documents.insert(removed, at: safeIndex)
                    }
                    appState.trashedDocuments.removeAll { $0.id == removed.id }
                    appState.documents = documents
                }
                handle(error, prefix: "Couldn't move to trash")
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Star / Unstar

    /// Toggle the starred state for a document. Optimistic with
    /// rollback on failure.
    func toggleStar(_ document: Document) {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        let wasStarred = documents[index].isStarred

        documents[index].isStarred.toggle()
        appState.documents = documents
        HapticManager.shared.light()

        Task {
            do {
                if wasStarred {
                    try await documentService.unstar(id: document.id)
                } else {
                    try await documentService.star(id: document.id)
                }
            } catch {
                if let i = documents.firstIndex(where: { $0.id == document.id }) {
                    documents[i].isStarred = wasStarred
                    appState.documents = documents
                }
                handle(error, prefix: wasStarred ? "Couldn't unstar" : "Couldn't star")
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Bulk document operations
    //
    // The selection-mode UI in Drive / Folder Detail / Trash funnels
    // through these. Each is optimistic with rollback so the list
    // animates immediately; on failure we restore the snapshot and
    // surface the API message via `transientError`.
    //
    // The server has true bulk endpoints for trash / restore /
    // permanent-delete. Move + star don't, so those fan out into
    // parallel single-document calls and aggregate results.

    /// Bulk move-to-trash. Snapshots the affected rows, removes them
    /// from `documents`, and inserts them at the head of the
    /// cross-tab trash cache so any open `TrashView` reflects the
    /// change. Rolls back on failure.
    func bulkMoveToTrash(ids: [String]) async {
        let removed = documents.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        let snapshotDocuments = documents
        let snapshotTrashed = appState.trashedDocuments

        withAnimation {
            documents.removeAll { ids.contains($0.id) }
            appState.trashedDocuments.insert(contentsOf: removed, at: 0)
            appState.documents = documents
        }
        HapticManager.shared.success()

        do {
            _ = try await documentService.bulkTrash(ids: removed.map(\.id))
        } catch {
            withAnimation {
                documents = snapshotDocuments
                appState.documents = snapshotDocuments
                appState.trashedDocuments = snapshotTrashed
            }
            handle(error, prefix: "Couldn't move \(removed.count) item\(removed.count == 1 ? "" : "s") to trash")
            HapticManager.shared.error()
        }
    }

    /// Fan-out move. The server doesn't expose a bulk move endpoint,
    /// so we issue parallel `move` calls and tally any failures. The
    /// affected rows disappear from the visible list immediately;
    /// any that fail are re-inserted via a refetch.
    func bulkMoveDocuments(ids: [String], toFolder folderId: String?) async {
        let snapshot = documents
        let toMove = documents.filter { ids.contains($0.id) }
        guard !toMove.isEmpty else { return }

        withAnimation {
            documents.removeAll { ids.contains($0.id) }
            appState.documents = documents
        }
        HapticManager.shared.success()

        var failures: [Error] = []
        await withTaskGroup(of: Error?.self) { [documentService] group in
            for id in toMove.map(\.id) {
                group.addTask {
                    do {
                        try await documentService.move(id: id, toFolder: folderId)
                        return nil
                    } catch {
                        return error
                    }
                }
            }
            for await result in group {
                if let result { failures.append(result) }
            }
        }

        if !failures.isEmpty {
            // Anything we failed to move is still on the server in the
            // old folder. Re-fetch page 1 to recover the canonical
            // ordering rather than guessing what's where.
            await loadFirstPage()
            handle(failures.first!, prefix: failures.count == toMove.count
                   ? "Couldn't move \(toMove.count) item\(toMove.count == 1 ? "" : "s")"
                   : "\(failures.count) of \(toMove.count) move\(toMove.count == 1 ? "" : "s") failed")
            HapticManager.shared.error()
        } else {
            // Optimistic state already correct; nothing more to do.
            _ = snapshot
        }
    }

    /// Fan-out bulk star / unstar. Optimistically toggles every row
    /// to the target state; rolls back any individual failure.
    func bulkSetStarred(ids: [String], starred: Bool) async {
        let affectedIndexes: [(Int, Bool)] = documents.enumerated().compactMap { idx, doc in
            ids.contains(doc.id) ? (idx, doc.isStarred) : nil
        }
        guard !affectedIndexes.isEmpty else { return }

        for (idx, _) in affectedIndexes {
            documents[idx].isStarred = starred
        }
        appState.documents = documents
        HapticManager.shared.light()

        var failures: [String: Bool] = [:]
        await withTaskGroup(of: (String, Bool, Error?).self) { [documentService] group in
            for (idx, _) in affectedIndexes {
                let id = documents[idx].id
                group.addTask {
                    do {
                        if starred {
                            try await documentService.star(id: id)
                        } else {
                            try await documentService.unstar(id: id)
                        }
                        return (id, true, nil)
                    } catch {
                        return (id, false, error)
                    }
                }
            }
            for await (id, ok, error) in group {
                if !ok, let _ = error { failures[id] = true }
            }
        }

        if !failures.isEmpty {
            // Restore the original starred state for anything that
            // didn't make it through. Indexes can shift if the list
            // mutated underneath us, so resolve back by id.
            for (originalIdx, originalStarred) in affectedIndexes {
                guard documents.indices.contains(originalIdx) else { continue }
                let id = documents[originalIdx].id
                if failures[id] == true {
                    documents[originalIdx].isStarred = originalStarred
                }
            }
            appState.documents = documents
            handle(
                APIError.invalidRequest("Couldn't update \(failures.count) item\(failures.count == 1 ? "" : "s")"),
                prefix: starred ? "Star failed" : "Unstar failed"
            )
            HapticManager.shared.error()
        }
    }

    // MARK: - AI processing recovery

    /// Asks the server to re-run AI ingestion on a previously-failed
    /// document (`POST /api/ai-processing/{id}/manual-retry`).
    /// Optimistically flips the doc to `.queued` and starts polling
    /// so the spinner appears immediately; rolls back on failure.
    func retryAIProcessing(_ document: Document) {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        let snapshot = documents[index]

        documents[index].aiProcessingStatus = .queued
        appState.documents = documents
        HapticManager.shared.medium()

        // Kick the polling loop now so the row reflects "Processing"
        // even before the network call returns.
        startPolling(documentId: document.id)

        Task { [documentService] in
            do {
                _ = try await documentService.retryAIProcessing(documentId: document.id)
            } catch {
                if let i = documents.firstIndex(where: { $0.id == document.id }) {
                    documents[i] = snapshot
                    appState.documents = documents
                }
                pollingTasks[document.id]?.cancel()
                pollingTasks[document.id] = nil
                handle(error, prefix: "Couldn't retry processing")
                HapticManager.shared.error()
            }
        }
    }

    /// Pulls the human-readable failure reason for a stuck document.
    /// Returned as a string so the caller can put it in a sheet or
    /// alert without needing to know the response shape.
    func aiFailureReason(for document: Document) async -> String? {
        do {
            return try await documentService.aiFailureReason(documentId: document.id)
        } catch {
            #if DEBUG
            print("[DriveVM] failure-reason fetch failed — \(error.localizedDescription)")
            #endif
            return nil
        }
    }

    // MARK: - AI processing polling

    /// Looks at every document in the supplied batch and ensures we
    /// have a polling task running for any that's still in flight.
    /// Tasks self-terminate when the doc reaches a terminal state.
    private func scheduleAIPolling(for batch: [Document]) {
        for doc in batch where doc.isAIInFlight {
            startPolling(documentId: doc.id)
        }
    }

    private func startPolling(documentId: String) {
        // Already polling — don't double up.
        guard pollingTasks[documentId] == nil else { return }

        let task = Task { [weak self] in
            // Five-second cadence is enough to feel live on screen
            // without hammering the API. Cap polling at ~3 minutes
            // so a stuck document doesn't keep us churning forever.
            let intervalNs: UInt64 = 5_000_000_000
            let maxAttempts = 36

            for _ in 0..<maxAttempts {
                try? await Task.sleep(nanoseconds: intervalNs)
                if Task.isCancelled { return }
                guard let self else { return }

                do {
                    let dto = try await self.documentService.get(id: documentId)
                    let updated = Document(from: dto)

                    if let index = self.documents.firstIndex(where: { $0.id == documentId }) {
                        self.documents[index] = updated
                        self.appState.documents = self.documents
                    }

                    if !updated.isAIInFlight {
                        // Reached terminal state — stop polling.
                        self.pollingTasks[documentId] = nil
                        return
                    }
                } catch {
                    // Transient failure — keep trying. A 404 likely
                    // means the doc was deleted; bail in that case.
                    if let api = error as? APIError, api.statusCode == 404 {
                        self.pollingTasks[documentId] = nil
                        return
                    }
                }
            }
            // Hit the attempt cap — let it go; user can pull-down
            // to refresh.
            self?.pollingTasks[documentId] = nil
        }
        pollingTasks[documentId] = task
    }

    /// Cancels every polling task. Called by the view's `onDisappear`
    /// when the user navigates away from the Drive tab.
    func stopAllPolling() {
        for task in pollingTasks.values { task.cancel() }
        pollingTasks.removeAll()
    }

    // MARK: - Search-text reactor

    /// Re-runs the first page query with the current `searchText`.
    /// Call this after debouncing user input.
    func applySearchText() async {
        await loadFirstPage()
    }

    /// Reapply when the category pill changes.
    func applyCategoryChange() async {
        await loadFirstPage()
    }

    // MARK: - Root folders

    /// Loads folders at root (parentFolderId == nil). Surface as the
    /// "Folders" section on the Drive home view. Failure is silent
    /// (we just don't show the section).
    func loadRootFolders() async {
        do {
            let folders = try await folderService.listFolders(parentFolderId: nil)
            self.rootFolders = folders.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        } catch {
            // Same reasoning as `loadCategories`: don't wipe the
            // Folders section on a failed/cancelled refresh, or it
            // flickers out and the layout jumps. Keep the last good
            // list; a successful response replaces it.
            #if DEBUG
            if !isCancellationError(error) {
                print("[DriveVM] folders load failed — \(error.localizedDescription)")
            }
            #endif
        }
    }

    /// Optimistically inserts a placeholder folder, then fires the
    /// API call. On success the placeholder is replaced with the
    /// real DTO returned by the server (so we get its id, timestamps,
    /// etc.). On failure the placeholder is removed.
    func createRootFolder(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        do {
            let newId = try await folderService.create(name: trimmed, parentFolderId: nil)
            // We have the id but not the full DTO; refresh the list
            // to pick up the canonical record.
            await loadRootFolders()
            HapticManager.shared.success()
            _ = newId
        } catch {
            handle(error, prefix: "Couldn't create folder")
            HapticManager.shared.error()
        }
    }

    /// Rename a root folder. Optimistic with rollback.
    func renameRootFolder(_ folder: FolderDto, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != folder.name else { return }

        guard let index = rootFolders.firstIndex(where: { $0.id == folder.id }) else { return }
        let original = rootFolders[index]
        var updated = original
        updated = FolderDto(
            id: original.id,
            name: trimmed,
            parentFolderId: original.parentFolderId,
            createdAt: original.createdAt,
            updatedAt: Date(),
            itemCount: original.itemCount
        )

        withAnimation(.easeInOut(duration: 0.2)) {
            rootFolders[index] = updated
        }
        HapticManager.shared.success()

        Task {
            do {
                _ = try await folderService.rename(id: folder.id, to: trimmed)
            } catch {
                if let i = rootFolders.firstIndex(where: { $0.id == folder.id }) {
                    rootFolders[i] = original
                }
                handle(error, prefix: "Couldn't rename folder")
                HapticManager.shared.error()
            }
        }
    }

    /// Delete a root folder. The server enforces that the folder is
    /// empty; if not, we surface the message verbatim.
    func deleteRootFolder(_ folder: FolderDto) {
        guard let index = rootFolders.firstIndex(where: { $0.id == folder.id }) else { return }
        let original = rootFolders[index]

        _ = withAnimation {
            rootFolders.remove(at: index)
        }
        HapticManager.shared.medium()

        Task {
            do {
                _ = try await folderService.delete(id: folder.id)
            } catch {
                withAnimation {
                    let safe = min(index, rootFolders.count)
                    rootFolders.insert(original, at: safe)
                }
                handle(error, prefix: "Couldn't delete folder")
                HapticManager.shared.error()
            }
        }
    }

    /// Move a root folder under another folder (or back to root).
    /// Optimistically removes from the root list when moving away;
    /// on failure we re-fetch the list to recover.
    func moveRootFolder(_ folder: FolderDto, toParent newParentId: String?) {
        // Moving from root → root is a no-op.
        guard newParentId != folder.parentFolderId else { return }

        let snapshot = rootFolders

        withAnimation {
            rootFolders.removeAll { $0.id == folder.id }
        }
        HapticManager.shared.medium()

        Task {
            do {
                _ = try await folderService.move(id: folder.id, toParent: newParentId)
                // If the new parent was also nil (back to root) we'd
                // need to re-add — re-fetch keeps the state simple.
                await loadRootFolders()
            } catch {
                rootFolders = snapshot
                handle(error, prefix: "Couldn't move folder")
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Document-to-folder move

    /// Move a document into a target folder (or back to root via nil).
    /// Optimistically removes from the visible list; on failure we
    /// re-fetch to recover position.
    func moveDocument(_ document: Document, toFolder folderId: String?) {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        let snapshot = documents

        withAnimation {
            documents.remove(at: index)
            appState.documents = documents
        }
        HapticManager.shared.success()

        Task {
            do {
                try await documentService.move(id: document.id, toFolder: folderId)
            } catch {
                documents = snapshot
                appState.documents = snapshot
                handle(error, prefix: "Couldn't move document")
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Error plumbing

    private func handle(_ error: Error, prefix: String? = nil) {
        // Cancellation is not a real failure — SwiftUI commonly tears
        // down `.refreshable` / `.task` work mid-flight (view rebuild,
        // tab switch, scroll-driven cancellation) and the request
        // surfaces as `URLError(.cancelled)`. Showing "Request was
        // cancelled." to the user every time they pull-to-refresh is
        // misleading, so we swallow it silently here.
        if isCancellationError(error) {
            #if DEBUG
            print("[DriveVM] \(prefix ?? "Action") cancelled — swallowed.")
            #endif
            return
        }

        #if DEBUG
        if let apiError = error as? APIError {
            print("[DriveVM] \(prefix ?? "Action") failed — \(apiError.errorDescription ?? "?") (status=\(apiError.statusCode.map(String.init) ?? "n/a"))")
        } else {
            print("[DriveVM] \(prefix ?? "Action") failed — \(error.localizedDescription)")
        }
        #endif
        handleInternal(error, prefix: prefix)
    }

    private func handleInternal(_ error: Error, prefix: String? = nil) {
        let message = (error as? APIError)?.errorDescription ?? error.localizedDescription
        let composed = prefix.map { "\($0): \(message)" } ?? message
        transientError = composed

        // Auto-clear after 4 seconds so a stale toast doesn't linger.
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

// MARK: - Helpers

private extension String {
    /// Returns `nil` if the string is empty after the existing trim.
    /// Used inside `buildSearchQuery` to avoid sending `?query=`.
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }
}

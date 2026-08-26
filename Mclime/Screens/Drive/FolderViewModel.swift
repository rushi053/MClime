import SwiftUI
import Combine

// MARK: - FolderViewModel
//
// Drives a single `FolderDetailView`. Mirrors `DriveViewModel`'s
// document-operation API (rename / star / trash / move) so the
// `DocumentRow` UI inside a folder can use the same callback shapes,
// but routes its list query through `/api/documents/folders/{id}/contents`
// rather than `/api/documents/search`.
//
// Each navigated folder gets its own instance — the screens stack and
// each one keeps its own pagination + polling state, which makes back
// navigation feel instant (the prior page is already loaded).

@MainActor
final class FolderViewModel: ObservableObject {
    // MARK: - Published

    let folder: FolderDto

    /// Heterogeneous wire shape — a single page can mix folders and
    /// documents in any order. The view splits this into two
    /// sections at render time via `subfolders` / `documents`.
    @Published var contents: [FolderContentsItem] = []

    @Published var isLoading: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var isLoadingMore: Bool = false
    @Published var canLoadMore: Bool = false
    @Published var transientError: String?

    // Document-action sheets driven by the same patterns as DriveVM.
    @Published var documentToDelete: Document?
    @Published var showDeleteConfirm: Bool = false

    // Folder-action sheets.
    @Published var folderToDelete: FolderDto?
    @Published var showFolderDeleteConfirm: Bool = false
    @Published var showCreateFolderDialog: Bool = false
    @Published var folderToRename: FolderDto?
    @Published var showFolderRenameAlert: Bool = false

    // MARK: - Derived

    var subfolders: [FolderDto] {
        contents.compactMap {
            if case .folder(let f) = $0 { return f }
            return nil
        }
    }

    var documents: [Document] {
        contents.compactMap {
            if case .document(let dto) = $0 { return Document(from: dto) }
            return nil
        }
    }

    // MARK: - Dependencies

    private let documentService: DocumentService
    private let folderService: FolderService

    // MARK: - Pagination + polling

    private static let pageSize = 50
    private var currentOffset: Int = 0
    private var pollingTasks: [String: Task<Void, Never>] = [:]
    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init

    init(folder: FolderDto) {
        self.folder = folder
        self.documentService = .shared
        self.folderService = .shared
        wireExternalChangeObserver()
    }

    init(
        folder: FolderDto,
        documentService: DocumentService,
        folderService: FolderService
    ) {
        self.folder = folder
        self.documentService = documentService
        self.folderService = folderService
        wireExternalChangeObserver()
    }

    /// Refresh this folder's contents when something outside the
    /// folder VM mutates the active document set — currently only
    /// fired by `TrashViewModel` after a successful restore. We
    /// always refresh because the trash VM has no way to know
    /// whether the restored doc lives in *this* folder; the server
    /// will tell us via the next `listContents` call.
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

    // MARK: - Load

    func loadIfNeeded() async {
        guard contents.isEmpty, !isLoading else { return }
        isLoading = true
        await loadFirstPage()
        isLoading = false
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        HapticManager.shared.light()
        await loadFirstPage()
        isRefreshing = false
    }

    private func loadFirstPage() async {
        currentOffset = 0
        do {
            let items = try await folderService.listContents(
                folderId: folder.id,
                limit: Self.pageSize,
                offset: 0
            )
            applyPage(items, replace: true)
        } catch {
            handle(error, prefix: "Couldn't open folder")
        }
    }

    func loadMoreIfNeeded(currentItemId: String) async {
        guard canLoadMore, !isLoadingMore else { return }
        guard contents.last?.id == currentItemId else { return }

        isLoadingMore = true
        let nextOffset = currentOffset + Self.pageSize
        do {
            let items = try await folderService.listContents(
                folderId: folder.id,
                limit: Self.pageSize,
                offset: nextOffset
            )
            applyPage(items, replace: false)
            currentOffset = nextOffset
        } catch {
            handle(error)
        }
        isLoadingMore = false
    }

    private func applyPage(_ items: [FolderContentsItem], replace: Bool) {
        canLoadMore = items.count >= Self.pageSize

        withAnimation(.easeInOut(duration: 0.2)) {
            if replace {
                contents = items
            } else {
                let existingIds = Set(contents.map(\.id))
                let new = items.filter { !existingIds.contains($0.id) }
                contents.append(contentsOf: new)
            }
        }

        scheduleAIPolling(for: documents)
    }

    // MARK: - Document operations

    /// Optimistic rename + rollback. Mirrors `DriveViewModel`.
    func renameDocument(_ document: Document, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != document.title else { return }

        guard let index = contents.firstIndex(where: { $0.id == document.id }),
              case .document(var dto) = contents[index] else { return }
        let original = dto

        dto = DocumentMetadataDto(
            id: dto.id,
            ownerUserId: dto.ownerUserId,
            title: trimmed,
            originalFileName: dto.originalFileName,
            contentType: dto.contentType,
            fileSize: dto.fileSize,
            storagePath: dto.storagePath,
            uploadedBy: dto.uploadedBy,
            uploadedAt: dto.uploadedAt,
            isStarred: dto.isStarred,
            status: dto.status,
            thumbnailUrl: dto.thumbnailUrl,
            thumbnailStatus: dto.thumbnailStatus,
            aiProcessingStatus: dto.aiProcessingStatus,
            categories: dto.categories
        )
        contents[index] = .document(dto)
        HapticManager.shared.success()

        Task {
            do {
                _ = try await documentService.rename(id: document.id, to: trimmed)
            } catch {
                if let i = contents.firstIndex(where: { $0.id == document.id }) {
                    contents[i] = .document(original)
                }
                handle(error, prefix: "Couldn't rename")
                HapticManager.shared.error()
            }
        }
    }

    func toggleStar(_ document: Document) {
        guard let index = contents.firstIndex(where: { $0.id == document.id }),
              case .document(let dto) = contents[index] else { return }
        let wasStarred = dto.isStarred

        let toggled = DocumentMetadataDto(
            id: dto.id,
            ownerUserId: dto.ownerUserId,
            title: dto.title,
            originalFileName: dto.originalFileName,
            contentType: dto.contentType,
            fileSize: dto.fileSize,
            storagePath: dto.storagePath,
            uploadedBy: dto.uploadedBy,
            uploadedAt: dto.uploadedAt,
            isStarred: !wasStarred,
            status: dto.status,
            thumbnailUrl: dto.thumbnailUrl,
            thumbnailStatus: dto.thumbnailStatus,
            aiProcessingStatus: dto.aiProcessingStatus,
            categories: dto.categories
        )
        contents[index] = .document(toggled)
        HapticManager.shared.light()

        Task {
            do {
                if wasStarred {
                    try await documentService.unstar(id: document.id)
                } else {
                    try await documentService.star(id: document.id)
                }
            } catch {
                if let i = contents.firstIndex(where: { $0.id == document.id }) {
                    contents[i] = .document(dto)
                }
                handle(error, prefix: wasStarred ? "Couldn't unstar" : "Couldn't star")
                HapticManager.shared.error()
            }
        }
    }

    func confirmDelete(_ document: Document) {
        documentToDelete = document
        showDeleteConfirm = true
        HapticManager.shared.medium()
    }

    func deleteDocument(_ document: Document) {
        guard let index = contents.firstIndex(where: { $0.id == document.id }) else { return }
        let removed = contents[index]

        _ = withAnimation {
            contents.remove(at: index)
        }
        HapticManager.shared.success()

        Task {
            do {
                try await documentService.moveToTrash(id: document.id)
            } catch {
                withAnimation {
                    let safe = min(index, contents.count)
                    contents.insert(removed, at: safe)
                }
                handle(error, prefix: "Couldn't move to trash")
                HapticManager.shared.error()
            }
        }
    }

    /// Move a document out of (or further into) the current folder.
    /// `nil` = back to root.
    func moveDocument(_ document: Document, toFolder folderId: String?) {
        // Same-folder is a no-op.
        guard folderId != folder.id else { return }

        guard let index = contents.firstIndex(where: { $0.id == document.id }) else { return }
        let removed = contents[index]

        _ = withAnimation {
            contents.remove(at: index)
        }
        HapticManager.shared.success()

        Task {
            do {
                try await documentService.move(id: document.id, toFolder: folderId)
            } catch {
                withAnimation {
                    let safe = min(index, contents.count)
                    contents.insert(removed, at: safe)
                }
                handle(error, prefix: "Couldn't move document")
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Folder operations

    func createSubfolder(name: String) async {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        do {
            _ = try await folderService.create(name: trimmed, parentFolderId: folder.id)
            await loadFirstPage()
            HapticManager.shared.success()
        } catch {
            handle(error, prefix: "Couldn't create folder")
            HapticManager.shared.error()
        }
    }

    func renameSubfolder(_ subfolder: FolderDto, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != subfolder.name else { return }

        guard let index = contents.firstIndex(where: { $0.id == subfolder.id }),
              case .folder = contents[index] else { return }

        let updated = FolderDto(
            id: subfolder.id,
            name: trimmed,
            parentFolderId: subfolder.parentFolderId,
            createdAt: subfolder.createdAt,
            updatedAt: Date(),
            itemCount: subfolder.itemCount
        )
        contents[index] = .folder(updated)
        HapticManager.shared.success()

        Task {
            do {
                _ = try await folderService.rename(id: subfolder.id, to: trimmed)
            } catch {
                if let i = contents.firstIndex(where: { $0.id == subfolder.id }) {
                    contents[i] = .folder(subfolder)
                }
                handle(error, prefix: "Couldn't rename folder")
                HapticManager.shared.error()
            }
        }
    }

    func confirmDeleteFolder(_ subfolder: FolderDto) {
        folderToDelete = subfolder
        showFolderDeleteConfirm = true
        HapticManager.shared.medium()
    }

    func deleteSubfolder(_ subfolder: FolderDto) {
        guard let index = contents.firstIndex(where: { $0.id == subfolder.id }) else { return }
        let removed = contents[index]

        _ = withAnimation {
            contents.remove(at: index)
        }
        HapticManager.shared.medium()

        Task {
            do {
                _ = try await folderService.delete(id: subfolder.id)
            } catch {
                withAnimation {
                    let safe = min(index, contents.count)
                    contents.insert(removed, at: safe)
                }
                handle(error, prefix: "Couldn't delete folder")
                HapticManager.shared.error()
            }
        }
    }

    /// Move a subfolder under a different parent (or back to root).
    func moveSubfolder(_ subfolder: FolderDto, toParent newParentId: String?) {
        // Moving into self / current parent are no-ops.
        guard newParentId != subfolder.parentFolderId else { return }
        guard newParentId != subfolder.id else { return }

        guard let index = contents.firstIndex(where: { $0.id == subfolder.id }) else { return }
        let removed = contents[index]

        _ = withAnimation {
            contents.remove(at: index)
        }
        HapticManager.shared.medium()

        Task {
            do {
                _ = try await folderService.move(id: subfolder.id, toParent: newParentId)
            } catch {
                withAnimation {
                    let safe = min(index, contents.count)
                    contents.insert(removed, at: safe)
                }
                handle(error, prefix: "Couldn't move folder")
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Bulk document operations
    //
    // Selection-mode entry point inside a folder. Only documents are
    // selectable in v1 — folders are filtered out at the call site.
    //
    // The optimistic state lives on `contents` (the heterogeneous
    // wire shape); we snapshot the whole array on entry and restore
    // it on failure, which is simpler than trying to splice individual
    // .document entries back in at their original indexes.

    /// Remove the affected documents from `contents` immediately and
    /// fire the bulk-trash endpoint. On failure, restore the snapshot.
    func bulkMoveToTrash(ids: [String]) async {
        let snapshot = contents
        let toTrash = Set(ids).intersection(documentIdsInContents)
        guard !toTrash.isEmpty else { return }

        withAnimation {
            contents.removeAll {
                if case .document(let dto) = $0 { return toTrash.contains(dto.id) }
                return false
            }
        }
        HapticManager.shared.success()

        do {
            _ = try await documentService.bulkTrash(ids: Array(toTrash))
        } catch {
            withAnimation { contents = snapshot }
            handle(error, prefix: "Couldn't move \(toTrash.count) item\(toTrash.count == 1 ? "" : "s") to trash")
            HapticManager.shared.error()
        }
    }

    /// Fan-out move. Same pattern as `DriveViewModel.bulkMoveDocuments` —
    /// no bulk move endpoint exists, so we issue parallel single-id
    /// calls and re-fetch on partial failure.
    func bulkMoveDocuments(ids: [String], toFolder folderId: String?) async {
        // Moving everything into the current folder would be a no-op;
        // skip outright so we don't churn the network.
        guard folderId != folder.id else { return }

        let snapshot = contents
        let toMove = Set(ids).intersection(documentIdsInContents)
        guard !toMove.isEmpty else { return }

        withAnimation {
            contents.removeAll {
                if case .document(let dto) = $0 { return toMove.contains(dto.id) }
                return false
            }
        }
        HapticManager.shared.success()

        var failures: [Error] = []
        await withTaskGroup(of: Error?.self) { [documentService] group in
            for id in toMove {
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
            // Snap the list back and re-fetch so the rows that did
            // move don't reappear; the rows that failed will still be
            // there.
            withAnimation { contents = snapshot }
            await loadFirstPage()
            handle(failures.first!, prefix: failures.count == toMove.count
                   ? "Couldn't move \(toMove.count) item\(toMove.count == 1 ? "" : "s")"
                   : "\(failures.count) of \(toMove.count) move\(toMove.count == 1 ? "" : "s") failed")
            HapticManager.shared.error()
        }
    }

    /// Fan-out bulk star / unstar inside a folder. Optimistically
    /// flips each affected `.document` entry; rolls back individual
    /// failures.
    func bulkSetStarred(ids: [String], starred: Bool) async {
        let toUpdate = Set(ids).intersection(documentIdsInContents)
        guard !toUpdate.isEmpty else { return }

        // Snapshot the original DTOs so we can restore individual
        // rows on failure.
        var originals: [String: DocumentMetadataDto] = [:]
        for case .document(let dto) in contents where toUpdate.contains(dto.id) {
            originals[dto.id] = dto
        }

        for index in contents.indices {
            if case .document(let dto) = contents[index], toUpdate.contains(dto.id) {
                contents[index] = .document(dto.with(isStarred: starred))
            }
        }
        HapticManager.shared.light()

        var failures: [String] = []
        await withTaskGroup(of: (String, Error?).self) { [documentService] group in
            for id in toUpdate {
                group.addTask {
                    do {
                        if starred {
                            try await documentService.star(id: id)
                        } else {
                            try await documentService.unstar(id: id)
                        }
                        return (id, nil)
                    } catch {
                        return (id, error)
                    }
                }
            }
            for await (id, error) in group {
                if error != nil { failures.append(id) }
            }
        }

        if !failures.isEmpty {
            for index in contents.indices {
                if case .document(let dto) = contents[index],
                   failures.contains(dto.id),
                   let original = originals[dto.id] {
                    contents[index] = .document(original)
                }
            }
            handle(
                APIError.invalidRequest("Couldn't update \(failures.count) item\(failures.count == 1 ? "" : "s")"),
                prefix: starred ? "Star failed" : "Unstar failed"
            )
            HapticManager.shared.error()
        }
    }

    /// Set of document ids currently rendered in `contents`. Used by
    /// the bulk methods to ignore stray ids the caller might supply.
    private var documentIdsInContents: Set<String> {
        Set(contents.compactMap {
            if case .document(let dto) = $0 { return dto.id }
            return nil
        })
    }

    // MARK: - AI processing recovery

    /// Asks the server to re-run AI ingestion on a previously-failed
    /// document. Optimistically flips the document inside `contents`
    /// to `.queued` so the row spinner appears immediately; rolls
    /// back on failure.
    func retryAIProcessing(_ document: Document) {
        guard let index = contents.firstIndex(where: {
            if case .document(let dto) = $0 { return dto.id == document.id }
            return false
        }) else { return }

        guard case .document(let originalDto) = contents[index] else { return }
        contents[index] = .document(originalDto.with(aiProcessingStatus: .queued))
        HapticManager.shared.medium()

        startPolling(documentId: document.id)

        Task { [documentService] in
            do {
                _ = try await documentService.retryAIProcessing(documentId: document.id)
            } catch {
                if let i = contents.firstIndex(where: {
                    if case .document(let dto) = $0 { return dto.id == document.id }
                    return false
                }) {
                    contents[i] = .document(originalDto)
                }
                pollingTasks[document.id]?.cancel()
                pollingTasks[document.id] = nil
                handle(error, prefix: "Couldn't retry processing")
                HapticManager.shared.error()
            }
        }
    }

    /// Pulls the human-readable failure reason for a stuck document.
    func aiFailureReason(for document: Document) async -> String? {
        do {
            return try await documentService.aiFailureReason(documentId: document.id)
        } catch {
            #if DEBUG
            print("[FolderVM] failure-reason fetch failed — \(error.localizedDescription)")
            #endif
            return nil
        }
    }

    // MARK: - AI processing polling

    private func scheduleAIPolling(for batch: [Document]) {
        for doc in batch where doc.isAIInFlight {
            startPolling(documentId: doc.id)
        }
    }

    private func startPolling(documentId: String) {
        guard pollingTasks[documentId] == nil else { return }

        let task = Task { [weak self] in
            let intervalNs: UInt64 = 5_000_000_000
            let maxAttempts = 36

            for _ in 0..<maxAttempts {
                try? await Task.sleep(nanoseconds: intervalNs)
                if Task.isCancelled { return }
                guard let self else { return }

                do {
                    let dto = try await self.documentService.get(id: documentId)
                    if let index = self.contents.firstIndex(where: { $0.id == documentId }) {
                        self.contents[index] = .document(dto)
                    }
                    if !(dto.aiProcessingStatus ?? .none).isInFlight {
                        self.pollingTasks[documentId] = nil
                        return
                    }
                } catch {
                    if let api = error as? APIError, api.statusCode == 404 {
                        self.pollingTasks[documentId] = nil
                        return
                    }
                }
            }
            self?.pollingTasks[documentId] = nil
        }
        pollingTasks[documentId] = task
    }

    func stopAllPolling() {
        for task in pollingTasks.values { task.cancel() }
        pollingTasks.removeAll()
    }

    // MARK: - Error plumbing

    private func handle(_ error: Error, prefix: String? = nil) {
        // Skip cancelled tasks — see `DriveViewModel.handle` for the
        // rationale. Pull-to-refresh in particular gets cancelled mid
        // flight all the time and shouldn't show a failure toast.
        if isCancellationError(error) {
            #if DEBUG
            print("[FolderVM] \(prefix ?? "Action") cancelled — swallowed.")
            #endif
            return
        }

        let message = (error as? APIError)?.errorDescription ?? error.localizedDescription
        let composed = prefix.map { "\($0): \(message)" } ?? message
        transientError = composed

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

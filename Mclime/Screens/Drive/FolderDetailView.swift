import SwiftUI

// MARK: - FolderDetailView
//
// Renders the contents of a single folder: subfolders + documents,
// with the same affordances as the Drive root (sort/filter/layout
// controls, optimistic mutations, AI status polling, pull-to-refresh).
//
// Navigation hierarchy:
//   • The host owns `folderPath: [FolderDto]` (a NavigationStack
//     binding). Tapping a folder pushes it onto the path; tapping a
//     breadcrumb truncates the path so the stack pops directly to
//     that level — no tedious back-back-back.
//   • Drive home (`folderPath.isEmpty`) is rendered by `DriveView`,
//     which also installs the `.navigationDestination(for:)` for
//     `FolderDto` that brings us here.

struct FolderDetailView: View {
    let folder: FolderDto
    @Binding var folderPath: [FolderDto]

    @StateObject private var viewModel: FolderViewModel
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var uploadCoordinator: UploadCoordinator = .shared

    // Layout / sort facets — folder detail shares the visual
    // language of the Drive root but has its own facet state since
    // the user might want a different sort inside this folder.
    @State private var sort: DriveSort = .recent
    @State private var statusFilter: DriveStatusFilter = .all
    @State private var fileTypeFilter: DriveFileTypeFilter = .all
    @State private var layout: DriveLayout = .list

    // View-local sheet/alert drivers.
    @State private var showCreateFolderAlert: Bool = false
    @State private var newFolderName: String = ""
    @State private var showRenameFolderAlert: Bool = false
    @State private var renameFolderText: String = ""
    @State private var renameTargetFolder: FolderDto?
    @State private var moveDocumentTarget: Document?
    @State private var moveSubfolderTarget: FolderDto?
    @State private var moveSelfFolder: Bool = false

    // Selection mode — same shape as DriveView. `nil` = not selecting.
    @State private var selectedIds: Set<String>?
    @State private var bulkMoveTargetIds: [String]?
    @State private var showBulkTrashConfirm = false

    init(folder: FolderDto, folderPath: Binding<[FolderDto]>) {
        self.folder = folder
        self._folderPath = folderPath
        self._viewModel = StateObject(wrappedValue: FolderViewModel(folder: folder))
    }

    var body: some View {
        contentLayer
            .animation(.smooth(duration: 0.2), value: viewModel.transientError)
            .navigationBarTitleDisplayMode(.inline)
            .navigationTitle(selectedIds.map { selectionTitle(count: $0.count) } ?? folder.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if selectedIds != nil {
                        Button("Done") {
                            HapticManager.shared.light()
                            exitSelectionMode()
                        }
                        .foregroundStyle(Color.mcAccent)
                    } else {
                        folderActionsMenu
                    }
                }
            }
            .task {
                await viewModel.loadIfNeeded()
            }
            .onDisappear {
                viewModel.stopAllPolling()
            }
            .onReceive(NotificationCenter.default.publisher(for: .uploadCompleted)) { note in
                let parent = note.userInfo?["parentFolderId"] as? String
                if parent == folder.id {
                    Task { await viewModel.refresh() }
                }
            }
            .alert(
                bulkTrashConfirmTitle,
                isPresented: $showBulkTrashConfirm
            ) {
                Button("Move to Trash", role: .destructive) {
                    let ids = Array(selectedIds ?? [])
                    Task {
                        await viewModel.bulkMoveToTrash(ids: ids)
                        exitSelectionMode()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("These items will be moved to Trash. You can restore them within 30 days.")
            }
            .sheet(isPresented: bulkMoveSheetBinding) {
                if let ids = bulkMoveTargetIds, !ids.isEmpty {
                    let representative = viewModel.documents.first { ids.contains($0.id) }
                        ?? Document(from: DocumentMetadataDto(
                            id: ids.first ?? "",
                            ownerUserId: nil, title: "Selected items",
                            originalFileName: "", contentType: "", fileSize: 0,
                            storagePath: nil, uploadedBy: nil,
                            uploadedAt: Date(), isStarred: false,
                            status: nil, thumbnailUrl: nil,
                            thumbnailStatus: nil, aiProcessingStatus: nil,
                            categories: nil
                        ))
                    FolderPickerSheet(
                        target: .document(representative),
                        onPick: { newParentId in
                            Task {
                                await viewModel.bulkMoveDocuments(ids: ids, toFolder: newParentId)
                                exitSelectionMode()
                            }
                        }
                    )
                }
            }
            .modifier(FolderDetailSheets(
                viewModel: viewModel,
                showCreateFolderAlert: $showCreateFolderAlert,
                newFolderName: $newFolderName,
                showRenameFolderAlert: $showRenameFolderAlert,
                renameFolderText: $renameFolderText,
                renameTargetFolder: $renameTargetFolder,
                moveDocumentTarget: $moveDocumentTarget,
                moveSubfolderTarget: $moveSubfolderTarget,
                moveSelfFolder: $moveSelfFolder,
                folder: folder,
                folderPath: $folderPath
            ))
    }

    @ViewBuilder
    private var contentLayer: some View {
        ZStack(alignment: .top) {
            Color.mcBackground.ignoresSafeArea()

            scrollContent
                .refreshable {
                    await viewModel.refresh()
                }
                .safeAreaInset(edge: .bottom) {
                    if selectedIds != nil {
                        bulkActionBar
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }

            if let message = viewModel.transientError {
                ErrorToast(message: message)
                    .padding(.top, Spacing.lg)
                    .padding(.horizontal, Spacing.lg)
                    .transition(.opacity.combined(with: .offset(y: -8)))
            }
        }
        .animation(.smooth(duration: 0.25), value: selectedIds != nil)
    }

    @ViewBuilder
    private var scrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                breadcrumbs
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, Spacing.md)
                    .padding(.bottom, Spacing.lg)

                headerRow
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xl)

                let folderUploads = uploadCoordinator.uploads.filter { $0.parentFolderId == folder.id }
                if !folderUploads.isEmpty {
                    UploadProgressStrip(uploads: folderUploads, coordinator: uploadCoordinator)
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.lg)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                DriveFacetBar(
                    sort: $sort,
                    statusFilter: $statusFilter,
                    fileTypeFilter: $fileTypeFilter,
                    layout: $layout
                )
                .padding(.bottom, Spacing.xl)

                bodySection

                Spacer(minLength: Spacing.xxxl)
            }
        }
    }

    @ViewBuilder
    private var headerRow: some View {
        HStack(alignment: .center) {
            Text(folder.name)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Color.mcTextPrimary)
                .lineLimit(1)

            Spacer()

            plusMenu
        }
    }

    @ViewBuilder
    private var bodySection: some View {
        if viewModel.contents.isEmpty && !viewModel.isLoading {
            emptyState
                .padding(.top, Spacing.xxxl)
        } else {
            // Subfolders are read-only while the user is selecting
            // documents — selection only affects documents (the API
            // has no folder-bulk surface), so dimming + disabling
            // subfolder taps avoids accidental navigation that would
            // throw away the in-progress selection.
            if !viewModel.subfolders.isEmpty {
                sectionHeader("Folders")
                foldersList
                    .padding(.bottom, Spacing.xxl)
                    .opacity(selectedIds == nil ? 1 : 0.4)
                    .allowsHitTesting(selectedIds == nil)
            }

            if !viewModel.documents.isEmpty {
                sectionHeader("Files")
                // When filters are active and they hide every doc in
                // the folder, surface the same "no matches" state that
                // Drive root uses so the user has a one-tap recovery
                // path instead of an unexplained blank space under
                // the "Files" header.
                if filteredDocuments.isEmpty && isFilterActive {
                    EmptyStateView.noFilterMatches(onClearFilters: clearFilters)
                        .padding(.top, Spacing.xxl)
                        .padding(.bottom, Spacing.xxl)
                } else {
                    documentsList
                }
            }

            if viewModel.isLoadingMore {
                ProgressView()
                    .padding(.vertical, Spacing.xl)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Breadcrumbs

    private var breadcrumbs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button {
                    HapticManager.shared.light()
                    folderPath = []
                } label: {
                    Text("Drive")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.mcAccent)
                }
                .buttonStyle(.plain)

                ForEach(folderPath.indices, id: \.self) { index in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary.opacity(0.6))

                    let isCurrent = index == folderPath.count - 1
                    Button {
                        guard !isCurrent else { return }
                        HapticManager.shared.light()
                        folderPath = Array(folderPath.prefix(index + 1))
                    } label: {
                        Text(folderPath[index].name)
                            .font(.system(size: 13, weight: isCurrent ? .semibold : .medium))
                            .foregroundStyle(isCurrent ? Color.mcTextPrimary : Color.mcAccent)
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .disabled(isCurrent)
                }
            }
        }
    }

    // MARK: - Plus menu

    private var plusMenu: some View {
        Menu {
            Button {
                HapticManager.shared.light()
                newFolderName = ""
                showCreateFolderAlert = true
            } label: {
                Label("New Folder", systemImage: "folder.badge.plus")
            }

            Button {
                HapticManager.shared.light()
                // Upload-to-folder lands in Chunk 4. The notification
                // path is in place now so the existing placeholder
                // upload sheet appears as confirmation.
                NotificationCenter.default.post(
                    name: .driveRequestUpload,
                    object: folder.id
                )
            } label: {
                Label("Upload File", systemImage: "arrow.up.doc")
            }

            if !viewModel.documents.isEmpty {
                Divider()

                Button {
                    HapticManager.shared.light()
                    enterSelectionMode()
                } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.mcAccent)
                .clipShape(Circle())
        }
        .accessibilityLabel("Add to \(folder.name)")
    }

    // MARK: - Selection helpers

    private func selectionBinding(for document: Document) -> SelectionBinding? {
        guard let selectedIds else { return nil }
        return SelectionBinding(
            isSelected: selectedIds.contains(document.id),
            toggle: { toggleSelection(document.id) }
        )
    }

    private func toggleSelection(_ id: String) {
        guard var ids = selectedIds else { return }
        if ids.contains(id) { ids.remove(id) } else { ids.insert(id) }
        selectedIds = ids
    }

    private func enterSelectionMode() {
        selectedIds = []
    }

    private func exitSelectionMode() {
        selectedIds = nil
        bulkMoveTargetIds = nil
    }

    private func selectionTitle(count: Int) -> String {
        switch count {
        case 0: return "Select Items"
        case 1: return "1 selected"
        default: return "\(count) selected"
        }
    }

    private var bulkTrashConfirmTitle: String {
        let count = selectedIds?.count ?? 0
        return count <= 1 ? "Move Item to Trash?" : "Move \(count) Items to Trash?"
    }

    private var liveSelectedDocuments: [Document] {
        guard let selectedIds else { return [] }
        return filteredDocuments.filter { selectedIds.contains($0.id) }
    }

    private var allSelectedAreStarred: Bool {
        let docs = liveSelectedDocuments
        return !docs.isEmpty && docs.allSatisfy(\.isStarred)
    }

    private var bulkMoveSheetBinding: Binding<Bool> {
        Binding(
            get: { bulkMoveTargetIds != nil },
            set: { if !$0 { bulkMoveTargetIds = nil } }
        )
    }

    // MARK: - Bulk action bar

    private var bulkActionBar: some View {
        SelectionActionBar(
            selectionCount: selectedIds?.count ?? 0,
            actions: [
                SelectionAction(
                    id: "select-all",
                    label: "Select All",
                    systemImage: "checkmark.circle",
                    isEnabled: !filteredDocuments.isEmpty,
                    action: {
                        if liveSelectedDocuments.count == filteredDocuments.count {
                            selectedIds = []
                        } else {
                            selectedIds = Set(filteredDocuments.map(\.id))
                        }
                    }
                ),
                SelectionAction(
                    id: "star",
                    label: allSelectedAreStarred ? "Unstar" : "Star",
                    systemImage: allSelectedAreStarred ? "star.slash" : "star",
                    action: {
                        let ids = liveSelectedDocuments.map(\.id)
                        let star = !allSelectedAreStarred
                        Task {
                            await viewModel.bulkSetStarred(ids: ids, starred: star)
                        }
                    }
                ),
                SelectionAction(
                    id: "move",
                    label: "Move",
                    systemImage: "folder",
                    action: {
                        bulkMoveTargetIds = liveSelectedDocuments.map(\.id)
                    }
                ),
                SelectionAction(
                    id: "trash",
                    label: "Trash",
                    systemImage: "trash",
                    style: .destructive,
                    action: { showBulkTrashConfirm = true }
                )
            ]
        )
    }

    // MARK: - Folder actions menu (this folder)

    private var folderActionsMenu: some View {
        Menu {
            Button {
                renameFolderText = folder.name
                renameTargetFolder = folder
                showRenameFolderAlert = true
            } label: {
                Label("Rename Folder", systemImage: "pencil")
            }

            Button {
                moveSelfFolder = true
            } label: {
                Label("Move Folder", systemImage: "folder")
            }

            Divider()

            Button(role: .destructive) {
                viewModel.folderToDelete = folder
                viewModel.showFolderDeleteConfirm = true
            } label: {
                Label("Delete Folder", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 17))
                .foregroundStyle(Color.mcAccent)
        }
        .accessibilityLabel("Folder options")
    }

    // MARK: - Sections

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.mcTextPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.md)
    }

    @ViewBuilder
    private var foldersList: some View {
        switch layout {
        case .list:
            VStack(spacing: Spacing.md) {
                ForEach(viewModel.subfolders) { subfolder in
                    FolderCard(folder: subfolder) {
                        folderPath.append(subfolder)
                    }
                    .contextMenu {
                        folderRowMenu(subfolder)
                    }
                    .onAppear {
                        Task { await viewModel.loadMoreIfNeeded(currentItemId: subfolder.id) }
                    }
                }
            }
            .padding(.horizontal, Spacing.lg)
        case .grid:
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Spacing.md),
                    GridItem(.flexible(), spacing: Spacing.md)
                ],
                spacing: Spacing.md
            ) {
                ForEach(viewModel.subfolders) { subfolder in
                    FolderGridCard(folder: subfolder) {
                        folderPath.append(subfolder)
                    }
                    .contextMenu {
                        folderRowMenu(subfolder)
                    }
                    .onAppear {
                        Task { await viewModel.loadMoreIfNeeded(currentItemId: subfolder.id) }
                    }
                }
            }
            .padding(.horizontal, Spacing.lg)
        }
    }

    @ViewBuilder
    private var documentsList: some View {
        let docs = filteredDocuments

        switch layout {
        case .list:
            VStack(spacing: Spacing.md) {
                ForEach(docs) { doc in
                    DocumentRow(
                        document: doc,
                        layout: .list,
                        onDelete: { viewModel.confirmDelete(doc) },
                        onRename: { newName in viewModel.renameDocument(doc, to: newName) },
                        onToggleStar: { viewModel.toggleStar(doc) },
                        onMove: { moveDocumentTarget = doc },
                        onRetryAI: { viewModel.retryAIProcessing(doc) },
                        onLoadFailureReason: { await viewModel.aiFailureReason(for: doc) },
                        selection: selectionBinding(for: doc)
                    )
                    .onAppear {
                        Task { await viewModel.loadMoreIfNeeded(currentItemId: doc.id) }
                    }
                }
            }
            .padding(.horizontal, Spacing.lg)
        case .grid:
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: Spacing.md),
                    GridItem(.flexible(), spacing: Spacing.md)
                ],
                spacing: Spacing.md
            ) {
                ForEach(docs) { doc in
                    DocumentRow(
                        document: doc,
                        layout: .grid,
                        onDelete: { viewModel.confirmDelete(doc) },
                        onRename: { newName in viewModel.renameDocument(doc, to: newName) },
                        onToggleStar: { viewModel.toggleStar(doc) },
                        onMove: { moveDocumentTarget = doc },
                        onRetryAI: { viewModel.retryAIProcessing(doc) },
                        onLoadFailureReason: { await viewModel.aiFailureReason(for: doc) },
                        selection: selectionBinding(for: doc)
                    )
                    .onAppear {
                        Task { await viewModel.loadMoreIfNeeded(currentItemId: doc.id) }
                    }
                }
            }
            .padding(.horizontal, Spacing.lg)
        }
    }

    @ViewBuilder
    private func folderRowMenu(_ subfolder: FolderDto) -> some View {
        Button {
            HapticManager.shared.light()
            folderPath.append(subfolder)
        } label: {
            Label("Open", systemImage: "folder")
        }

        Button {
            HapticManager.shared.light()
            renameTargetFolder = subfolder
            renameFolderText = subfolder.name
            showRenameFolderAlert = true
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Button {
            HapticManager.shared.light()
            moveSubfolderTarget = subfolder
        } label: {
            Label("Move", systemImage: "folder.badge.gearshape")
        }

        Divider()

        Button(role: .destructive) {
            viewModel.confirmDeleteFolder(subfolder)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private var emptyState: some View {
        // Routes the "Upload Document" CTA back through the same
        // notification path the toolbar's plus menu uses, so DriveView
        // surfaces the upload sheet scoped to *this* folder. Keeping
        // the entry point single-source means future changes to the
        // upload flow only have to be made in one place.
        EmptyStateView.noFolderContents(folderName: folder.name) {
            HapticManager.shared.light()
            NotificationCenter.default.post(
                name: .driveRequestUpload,
                object: folder.id
            )
        }
    }

    /// `true` when at least one filter is actively narrowing the
    /// folder's document list. Sort doesn't count — it's a
    /// presentation choice rather than a filter.
    private var isFilterActive: Bool {
        statusFilter != .all || fileTypeFilter != .all
    }

    /// Reset every filter back to its default. Routed through the
    /// `@State` bindings so the existing reactive plumbing picks
    /// the change up automatically.
    private func clearFilters() {
        HapticManager.shared.light()
        statusFilter = .all
        fileTypeFilter = .all
    }

    /// Local file-type / status / sort facets, shaped to match
    /// `DriveViewModel.filteredDocuments`. Folder detail handles
    /// these client-side because /folders/{id}/contents doesn't take
    /// these as query parameters.
    private var filteredDocuments: [Document] {
        var result = viewModel.documents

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
        case .recent: result.sort { $0.uploadedAt > $1.uploadedAt }
        case .oldest: result.sort { $0.uploadedAt < $1.uploadedAt }
        case .nameAZ: result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        case .nameZA: result.sort { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedDescending }
        case .largest: result.sort { $0.fileSize > $1.fileSize }
        case .smallest: result.sort { $0.fileSize < $1.fileSize }
        }

        return result
    }
}

// MARK: - FolderDetailSheets
//
// The full alert/sheet stack lives on a `ViewModifier` so the main
// `body` stays small enough for the type-checker. Each sheet pulls
// in the relevant binding from the host view.

private struct FolderDetailSheets: ViewModifier {
    @ObservedObject var viewModel: FolderViewModel
    @Binding var showCreateFolderAlert: Bool
    @Binding var newFolderName: String
    @Binding var showRenameFolderAlert: Bool
    @Binding var renameFolderText: String
    @Binding var renameTargetFolder: FolderDto?
    @Binding var moveDocumentTarget: Document?
    @Binding var moveSubfolderTarget: FolderDto?
    @Binding var moveSelfFolder: Bool
    let folder: FolderDto
    @Binding var folderPath: [FolderDto]

    func body(content: Content) -> some View {
        content
            .alert("New Folder", isPresented: $showCreateFolderAlert) {
                TextField("Folder name", text: $newFolderName)
                    .textInputAutocapitalization(.words)
                Button("Create") {
                    let name = newFolderName
                    newFolderName = ""
                    Task { await viewModel.createSubfolder(name: name) }
                }
                Button("Cancel", role: .cancel) {
                    newFolderName = ""
                }
            } message: {
                Text("Create a folder inside \"\(folder.name)\".")
            }
            .alert("Rename Folder", isPresented: $showRenameFolderAlert) {
                TextField("Folder name", text: $renameFolderText)
                    .textInputAutocapitalization(.words)
                Button("Save") {
                    if let target = renameTargetFolder {
                        viewModel.renameSubfolder(target, to: renameFolderText)
                    }
                    renameTargetFolder = nil
                    renameFolderText = ""
                }
                Button("Cancel", role: .cancel) {
                    renameTargetFolder = nil
                    renameFolderText = ""
                }
            } message: {
                Text("Enter a new name for this folder.")
            }
            .alert(
                "Delete Folder?",
                isPresented: $viewModel.showFolderDeleteConfirm,
                presenting: viewModel.folderToDelete
            ) { target in
                Button("Delete", role: .destructive) {
                    viewModel.deleteSubfolder(target)
                }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                Text("\"\(target.name)\" will be deleted. The folder must be empty.")
            }
            .alert(
                "Delete Document?",
                isPresented: $viewModel.showDeleteConfirm,
                presenting: viewModel.documentToDelete
            ) { target in
                Button("Delete", role: .destructive) {
                    viewModel.deleteDocument(target)
                }
                Button("Cancel", role: .cancel) {}
            } message: { target in
                Text("\"\(target.title)\" will be moved to Trash.")
            }
            .sheet(item: $moveDocumentTarget) { doc in
                FolderPickerSheet(
                    target: .document(doc),
                    onPick: { newParentId in
                        viewModel.moveDocument(doc, toFolder: newParentId)
                    }
                )
            }
            .sheet(item: $moveSubfolderTarget) { sub in
                FolderPickerSheet(
                    target: .folder(sub),
                    onPick: { newParentId in
                        viewModel.moveSubfolder(sub, toParent: newParentId)
                    }
                )
            }
            .sheet(isPresented: $moveSelfFolder) {
                FolderPickerSheet(
                    target: .folder(folder),
                    onPick: { newParentId in
                        // Optimistically pop ourselves off the path so
                        // the user lands somewhere coherent, then fire
                        // the move.
                        Task {
                            do {
                                _ = try await FolderService.shared.move(
                                    id: folder.id,
                                    toParent: newParentId
                                )
                                if let i = folderPath.firstIndex(where: { $0.id == folder.id }) {
                                    folderPath = Array(folderPath.prefix(i))
                                }
                            } catch {
                                viewModel.transientErrorOverride(
                                    (error as? APIError)?.errorDescription
                                    ?? error.localizedDescription
                                )
                            }
                        }
                    }
                )
            }
    }
}

// MARK: - FolderViewModel transient-error helper

extension FolderViewModel {
    /// Lets the host view post a one-shot toast message. Used by the
    /// "move this folder" flow which fires a service call directly
    /// from the view's sheet callback (the VM doesn't see it).
    func transientErrorOverride(_ message: String) {
        transientError = message
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            await MainActor.run {
                if self?.transientError == message {
                    self?.transientError = nil
                }
            }
        }
    }
}

// MARK: - DriveFacetBar (sort + filter + layout, no categories)

struct DriveFacetBar: View {
    @Binding var sort: DriveSort
    @Binding var statusFilter: DriveStatusFilter
    @Binding var fileTypeFilter: DriveFileTypeFilter
    @Binding var layout: DriveLayout

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Spacer()
            DriveSortMenu(sort: $sort)
            DriveFilterMenu(
                statusFilter: $statusFilter,
                fileTypeFilter: $fileTypeFilter
            )
            DriveLayoutToggleControl(layout: $layout)
        }
        .padding(.horizontal, Spacing.lg)
    }
}

// MARK: - Notification name shared with DriveView for upload routing
//
// Folder detail uses this to ask the host (Drive root) to surface the
// upload sheet pre-targeted at this folder. Real upload wiring lands
// in Chunk 4; the notification path is here now so the surface exists.

extension Notification.Name {
    static let driveRequestUpload = Notification.Name("Mclime.driveRequestUpload")

    /// Posted whenever a mutation outside the Drive / Folder VM may
    /// have changed the active document set — currently fired by
    /// `TrashViewModel` after a successful restore so the Drive tab
    /// (and any open folder screen) can refresh and show the
    /// just-restored doc without the user having to pull-to-refresh.
    static let driveDocumentsChanged = Notification.Name("Mclime.driveDocumentsChanged")
}

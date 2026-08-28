import SwiftUI

// MARK: - DriveView

struct DriveView: View {
    @EnvironmentObject private var appState: AppState
    @State private var viewModel: DriveViewModel?

    var body: some View {
        Group {
            if let vm = viewModel {
                DriveRootView(viewModel: vm)
            } else {
                Color.mcBackground.ignoresSafeArea()
            }
        }
        .onAppear {
            if viewModel == nil {
                viewModel = DriveViewModel(appState: appState)
            }
            Task { await viewModel?.loadIfNeeded() }
        }
        .onDisappear {
            // Don't keep polling AI status while the user is on a
            // different tab — re-starts when they come back.
            viewModel?.stopAllPolling()
        }
    }
}

// MARK: - DriveRootView

private struct DriveRootView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: DriveViewModel

    /// Debounce timer for the search field. Each keystroke restarts
    /// the timer; a real fetch only fires after 350ms of inactivity.
    @State private var searchDebounce: Task<Void, Never>?

    /// Routing path for nested folder navigation. Bound into both
    /// the `NavigationStack` and every pushed `FolderDetailView` so
    /// breadcrumb taps can pop multiple levels at once.
    @State private var folderPath: [FolderDto] = []

    /// "New Folder" alert state.
    @State private var showCreateFolderAlert: Bool = false
    @State private var newFolderName: String = ""

    /// Move-document picker state. `Document` is `Identifiable`, so a
    /// `sheet(item:)` binding is the cleanest way to drive this.
    @State private var moveDocumentTarget: Document?

    /// Root-folder mutation state. Rename / move / delete flows live
    /// here rather than on the VM because they're inherently
    /// view-local (the alert + sheet drivers).
    @State private var renameRootFolder: FolderDto?
    @State private var renameRootFolderText: String = ""
    @State private var moveRootFolderTarget: FolderDto?
    @State private var confirmDeleteRootFolder: FolderDto?

    /// Which folder the in-flight upload sheet targets. `nil` means
    /// "drive root". Set when the user taps "Upload File" — either
    /// from the drive plus-menu (nil) or via the `driveRequestUpload`
    /// notification posted by `FolderDetailView` (folder.id).
    @State private var uploadParentFolderId: String?

    // MARK: - Selection mode
    //
    // `selectedIds` doubles as the "are we selecting?" signal — when
    // it transitions from nil → non-nil the UI swaps in the bulk
    // action bar and the rows render checkmarks. We keep an explicit
    // optional rather than a Bool + Set so an empty selection state
    // ("selecting but nothing chosen") is representable distinctly
    // from "not selecting".
    @State private var selectedIds: Set<String>?
    @State private var bulkMoveTargetIds: [String]?
    @State private var showBulkTrashConfirm = false

    /// Observed so the active-uploads strip can render at the top of
    /// the drive content. The coordinator publishes any change in
    /// `uploads`, so `UploadProgressStrip` rebuilds in step.
    @ObservedObject private var uploadCoordinator: UploadCoordinator = .shared

    var body: some View {
        NavigationStack(path: $folderPath) {
            ZStack(alignment: .top) {
                Color.mcBackground.ignoresSafeArea()

                Group {
                    if viewModel.isLoading && viewModel.documents.isEmpty {
                        loadingSkeleton
                    } else {
                        driveContent
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: viewModel.isLoading)
                // Bottom inset while the action bar is visible — keeps
                // the lowest row from getting clipped behind the bar.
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
            .animation(.smooth(duration: 0.2), value: viewModel.transientError)
            .navigationDestination(for: FolderDto.self) { folder in
                FolderDetailView(folder: folder, folderPath: $folderPath)
            }
            .navigationDestination(isPresented: $viewModel.showTrash) {
                TrashView(appState: appState)
            }
            .sheet(isPresented: $viewModel.showUploadSheet) {
                UploadSheetView(parentFolderId: uploadParentFolderId)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .onChange(of: viewModel.showUploadSheet) { _, isPresented in
                // When the sheet dismisses (without a folder request
                // having reset state), clear the target so the next
                // open from the plus-menu uploads to root.
                if !isPresented {
                    uploadParentFolderId = nil
                }
            }
            .sheet(item: $moveDocumentTarget) { doc in
                FolderPickerSheet(
                    target: .document(doc),
                    onPick: { newParentId in
                        viewModel.moveDocument(doc, toFolder: newParentId)
                    }
                )
            }
            .sheet(isPresented: bulkMoveSheetBinding) {
                if let ids = bulkMoveTargetIds, !ids.isEmpty {
                    // Reuse the existing folder picker. We don't have a
                    // `target` representation for "N documents", so the
                    // nearest single-document analogue is the first
                    // selected — the picker just uses it for ancestry
                    // exclusion / context anyway.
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
            .sheet(item: $moveRootFolderTarget) { folder in
                FolderPickerSheet(
                    target: .folder(folder),
                    onPick: { newParentId in
                        viewModel.moveRootFolder(folder, toParent: newParentId)
                    }
                )
            }
            .alert("Delete Document?", isPresented: $viewModel.showDeleteConfirm, presenting: viewModel.documentToDelete) { doc in
                Button("Delete", role: .destructive) {
                    viewModel.deleteDocument(doc)
                }
                Button("Cancel", role: .cancel) {}
            } message: { doc in
                Text("\"\(doc.title)\" will be moved to Trash.")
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
            .alert("New Folder", isPresented: $showCreateFolderAlert) {
                TextField("Folder name", text: $newFolderName)
                    .textInputAutocapitalization(.words)
                Button("Create") {
                    let name = newFolderName
                    newFolderName = ""
                    Task { await viewModel.createRootFolder(name: name) }
                }
                Button("Cancel", role: .cancel) {
                    newFolderName = ""
                }
            } message: {
                Text("Create a folder at the root of your drive.")
            }
            .alert(
                "Rename Folder",
                isPresented: Binding(
                    get: { renameRootFolder != nil },
                    set: { if !$0 { renameRootFolder = nil } }
                ),
                presenting: renameRootFolder
            ) { folder in
                TextField("Folder name", text: $renameRootFolderText)
                    .textInputAutocapitalization(.words)
                Button("Save") {
                    viewModel.renameRootFolder(folder, to: renameRootFolderText)
                    renameRootFolder = nil
                    renameRootFolderText = ""
                }
                Button("Cancel", role: .cancel) {
                    renameRootFolder = nil
                    renameRootFolderText = ""
                }
            } message: { _ in
                Text("Enter a new name for this folder.")
            }
            .alert(
                "Delete Folder?",
                isPresented: Binding(
                    get: { confirmDeleteRootFolder != nil },
                    set: { if !$0 { confirmDeleteRootFolder = nil } }
                ),
                presenting: confirmDeleteRootFolder
            ) { folder in
                Button("Delete", role: .destructive) {
                    viewModel.deleteRootFolder(folder)
                    confirmDeleteRootFolder = nil
                }
                Button("Cancel", role: .cancel) {
                    confirmDeleteRootFolder = nil
                }
            } message: { folder in
                Text("\"\(folder.name)\" will be deleted. The folder must be empty.")
            }
            .onChange(of: viewModel.searchText) { _, _ in
                // Cancel the previous debounce; only the latest
                // keystroke gets to fire.
                searchDebounce?.cancel()
                searchDebounce = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if Task.isCancelled { return }
                    await viewModel.applySearchText()
                }
            }
            .onChange(of: viewModel.category) { _, _ in
                Task { await viewModel.applyCategoryChange() }
            }
            // Folder detail asks the host to surface the upload sheet
            // pre-targeted at a folder. The notification carries the
            // folder id as `object`; we forward it into the sheet via
            // `uploadParentFolderId`.
            .onReceive(NotificationCenter.default.publisher(for: .driveRequestUpload)) { note in
                uploadParentFolderId = note.object as? String
                viewModel.showUploadSheet = true
            }
            // Drive root listens for *root-level* uploads. Folder
            // detail views handle their own folder-targeted refresh.
            .onReceive(NotificationCenter.default.publisher(for: .uploadCompleted)) { note in
                let parent = note.userInfo?["parentFolderId"] as? String
                if parent == nil {
                    Task { await viewModel.refresh() }
                }
            }
        }
    }

    // MARK: - Drive Content

    private var driveContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // MARK: Header
                // Two visual states sharing the same row height so the
                // tab feels stable when toggling in/out of selection
                // mode — the title swaps to a "selected count" string,
                // the bell + plus menu swap to a "Done" button.
                HStack(alignment: .center, spacing: Spacing.sm) {
                    if let selectedIds {
                        Text(selectionTitle(count: selectedIds.count))
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(Color.mcTextPrimary)
                            .contentTransition(.numericText())
                            .animation(.smooth(duration: 0.2), value: selectedIds.count)

                        Spacer()

                        Button {
                            HapticManager.shared.light()
                            exitSelectionMode()
                        } label: {
                            Text("Done")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Color.mcAccent)
                                .padding(.horizontal, Spacing.md)
                                .padding(.vertical, Spacing.sm)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Done selecting")
                    } else {
                        Text("Drive")
                            .font(.system(size: 34, weight: .bold))
                            .foregroundStyle(Color.mcTextPrimary)

                        Spacer()

                        NotificationsBellButton()

                        plusMenu
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.xl)
                .animation(.smooth(duration: 0.22), value: selectedIds != nil)

                // MARK: Storage Card
                StorageCard(usage: appState.storageUsage)
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.lg)

                // MARK: Active uploads (only the root-level ones)
                let rootUploads = uploadCoordinator.uploads.filter { $0.parentFolderId == nil }
                if !rootUploads.isEmpty {
                    UploadProgressStrip(uploads: rootUploads, coordinator: uploadCoordinator)
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, Spacing.lg)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // MARK: Search field — surfaces server-side document
                // search via `?query=`. Debounced at the binding site.
                DriveSearchField(text: $viewModel.searchText)
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)

                // MARK: Filter Bar (Categories + Sort + Filter + Layout)
                DriveFilterBar(
                    category: $viewModel.category,
                    apiCategories: viewModel.categories,
                    sort: $viewModel.sort,
                    statusFilter: $viewModel.statusFilter,
                    fileTypeFilter: $viewModel.fileTypeFilter,
                    layout: $viewModel.layout
                )
                .padding(.bottom, Spacing.xl)

                // MARK: Folders section (root folders, hidden when empty)
                if !viewModel.rootFolders.isEmpty {
                    foldersSection
                        .padding(.bottom, Spacing.xxl)
                }

                // MARK: Files
                //
                // Three-way branch:
                //   1. Filters are active and they hide everything → show
                //      "no matches" with a one-tap reset. Takes precedence
                //      over the cold empty state because the *cause* here is
                //      the filter, not an empty drive.
                //   2. Drive is genuinely empty (no docs, no folders) →
                //      show the upload-CTA empty state.
                //   3. Otherwise, render the documents list (or nothing,
                //      if we only have folders — that's intentional, the
                //      folder section above already gives the user a
                //      sense of activity).
                if viewModel.filteredDocuments.isEmpty && isFilterActive {
                    EmptyStateView.noFilterMatches(onClearFilters: clearFilters)
                        .padding(.top, Spacing.xxxl)
                } else if viewModel.filteredDocuments.isEmpty && viewModel.rootFolders.isEmpty {
                    EmptyStateView.noDriveFiles {
                        viewModel.showUploadSheet = true
                    }
                    .padding(.top, Spacing.xxxl)
                } else if !viewModel.filteredDocuments.isEmpty {
                    if !viewModel.rootFolders.isEmpty {
                        sectionHeader("Files")
                    }
                    Group {
                        switch viewModel.layout {
                        case .list:
                            VStack(spacing: Spacing.md) {
                                ForEach(viewModel.filteredDocuments) { document in
                                    DocumentRow(
                                        document: document,
                                        layout: .list,
                                        onDelete: { viewModel.confirmDelete(document) },
                                        onRename: { newName in viewModel.renameDocument(document, to: newName) },
                                        onToggleStar: { viewModel.toggleStar(document) },
                                        onMove: { moveDocumentTarget = document },
                                        onRetryAI: { viewModel.retryAIProcessing(document) },
                                        onLoadFailureReason: { await viewModel.aiFailureReason(for: document) },
                                        selection: selectionBinding(for: document)
                                    )
                                    .onAppear {
                                        // Fire pagination only on
                                        // the actual last row.
                                        Task { await viewModel.loadMoreIfNeeded(currentDocument: document) }
                                    }
                                }
                            }
                        case .grid:
                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: Spacing.md),
                                    GridItem(.flexible(), spacing: Spacing.md)
                                ],
                                spacing: Spacing.md
                            ) {
                                ForEach(viewModel.filteredDocuments) { document in
                                    DocumentRow(
                                        document: document,
                                        layout: .grid,
                                        onDelete: { viewModel.confirmDelete(document) },
                                        onRename: { newName in viewModel.renameDocument(document, to: newName) },
                                        onToggleStar: { viewModel.toggleStar(document) },
                                        onMove: { moveDocumentTarget = document },
                                        onRetryAI: { viewModel.retryAIProcessing(document) },
                                        onLoadFailureReason: { await viewModel.aiFailureReason(for: document) },
                                        selection: selectionBinding(for: document)
                                    )
                                    .onAppear {
                                        Task { await viewModel.loadMoreIfNeeded(currentDocument: document) }
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                    .animation(.easeInOut(duration: 0.2), value: viewModel.layout)

                    if viewModel.isLoadingMore {
                        ProgressView()
                            .padding(.vertical, Spacing.xl)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .refreshable {
            await viewModel.refresh()
        }
    }

    // MARK: - Folders section

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            foldersSectionHeader

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.md) {
                    ForEach(viewModel.rootFolders) { folder in
                        FolderTile(folder: folder)
                            .onTapGesture {
                                HapticManager.shared.light()
                                folderPath.append(folder)
                            }
                            .contextMenu {
                                rootFolderContextMenu(folder)
                            }
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, 4) // breathing room so card shadows aren't clipped
            }
        }
    }

    /// Refined folders header: mixed-case title at section weight,
    /// a quiet count chip on the trailing edge, and tighter spacing
    /// so it reads as a true section divider rather than a caption.
    private var foldersSectionHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Text("Folders")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.mcTextPrimary)

            if !viewModel.rootFolders.isEmpty {
                Text(String(viewModel.rootFolders.count))
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Color.mcTextSecondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        Capsule().fill(Color.mcSurface)
                    )
                    .overlay(
                        Capsule().stroke(Color.mcDivider.opacity(0.7), lineWidth: 0.5)
                    )
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.md)
    }

    @ViewBuilder
    private func rootFolderContextMenu(_ folder: FolderDto) -> some View {
        Button {
            HapticManager.shared.light()
            folderPath.append(folder)
        } label: {
            Label("Open", systemImage: "folder")
        }

        Button {
            // Drive root rename uses the same alert flow as folder
            // detail; since this is the root list and renames are
            // rare, we surface a simple inline alert via @State.
            HapticManager.shared.light()
            renameRootFolder = folder
            renameRootFolderText = folder.name
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        Button {
            HapticManager.shared.light()
            moveRootFolderTarget = folder
        } label: {
            Label("Move", systemImage: "folder.badge.gearshape")
        }

        Divider()

        Button(role: .destructive) {
            HapticManager.shared.medium()
            confirmDeleteRootFolder = folder
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Color.mcTextPrimary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.md)
    }

    // MARK: - Plus menu (new folder + upload + select)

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
                viewModel.showUploadSheet = true
            } label: {
                Label("Upload File", systemImage: "arrow.up.doc")
            }

            // Select hides itself when there's nothing selectable —
            // a selection-mode entry over an empty list would just be
            // a dead-end.
            if !viewModel.filteredDocuments.isEmpty {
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
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Color.mcAccent)
                .clipShape(Circle())
        }
        .accessibilityLabel("Add to Drive")
    }

    // MARK: - Filter helpers

    /// `true` when *anything* in the filter bar (or the search field)
    /// is actively narrowing the document list. Used to decide
    /// between the "no matches" empty state and the "drive is empty"
    /// empty state — the cure for the former is "clear filters",
    /// the cure for the latter is "upload something".
    private var isFilterActive: Bool {
        !viewModel.searchText.trimmingCharacters(in: .whitespaces).isEmpty
            || viewModel.category != .all
            || viewModel.statusFilter != .all
            || viewModel.fileTypeFilter != .all
    }

    /// Resets every filter back to its default. Sort and layout are
    /// presentation choices, not filters, so they're left alone.
    /// Each binding mutation routes through the existing reactive
    /// plumbing in `DriveViewModel`, so list refetch happens for
    /// free — we don't have to call `loadIfNeeded()` ourselves.
    private func clearFilters() {
        HapticManager.shared.light()
        viewModel.searchText = ""
        viewModel.category = .all
        viewModel.statusFilter = .all
        viewModel.fileTypeFilter = .all
    }

    // MARK: - Selection helpers

    /// Synthesize a row-level selection binding when the host is in
    /// selection mode. Returning `nil` opts the row out of the
    /// selection chrome entirely.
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

    private func selectAllVisibleDocuments() {
        selectedIds = Set(viewModel.filteredDocuments.map(\.id))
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

    /// Snapshot of the currently selected, present-on-screen docs.
    /// We resolve back through `viewModel.documents` so a stale id in
    /// `selectedIds` (e.g. user starred something else and the list
    /// re-shuffled) doesn't survive into the bulk action.
    private var liveSelectedDocuments: [Document] {
        guard let selectedIds else { return [] }
        return viewModel.filteredDocuments.filter { selectedIds.contains($0.id) }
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
                    isEnabled: !viewModel.filteredDocuments.isEmpty,
                    action: {
                        if liveSelectedDocuments.count == viewModel.filteredDocuments.count {
                            selectedIds = []
                        } else {
                            selectAllVisibleDocuments()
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

    // MARK: - Loading Skeleton

    private var loadingSkeleton: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                HStack {
                    SkeletonBlock(width: 90, height: 36, cornerRadius: CornerRadius.button)
                    Spacer()
                    SkeletonBlock(width: 48, height: 48, cornerRadius: 24)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.xl)

                SkeletonBlock(height: 80, cornerRadius: CornerRadius.card)
                    .padding(.horizontal, Spacing.lg)

                FileListSkeletonView()
                    .padding(.horizontal, Spacing.lg)
            }
        }
    }
}

// MARK: - StorageCard

private struct StorageCard: View {
    let usage: StorageUsage

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.base) {
            HStack {
                Text("Storage")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)

                Spacer()

                Text(usage.isPlaceholder ? "—" : "\(usage.usedFormatted) / \(usage.quotaFormatted)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.mcDivider)
                        .frame(height: 10)

                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.mcAccent)
                        .frame(width: geo.size.width * usage.progress, height: 10)
                }
            }
            .frame(height: 10)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.lg)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(usage.isPlaceholder ? "Storage usage loading" : "Storage used: \(usage.usedFormatted) of \(usage.quotaFormatted)")
    }
}

// MARK: - Drive Filter Types
//
// `DriveCategory` is now a free-form string wrapper rather than a
// closed enum, because the real category list comes from
// `GET /api/categories`. We keep `.all` as a sentinel so binding code
// can compare with `==` for the "no filter" state, and offer a small
// icon lookup table for a few well-known names so they show up nicely
// without us having to ship asset metadata for arbitrary tenants.
struct DriveCategory: Hashable, Identifiable {
    let rawValue: String

    static let all = DriveCategory(rawValue: "All")

    var id: String { rawValue }

    /// Returns a SF Symbol name for a few well-known categories,
    /// `nil` otherwise (the chip will render label-only).
    var icon: String? {
        switch rawValue.lowercased() {
        case "all": return nil
        case "finance": return "chart.line.uptrend.xyaxis"
        case "accounting": return "books.vertical.fill"
        case "bills": return "doc.text.fill"
        case "personal": return "person.fill"
        case "work": return "briefcase.fill"
        case "legal": return "scale.3d"
        case "reports": return "chart.bar.doc.horizontal"
        case "contracts": return "signature"
        case "invoices": return "creditcard"
        default: return nil
        }
    }
}

// File type filter — moved out of the pills row and into the toolbar's filter
// dropdown so the pills can host higher-signal categories instead.
enum DriveFileTypeFilter: String, CaseIterable, Identifiable {
    case all = "All Types"
    case pdfs = "PDFs"
    case spreadsheets = "Spreadsheets"
    case images = "Images"
    case docs = "Documents"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "square.stack.3d.up"
        case .pdfs: return "doc.fill"
        case .spreadsheets: return "tablecells.fill"
        case .images: return "photo.fill"
        case .docs: return "doc.text.fill"
        }
    }
}

enum DriveSort: String, CaseIterable, Identifiable {
    case recent = "Recent"
    case oldest = "Oldest"
    case nameAZ = "Name A–Z"
    case nameZA = "Name Z–A"
    case largest = "Largest"
    case smallest = "Smallest"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .recent: return "clock"
        case .oldest: return "clock.arrow.circlepath"
        case .nameAZ: return "textformat"
        case .nameZA: return "textformat"
        case .largest: return "arrow.down.circle"
        case .smallest: return "arrow.up.circle"
        }
    }
}

enum DriveStatusFilter: String, CaseIterable, Identifiable {
    case all = "All Statuses"
    case ready = "Ready"
    case processing = "Processing"
    case failed = "Failed"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .all: return "circle.dashed"
        case .ready: return "checkmark.circle.fill"
        case .processing: return "clock.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }
}

enum DriveLayout: String, CaseIterable, Identifiable {
    case list
    case grid

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .list: return "list.bullet"
        case .grid: return "square.grid.2x2"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .list: return "List view"
        case .grid: return "Grid view"
        }
    }
}

// MARK: - Drive Filter Bar

private struct DriveFilterBar: View {
    @Binding var category: DriveCategory
    /// Categories pulled from `GET /api/categories`. Empty when the
    /// tenant has no categories yet — in that case the pill row is
    /// suppressed entirely (no fake categories).
    let apiCategories: [CategoryDto]
    @Binding var sort: DriveSort
    @Binding var statusFilter: DriveStatusFilter
    @Binding var fileTypeFilter: DriveFileTypeFilter
    @Binding var layout: DriveLayout

    private var pills: [DriveCategory] {
        [.all] + apiCategories.map { DriveCategory(rawValue: $0.name) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                Text(apiCategories.isEmpty ? " " : "Categories")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)

                Spacer()

                DriveSortMenu(sort: $sort)
                DriveFilterMenu(
                    statusFilter: $statusFilter,
                    fileTypeFilter: $fileTypeFilter
                )
                DriveLayoutToggleControl(layout: $layout)
            }
            .padding(.horizontal, Spacing.lg)

            // No real categories yet → hide the pill row entirely
            // rather than showing fake or empty pills.
            if !apiCategories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Spacing.sm) {
                        ForEach(pills) { option in
                            DriveChip(
                                title: option.rawValue,
                                icon: option.icon,
                                isSelected: category == option
                            ) {
                                HapticManager.shared.selection()
                                withAnimation(.easeInOut(duration: 0.15)) {
                                    category = option
                                }
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                }
            }
        }
    }
}

// MARK: - Sort Menu Button

struct DriveSortMenu: View {
    @Binding var sort: DriveSort

    var body: some View {
        Menu {
            Picker("Sort by", selection: $sort) {
                ForEach(DriveSort.allCases) { option in
                    Label(option.rawValue, systemImage: option.icon)
                        .tag(option)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.mcTextPrimary)
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.mcSurface)
                        .shadow(color: .black.opacity(0.04), radius: 3, x: 0, y: 1)
                )
        }
        .onChange(of: sort) { _, _ in
            HapticManager.shared.selection()
        }
        .accessibilityLabel("Sort: \(sort.rawValue)")
    }
}

// MARK: - Filter Menu Button

struct DriveFilterMenu: View {
    @Binding var statusFilter: DriveStatusFilter
    @Binding var fileTypeFilter: DriveFileTypeFilter

    private var isActive: Bool {
        statusFilter != .all || fileTypeFilter != .all
    }

    private var accessibilitySummary: String {
        // VoiceOver should reflect *what* is filtered, not just that something is.
        switch (fileTypeFilter, statusFilter) {
        case (.all, .all):
            return "Filter"
        case (.all, let status):
            return "Filter active: \(status.rawValue)"
        case (let type, .all):
            return "Filter active: \(type.rawValue)"
        case (let type, let status):
            return "Filter active: \(type.rawValue), \(status.rawValue)"
        }
    }

    var body: some View {
        Menu {
            // Two pickers in a single Menu render as labeled sections — file
            // type on top (the most common axis), status below.
            Picker("File Type", selection: $fileTypeFilter) {
                ForEach(DriveFileTypeFilter.allCases) { option in
                    Label(option.rawValue, systemImage: option.icon)
                        .tag(option)
                }
            }

            Picker("Status", selection: $statusFilter) {
                ForEach(DriveStatusFilter.allCases) { option in
                    Label(option.rawValue, systemImage: option.icon)
                        .tag(option)
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isActive ? Color.mcAccent : Color.mcTextPrimary)
                .frame(width: 32, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isActive ? Color.mcAccent.opacity(0.12) : Color.mcSurface)
                        .shadow(color: .black.opacity(0.04), radius: 3, x: 0, y: 1)
                )
        }
        .onChange(of: statusFilter) { _, _ in
            HapticManager.shared.selection()
        }
        .onChange(of: fileTypeFilter) { _, _ in
            HapticManager.shared.selection()
        }
        .accessibilityLabel(accessibilitySummary)
    }
}

// MARK: - Layout Toggle

struct DriveLayoutToggleControl: View {
    @Binding var layout: DriveLayout
    @Namespace private var toggleNamespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(DriveLayout.allCases) { option in
                Button {
                    guard layout != option else { return }
                    HapticManager.shared.selection()
                    withAnimation(.smooth(duration: 0.25, extraBounce: 0.1)) {
                        layout = option
                    }
                } label: {
                    Image(systemName: option.icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(layout == option ? Color.mcTextPrimary : Color.mcTextSecondary)
                        .frame(width: 36, height: 28)
                        .background {
                            if layout == option {
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.mcSurface)
                                    .shadow(color: .black.opacity(0.05), radius: 3, x: 0, y: 1)
                                    .matchedGeometryEffect(id: "layout-toggle-indicator", in: toggleNamespace)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(option.accessibilityLabel)
                .accessibilityAddTraits(layout == option ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.mcDivider.opacity(0.4))
        )
    }
}

private struct DriveChip: View {
    let title: String
    let icon: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                }
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
            }
            .foregroundStyle(isSelected ? .white : Color.mcTextSecondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(
                Capsule().fill(isSelected ? Color.mcAccent : Color.mcSurface)
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : Color.primary.opacity(0.10), lineWidth: 0.6)
            )
        }
        .pressAnimation()
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// `DocumentRow` and `DocumentDetailSheet` live in
// `DocumentRow.swift` — both `DriveView` and `FolderDetailView`
// render the same set of file affordances.

// MARK: - DriveSearchField

private struct DriveSearchField: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)

            TextField("Search documents", text: $text)
                .font(.system(size: 15))
                .foregroundStyle(Color.mcTextPrimary)
                .tint(Color.mcAccent)
                .focused($isFocused)
                .submitLabel(.search)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)

            if !text.isEmpty {
                Button {
                    HapticManager.shared.light()
                    text = ""
                    isFocused = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.mcTextSecondary.opacity(0.7))
                }
                .accessibilityLabel("Clear search")
                .transition(.opacity)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, 12)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
        .cardShadowLight()
        .animation(.smooth(duration: 0.18), value: text.isEmpty)
    }
}

// MARK: - ErrorToast

struct ErrorToast: View {
    let message: String

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.mcDestructive)

            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.mcTextPrimary)
                .lineLimit(2)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous)
                .stroke(Color.mcDestructive.opacity(0.35), lineWidth: 0.8)
        )
        .cardShadow()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(message)")
    }
}

#Preview {
    DriveView()
        .environmentObject(AppState())
}

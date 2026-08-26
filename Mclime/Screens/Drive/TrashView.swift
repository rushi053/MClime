import SwiftUI

// MARK: - TrashView

struct TrashView: View {
    @StateObject private var viewModel: TrashViewModel
    @State private var showEmptyTrashConfirm = false

    // Selection mode — same pattern as DriveView. `nil` = not
    // selecting. The trailing toolbar slot swaps between
    // "Empty Trash" / "Select" / "Done" based on this state.
    @State private var selectedIds: Set<String>?
    @State private var showBulkRestoreConfirm = false
    @State private var showBulkDeleteForeverConfirm = false

    /// Constructs the screen with a fresh `TrashViewModel` parented
    /// to the supplied `AppState`. We take `appState` rather than a
    /// pre-built VM so the call sites (Drive tab, Settings) don't
    /// need to manage VM lifetime themselves — `@StateObject` keeps
    /// it alive for as long as this view is in the navigation stack.
    init(appState: AppState) {
        _viewModel = StateObject(wrappedValue: TrashViewModel(appState: appState))
    }

    var body: some View {
        DetailScreen("Trash", trailing: trailingControls) {
            if viewModel.trashedDocuments.isEmpty {
                EmptyStateView.noTrashItems()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: Spacing.md) {
                        ForEach(viewModel.trashedDocuments) { document in
                            TrashItemRow(
                                document: document,
                                selection: selectionBinding(for: document),
                                onRestore: { viewModel.restore(document) },
                                onDelete: { viewModel.permanentlyDelete(document) }
                            )
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, Spacing.xs)
                    .padding(.bottom, 120)
                }
                .refreshable {
                    await viewModel.refresh()
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selectedIds != nil {
                bulkActionBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.25), value: selectedIds != nil)
        .task {
            // Pull the latest trash list every time the screen
            // appears — the active list might have changed since
            // the user last visited.
            await viewModel.load()
        }
        .alert("Empty Trash?", isPresented: $showEmptyTrashConfirm) {
            Button("Delete All", role: .destructive) {
                viewModel.emptyTrash()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently delete \(viewModel.trashedDocuments.count) item\(viewModel.trashedDocuments.count == 1 ? "" : "s"). This action cannot be undone.")
        }
        .alert(bulkRestoreConfirmTitle, isPresented: $showBulkRestoreConfirm) {
            Button("Restore") {
                let ids = Array(selectedIds ?? [])
                Task {
                    await viewModel.bulkRestore(ids: ids)
                    exitSelectionMode()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Restore these items to your drive.")
        }
        .alert(bulkDeleteForeverConfirmTitle, isPresented: $showBulkDeleteForeverConfirm) {
            Button("Delete Forever", role: .destructive) {
                let ids = Array(selectedIds ?? [])
                Task {
                    await viewModel.bulkPermanentlyDelete(ids: ids)
                    exitSelectionMode()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This action cannot be undone.")
        }
    }

    // MARK: - Top trailing slot
    //
    // Three states based on `selectedIds`:
    //   • selecting   → "Done" button (exit selection mode)
    //   • not selecting, items present → menu with Select / Empty Trash
    //   • not selecting, empty trash    → no trailing chrome
    private var trailingControls: AnyView? {
        if selectedIds != nil {
            return AnyView(
                Button("Done") {
                    HapticManager.shared.light()
                    exitSelectionMode()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
                .accessibilityLabel("Done selecting")
            )
        }

        guard !viewModel.trashedDocuments.isEmpty else { return nil }

        return AnyView(
            Menu {
                Button {
                    HapticManager.shared.light()
                    enterSelectionMode()
                } label: {
                    Label("Select", systemImage: "checkmark.circle")
                }

                Divider()

                Button(role: .destructive) {
                    HapticManager.shared.medium()
                    showEmptyTrashConfirm = true
                } label: {
                    Label("Empty Trash", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.mcAccent)
            }
            .accessibilityLabel("Trash options")
        )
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

    private func enterSelectionMode() { selectedIds = [] }
    private func exitSelectionMode() { selectedIds = nil }

    private var liveSelectedDocuments: [Document] {
        guard let selectedIds else { return [] }
        return viewModel.trashedDocuments.filter { selectedIds.contains($0.id) }
    }

    private var bulkRestoreConfirmTitle: String {
        let count = selectedIds?.count ?? 0
        return count <= 1 ? "Restore Item?" : "Restore \(count) Items?"
    }

    private var bulkDeleteForeverConfirmTitle: String {
        let count = selectedIds?.count ?? 0
        return count <= 1 ? "Delete Item Forever?" : "Delete \(count) Items Forever?"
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
                    isEnabled: !viewModel.trashedDocuments.isEmpty,
                    action: {
                        if liveSelectedDocuments.count == viewModel.trashedDocuments.count {
                            selectedIds = []
                        } else {
                            selectedIds = Set(viewModel.trashedDocuments.map(\.id))
                        }
                    }
                ),
                SelectionAction(
                    id: "restore",
                    label: "Restore",
                    systemImage: "arrow.uturn.backward.circle",
                    action: { showBulkRestoreConfirm = true }
                ),
                SelectionAction(
                    id: "delete-forever",
                    label: "Delete",
                    systemImage: "trash",
                    style: .destructive,
                    action: { showBulkDeleteForeverConfirm = true }
                )
            ]
        )
    }
}

// MARK: - TrashItemRow
//
// Renders a single trashed document. Two visual modes:
//   • normal: file icon + name + size + per-row Restore / Delete buttons
//   • selecting: leading checkmark + tap-to-toggle, per-row buttons hidden
// Switching is driven by the optional `selection` binding — `nil` =
// normal mode.

private struct TrashItemRow: View {
    let document: Document
    let selection: SelectionBinding?
    let onRestore: () -> Void
    let onDelete: () -> Void

    private var isSelecting: Bool { selection != nil }

    var body: some View {
        // Conditional wrapper: only wrap the card in a Button when
        // selecting. In normal mode the row isn't tappable as a whole
        // — only the Restore / Delete affordances are. This avoids
        // SwiftUI's nested-Button gesture-routing weirdness where the
        // inner buttons can occasionally swallow each other's taps.
        Group {
            if let selection {
                Button {
                    HapticManager.shared.light()
                    selection.toggle()
                } label: {
                    cardContent(selection: selection)
                }
                .buttonStyle(.plain)
            } else {
                cardContent(selection: nil)
            }
        }
        .animation(.smooth(duration: 0.18), value: isSelecting)
    }

    @ViewBuilder
    private func cardContent(selection: SelectionBinding?) -> some View {
        HStack(spacing: Spacing.base) {
            if let selection {
                SelectionCheckmark(isSelected: selection.isSelected)
                    .transition(.scale.combined(with: .opacity))
            }

            FileTypeIcon(type: document.fileType, size: 44)

            VStack(alignment: .leading, spacing: 5) {
                Text(document.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineLimit(1)

                Text(document.fileSize.formattedFileSize())
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
            }

            Spacer()

            if selection == nil {
                HStack(spacing: Spacing.base) {
                    Button(action: onRestore) {
                        Image(systemName: "arrow.uturn.backward.circle")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.mcAccent)
                    }
                    .accessibilityLabel("Restore \(document.title)")

                    Button(action: onDelete) {
                        Image(systemName: "trash.fill")
                            .font(.system(size: 20))
                            .foregroundStyle(Color.mcDestructive)
                    }
                    .accessibilityLabel("Permanently delete \(document.title)")
                }
            }
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.lg)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
    }
}

#Preview {
    NavigationStack {
        TrashView(appState: AppState())
    }
}

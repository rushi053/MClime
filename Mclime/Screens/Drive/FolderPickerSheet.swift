import SwiftUI

// MARK: - FolderPickerSheet
//
// Modal "where do you want to move this?" picker. Used by both
// document-move and folder-move flows. The sheet renders a folder
// hierarchy that the user navigates into; tapping "Move here"
// commits to whichever folder is currently displayed (or root).
//
// Hierarchy is fetched lazily via `FolderService.listFolders(parentFolderId:)`
// so the sheet doesn't pre-load the whole tree.
//
// Disabled targets:
//   • the document/folder's *current* parent (no-op)
//   • the moving folder itself
//   • the moving folder's id when it appears in the list (can't
//     move a folder into itself)
// Anything else is allowed; the server enforces deeper invariants
// (e.g. "can't move a folder into its own descendant") and we
// surface those messages verbatim if they come back.

struct FolderPickerSheet: View {
    enum MoveTarget {
        case document(Document)
        case folder(FolderDto)

        var title: String {
            switch self {
            case .document(let d): return d.title
            case .folder(let f): return f.name
            }
        }

        /// Where the moving item currently lives. We disable picking
        /// this exact location since "move to current parent" is a
        /// no-op the server would reject anyway.
        var currentParentId: String? {
            switch self {
            case .document: return nil // we don't track per-doc parent locally; allow any
            case .folder(let f): return f.parentFolderId
            }
        }

        /// Folder id we must NOT allow as a destination (can't move a
        /// folder into itself). Only relevant for folder moves.
        var disallowedTargetId: String? {
            switch self {
            case .document: return nil
            case .folder(let f): return f.id
            }
        }
    }

    let target: MoveTarget
    /// Called when the user picks a destination. `nil` means "root".
    /// Sheet auto-dismisses afterwards.
    let onPick: (String?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var path: [FolderDto] = []
    @State private var folders: [FolderDto] = []
    @State private var isLoading: Bool = false
    @State private var loadError: String?

    private let folderService: FolderService = .shared

    private var currentFolderId: String? { path.last?.id }
    private var currentFolderName: String { path.last?.name ?? "Drive" }

    private var canMoveHere: Bool {
        // Don't allow committing to the place the item already lives.
        if target.currentParentId == currentFolderId { return false }
        // Folder-into-self is rejected even at the chosen-parent level.
        if let disallowed = target.disallowedTargetId, disallowed == currentFolderId {
            return false
        }
        return true
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                breadcrumbs
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, Spacing.md)
                    .padding(.bottom, Spacing.sm)

                Divider()

                Group {
                    if isLoading && folders.isEmpty {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let loadError {
                        VStack(spacing: Spacing.md) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 28))
                                .foregroundStyle(Color.mcDestructive)
                            Text(loadError)
                                .font(.system(size: 14))
                                .foregroundStyle(Color.mcTextSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, Spacing.xl)
                            Button("Try again") {
                                Task { await loadFolders() }
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Color.mcAccent)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if folders.isEmpty {
                        VStack(spacing: Spacing.sm) {
                            FolderIcon(size: 56)
                            Text(currentFolderId == nil
                                 ? "No folders yet"
                                 : "This folder has no subfolders")
                                .font(.system(size: 14))
                                .foregroundStyle(Color.mcTextSecondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            VStack(spacing: Spacing.sm) {
                                ForEach(folders) { folder in
                                    folderRow(folder)
                                }
                            }
                            .padding(Spacing.lg)
                        }
                    }
                }
            }
            .background(Color.mcBackground.ignoresSafeArea())
            .navigationTitle("Move to…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        HapticManager.shared.light()
                        dismiss()
                    }
                    .foregroundStyle(Color.mcAccent)
                }
            }
            .safeAreaInset(edge: .bottom) {
                moveHereBar
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.md)
                    .background(Color.mcSurface.opacity(0.96))
                    .overlay(
                        Rectangle()
                            .fill(Color.mcDivider.opacity(0.5))
                            .frame(height: 0.5),
                        alignment: .top
                    )
            }
            .task {
                await loadFolders()
            }
        }
    }

    // MARK: - Breadcrumbs

    private var breadcrumbs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                breadcrumbButton(label: "Drive", isCurrent: path.isEmpty) {
                    path = []
                    Task { await loadFolders() }
                }

                ForEach(path.indices, id: \.self) { index in
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary.opacity(0.6))

                    breadcrumbButton(
                        label: path[index].name,
                        isCurrent: index == path.count - 1
                    ) {
                        path = Array(path.prefix(index + 1))
                        Task { await loadFolders() }
                    }
                }
            }
        }
    }

    private func breadcrumbButton(
        label: String,
        isCurrent: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticManager.shared.light()
            action()
        } label: {
            Text(label)
                .font(.system(size: 14, weight: isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? Color.mcTextPrimary : Color.mcAccent)
                .lineLimit(1)
        }
        .buttonStyle(.plain)
        .disabled(isCurrent)
    }

    // MARK: - Rows

    @ViewBuilder
    private func folderRow(_ folder: FolderDto) -> some View {
        let isDisallowed = folder.id == target.disallowedTargetId

        Button {
            guard !isDisallowed else { return }
            HapticManager.shared.light()
            path.append(folder)
            Task { await loadFolders() }
        } label: {
            HStack(spacing: Spacing.base) {
                FolderIcon(size: 40)

                Text(folder.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isDisallowed ? Color.mcTextSecondary : Color.mcTextPrimary)
                    .lineLimit(1)

                Spacer()

                if isDisallowed {
                    Text("Source")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.mcTextSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.mcDivider.opacity(0.6))
                        .clipShape(Capsule())
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary.opacity(0.6))
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
            .opacity(isDisallowed ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisallowed)
        .accessibilityLabel(folder.name)
        .accessibilityHint(isDisallowed ? "Cannot move into itself" : "Open folder")
    }

    // MARK: - Move-here bar

    private var moveHereBar: some View {
        Button {
            HapticManager.shared.success()
            onPick(currentFolderId)
            dismiss()
        } label: {
            HStack {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 14, weight: .semibold))
                Text("Move \"\(target.title.truncated(to: 28))\" to \(currentFolderName)")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.base)
            .background(canMoveHere ? Color.mcAccent : Color.mcTextSecondary.opacity(0.4))
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
        }
        .buttonStyle(.plain)
        .pressAnimation()
        .disabled(!canMoveHere)
        .accessibilityLabel("Move to \(currentFolderName)")
    }

    // MARK: - Loading

    private func loadFolders() async {
        isLoading = true
        loadError = nil
        do {
            let result = try await folderService.listFolders(parentFolderId: currentFolderId)
            self.folders = result.sorted {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        } catch {
            self.folders = []
            self.loadError = (error as? APIError)?.errorDescription
                ?? error.localizedDescription
        }
        isLoading = false
    }
}

// MARK: - String helpers

private extension String {
    /// Trims to `n` characters with an ellipsis. Used for compact
    /// affordance labels where the full filename would overflow.
    func truncated(to n: Int) -> String {
        guard count > n else { return self }
        return String(prefix(max(0, n - 1))) + "…"
    }
}

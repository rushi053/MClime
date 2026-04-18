import SwiftUI

// MARK: - TrashView

struct TrashView: View {
    @ObservedObject var viewModel: DriveViewModel
    @State private var showEmptyTrashConfirm = false

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            if viewModel.trashedDocuments.isEmpty {
                EmptyStateView.noTrashItems()
            } else {
                ScrollView {
                    VStack(spacing: Spacing.md) {
                        ForEach(viewModel.trashedDocuments) { document in
                            TrashItemRow(document: document) {
                                viewModel.restoreDocument(document)
                            } onDelete: {
                                viewModel.permanentlyDelete(document)
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, Spacing.lg)
                    .padding(.bottom, 100)
                }
            }
        }
        .navigationTitle("Trash")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if !viewModel.trashedDocuments.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Empty Trash") {
                        showEmptyTrashConfirm = true
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.mcDestructive)
                    .accessibilityLabel("Empty all trash")
                }
            }
        }
        .alert("Empty Trash?", isPresented: $showEmptyTrashConfirm) {
            Button("Delete All", role: .destructive) {
                viewModel.emptyTrash()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This will permanently delete \(viewModel.trashedDocuments.count) item\(viewModel.trashedDocuments.count == 1 ? "" : "s"). This action cannot be undone.")
        }
    }
}

// MARK: - TrashItemRow

private struct TrashItemRow: View {
    let document: Document
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: Spacing.base) {
            FileTypeIcon(type: document.fileType, size: 44)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(document.displayName)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineLimit(1)

                Text(document.sizeBytes.formattedFileSize())
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
            }

            Spacer()

            HStack(spacing: Spacing.base) {
                Button(action: onRestore) {
                    Image(systemName: "arrow.uturn.backward.circle")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.mcAccent)
                }
                .accessibilityLabel("Restore \(document.name)")

                Button(action: onDelete) {
                    Image(systemName: "trash.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.mcDestructive)
                }
                .accessibilityLabel("Permanently delete \(document.name)")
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
        TrashView(viewModel: DriveViewModel(appState: AppState()))
    }
}

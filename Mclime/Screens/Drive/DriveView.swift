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
                Task { await viewModel?.loadDocuments() }
            }
        }
    }
}

// MARK: - DriveRootView

private struct DriveRootView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject var viewModel: DriveViewModel

    var body: some View {
        NavigationStack {
            ZStack {
                Color.mcBackground.ignoresSafeArea()

                Group {
                    if viewModel.isLoading {
                        loadingSkeleton
                    } else {
                        driveContent
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: viewModel.isLoading)
            }
            .navigationDestination(isPresented: $viewModel.showTrash) {
                TrashView(viewModel: viewModel)
            }
            .sheet(isPresented: $viewModel.showUploadSheet) {
                UploadSheetView()
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .alert("Delete Document?", isPresented: $viewModel.showDeleteConfirm, presenting: viewModel.documentToDelete) { doc in
                Button("Delete", role: .destructive) {
                    viewModel.deleteDocument(doc)
                }
                Button("Cancel", role: .cancel) {}
            } message: { doc in
                Text("\"\(doc.name)\" will be moved to Trash.")
            }
        }
    }

    // MARK: - Drive Content

    private var driveContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // MARK: Header
                HStack(alignment: .center) {
                    Text("Drive")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)

                    Spacer()

                    MCIconButton(
                        icon: "plus",
                        size: 48,
                        iconSize: 20,
                        foregroundColor: .white,
                        backgroundColor: Color.mcAccent
                    ) {
                        viewModel.showUploadSheet = true
                    }
                    .accessibilityLabel("Upload document")
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.xl)
                .padding(.bottom, Spacing.xl)

                // MARK: Storage Card
                StorageCard(user: appState.currentUser)
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)

                // MARK: Sort By
                DriveFilterBar(selection: $viewModel.sortFilter)
                    .padding(.bottom, Spacing.xl)

                // MARK: File list
                if viewModel.filteredDocuments.isEmpty {
                    EmptyStateView.noDriveFiles {
                        viewModel.showUploadSheet = true
                    }
                    .padding(.top, Spacing.xxxl)
                } else {
                    VStack(spacing: Spacing.md) {
                        ForEach(viewModel.filteredDocuments) { document in
                            FileListRow(document: document) {
                                viewModel.confirmDelete(document)
                            }
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                }

                Spacer().frame(height: 120)
            }
        }
        .refreshable {
            await viewModel.refresh()
        }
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
    let user: User

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.base) {
            HStack {
                Text("Storage")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)

                Spacer()

                Text("\(user.storageUsedFormatted) / \(user.storageLimitFormatted)")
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
                        .frame(width: geo.size.width * user.storageProgress, height: 10)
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
        .accessibilityLabel("Storage used: \(user.storageUsedFormatted) of \(user.storageLimitFormatted)")
    }
}

// MARK: - Drive Filter Bar

enum DriveSort: String, CaseIterable, Identifiable {
    case all = "All"
    case pdfs = "PDFs"
    case spreadsheets = "Spreadsheets"
    case images = "Images"
    case docs = "Documents"

    var id: String { rawValue }
}

private struct DriveFilterBar: View {
    @Binding var selection: DriveSort

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text("Sort by")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
                .padding(.horizontal, Spacing.lg)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(DriveSort.allCases) { filter in
                        DriveChip(
                            title: filter.rawValue,
                            icon: chipIcon(for: filter),
                            isSelected: selection == filter
                        ) {
                            HapticManager.shared.selection()
                            withAnimation(.easeInOut(duration: 0.15)) {
                                selection = filter
                            }
                        }
                    }
                }
                .padding(.horizontal, Spacing.lg)
            }
        }
    }

    private func chipIcon(for filter: DriveSort) -> String? {
        switch filter {
        case .all: return nil
        case .pdfs: return "doc.fill"
        case .spreadsheets: return "tablecells.fill"
        case .images: return "photo.fill"
        case .docs: return "doc.text.fill"
        }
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
            .clipShape(Capsule())
            .cardShadowLight()
        }
        .pressAnimation()
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - FileListRow

private struct FileListRow: View {
    let document: Document
    let onDelete: () -> Void
    @State private var showMoreMenu = false

    var body: some View {
        DocumentCard(document: document)
            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("Delete", systemImage: "trash")
                }

                Button {
                    showMoreMenu = true
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .tint(Color.mcTextSecondary)
            }
            .confirmationDialog(document.name, isPresented: $showMoreMenu, titleVisibility: .visible) {
                Button("Rename") { HapticManager.shared.light() }
                Button("Duplicate") { HapticManager.shared.light() }
                Button("Get Info") { HapticManager.shared.light() }
                Button("Cancel", role: .cancel) {}
            }
    }
}

#Preview {
    DriveView()
        .environmentObject(AppState())
}

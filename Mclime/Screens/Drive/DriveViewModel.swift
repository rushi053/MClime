import SwiftUI
import Combine

// MARK: - DriveViewModel

@MainActor
final class DriveViewModel: ObservableObject {
    @Published var documents: [Document] = []
    @Published var trashedDocuments: [Document] = []
    @Published var isLoading: Bool = false
    @Published var isRefreshing: Bool = false
    @Published var showUploadSheet: Bool = false
    @Published var showTrash: Bool = false
    @Published var documentToDelete: Document?
    @Published var showDeleteConfirm: Bool = false
    @Published var sortFilter: DriveSort = .all

    var filteredDocuments: [Document] {
        switch sortFilter {
        case .all: return documents
        case .pdfs: return documents.filter { $0.fileType == .pdf }
        case .spreadsheets: return documents.filter { $0.fileType == .excel }
        case .images: return documents.filter { $0.fileType == .image }
        case .docs: return documents.filter { $0.fileType == .word }
        }
    }

    // MARK: Dependencies
    private let api = APIService.shared
    private let appState: AppState

    init(appState: AppState) {
        self.appState = appState
        self.documents = appState.documents
        self.trashedDocuments = appState.trashedDocuments
    }

    // MARK: - Load

    func loadDocuments() async {
        guard !isRefreshing else { return }
        isLoading = documents.isEmpty
        do {
            let fetched = try await api.fetchDocuments()
            withAnimation(.easeInOut(duration: 0.2)) {
                documents = fetched
                isLoading = false
                appState.documents = fetched
            }
        } catch {
            isLoading = false
        }
    }

    func refresh() async {
        isRefreshing = true
        HapticManager.shared.light()
        do {
            let fetched = try await api.fetchDocuments()
            withAnimation {
                documents = fetched
                appState.documents = fetched
            }
            HapticManager.shared.success()
        } catch {
            HapticManager.shared.error()
        }
        isRefreshing = false
    }

    // MARK: - Delete

    func confirmDelete(_ document: Document) {
        documentToDelete = document
        showDeleteConfirm = true
        HapticManager.shared.medium()
    }

    func deleteDocument(_ document: Document) {
        withAnimation {
            documents.removeAll { $0.id == document.id }
            trashedDocuments.insert(document, at: 0)
            appState.documents = documents
            appState.trashedDocuments = trashedDocuments
        }
        HapticManager.shared.success()

        // TODO: Phase 2 — call api.deleteDocument(id:) and handle failure by re-inserting
    }

    // MARK: - Trash Management

    func restoreDocument(_ document: Document) {
        withAnimation {
            trashedDocuments.removeAll { $0.id == document.id }
            documents.insert(document, at: 0)
            appState.documents = documents
            appState.trashedDocuments = trashedDocuments
        }
        HapticManager.shared.success()
    }

    func permanentlyDelete(_ document: Document) {
        withAnimation {
            trashedDocuments.removeAll { $0.id == document.id }
            appState.trashedDocuments = trashedDocuments
        }
        HapticManager.shared.medium()
    }

    func emptyTrash() {
        withAnimation {
            trashedDocuments = []
            appState.trashedDocuments = []
        }
        HapticManager.shared.heavy()
    }
}

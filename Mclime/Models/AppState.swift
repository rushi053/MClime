import SwiftUI
import Combine

// MARK: - AppState

@MainActor
final class AppState: ObservableObject {
    @Published var currentUser: User = .placeholder
    @Published var forceDarkMode: Bool = false
    @Published var selectedTab: TabSelection = .search
    @Published var documents: [Document] = Document.placeholderData
    @Published var trashedDocuments: [Document] = Document.trashData
}

import SwiftUI
import Combine

// MARK: - SettingsViewModel

@MainActor
final class SettingsViewModel: ObservableObject {
    // MARK: State
    @Published var isAPIKeyVisible: Bool = false
    @Published var showClearCacheConfirm: Bool = false
    @Published var cacheCleared: Bool = false
    @Published var showSignOutConfirm: Bool = false

    // MARK: Computed

    func maskedAPIKey(_ key: String) -> String {
        guard key.count > 8 else { return String(repeating: "•", count: key.count) }
        let visible = String(key.suffix(4))
        return String(repeating: "•", count: key.count - 4) + visible
    }

    // MARK: Actions

    func copyAPIKey(_ key: String) {
        UIPasteboard.general.string = key
        HapticManager.shared.success()
    }

    func clearCache() {
        StorageService.shared.clearCache()
        withAnimation {
            cacheCleared = true
        }
        HapticManager.shared.success()
        // Reset after 2s
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            cacheCleared = false
        }
    }

    func signOut() {
        // TODO: Phase 2 — clear tokens, navigate to auth screen
        HapticManager.shared.medium()
    }
}

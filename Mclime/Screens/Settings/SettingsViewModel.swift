import SwiftUI
import Combine

// MARK: - SettingsViewModel
//
// Holds local UI state for the Settings screen. Sign-out is performed
// directly via `AppState.signOut()` so the keychain clear + auth-flow
// transition stay in one place.

@MainActor
final class SettingsViewModel: ObservableObject {
    @Published var showSignOutConfirm: Bool = false
}

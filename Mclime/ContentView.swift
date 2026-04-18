import SwiftUI

// MARK: - ContentView
// Root view. Hosts the custom tab bar and manages which screen is shown.

struct ContentView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.mcBackground.ignoresSafeArea()

            // Screen content — each view manages its own NavigationStack
            Group {
                switch appState.selectedTab {
                case .search:
                    SearchView()
                        .transition(.opacity)
                case .drive:
                    DriveView()
                        .transition(.opacity)
                case .settings:
                    SettingsView()
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: appState.selectedTab)

            // Floating custom tab bar
            CustomTabBar(selectedTab: $appState.selectedTab)
                .padding(.bottom, bottomPadding)
        }
        .ignoresSafeArea(.keyboard)
        .preferredColorScheme(appState.forceDarkMode ? .dark : nil)
    }

    // Extra bottom padding on devices without a home indicator (older iPhones without notch)
    private var bottomPadding: CGFloat { Spacing.sm }
}

#Preview {
    ContentView()
        .environmentObject(AppState())
}

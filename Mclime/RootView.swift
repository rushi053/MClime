import SwiftUI

// MARK: - RootView
//
// Top-level scene content. Decides whether the user sees:
//
//   • a brief launch splash (while `AppState.bootstrap()` restores
//     keychain tokens and hydrates the profile),
//   • the first-launch onboarding carousel,
//   • the auth flow, or
//   • the main app shell.
//
// Crossfading between these states keeps the launch experience
// continuous — no jarring cut from splash to content, no flash of the
// auth screen for an already-signed-in user.
//
// Onboarding gating note: the carousel is shown for *anyone* who
// hasn't completed it, including users who are already authenticated
// when the flag is missing (e.g. they upgraded from a build that
// predates the flag). Skipping/finishing flips the persisted flag and
// fades into whichever real surface comes next.

struct RootView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ZStack {
            if appState.isLaunching {
                LaunchSplashView()
                    .transition(.opacity)
            } else if !appState.hasCompletedOnboarding {
                OnboardingFlowView()
                    .transition(.opacity)
            } else if appState.isAuthenticated {
                ContentView()
                    .transition(.opacity)
            } else {
                AuthFlowView()
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.4), value: appState.isLaunching)
        .animation(.smooth(duration: 0.45), value: appState.hasCompletedOnboarding)
        .animation(.smooth(duration: 0.45), value: appState.isAuthenticated)
    }
}

// MARK: - LaunchSplashView
//
// Minimal centered logo on the brand background, sized to read as a
// natural extension of the iOS launch screen. Displayed only during
// the (typically <100ms) bootstrap window — anything fancier would be
// over-engineered for what should feel like a continuation of the
// launch image rather than a screen of its own.

private struct LaunchSplashView: View {
    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()
            Image("mcLogo")
                .resizable()
                .scaledToFit()
                .frame(height: 44)
                .accessibilityLabel("M'Clime")
                .accessibilityAddTraits(.isImage)
        }
    }
}

#Preview {
    RootView()
        .environmentObject(AppState())
}

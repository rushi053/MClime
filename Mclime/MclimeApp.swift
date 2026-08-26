import SwiftUI
import UIKit

@main
struct MclimeApp: App {
    @StateObject private var appState = AppState()

    // The AppDelegate exists primarily for background URLSession
    // wake-up: iOS calls `application(_:handleEventsForBackgroundURLSession:)`
    // on the UIApplicationDelegate, which SwiftUI's `App` protocol
    // doesn't expose. Everything else (deep links, appearance) stays
    // on the SwiftUI side via `.onOpenURL` / scene modifiers.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(appState)
                // Drives appearance for the root tab views. `AppAppearance`
                // returns `nil` for `.system`, which tells SwiftUI to follow
                // the iOS-level setting and react live to system changes.
                // Pushed detail screens additionally re-apply on their own
                // host controller (see `HostControllerAppearance` in
                // Utils/Helpers.swift) because iOS 26 does not always
                // propagate this scene-level preference through a
                // `NavigationStack` push chain.
                .preferredColorScheme(appState.appearanceMode.colorScheme)
                // Mirrors the same preference onto `UIWindow.overrideUserInterfaceStyle`
                // so the status bar, safe-area underlay, and any UIKit
                // chrome stay in sync. Owned at the scene root — never
                // touched from inside detail screens — so it never
                // invalidates window-level layout while a tab transition
                // is in flight.
                .background(AppWindowAppearance(appearance: appState.appearanceMode))
                // Bootstrap restores any persisted auth tokens from the
                // Keychain and (if present) hydrates the user's profile
                // before the auth flow has a chance to flash. Runs as
                // a `.task` so SwiftUI cancels it if the scene is torn
                // down mid-launch.
                //
                // After bootstrap completes we run the upload-record
                // reattach pass — this resolves any uploads left in
                // the persistent store from a previous run (finalises
                // multiparts that completed in the background, drops
                // anything that didn't survive). Reattach has its own
                // auth requirement, so it must run *after* bootstrap.
                .task {
                    await appState.bootstrap()
                    await UploadCoordinator.shared.reattachOnLaunch()
                }
                // Reset / Verify deep links arrive here. The URL is
                // handed to `AppState`, which exposes a published
                // `pendingDeepLink` that the auth flow consumes to
                // present the appropriate screen.
                .onOpenURL { url in
                    appState.handleIncomingURL(url)
                }
        }
    }
}

/// Reflects `AppState.appearanceMode` onto every connected window's
/// `overrideUserInterfaceStyle`. Runs at the scene root and only mutates
/// when the resolved style actually changes (idempotency guard inside),
/// so it cannot collide with tab transitions or with the destination-
/// level host-controller override used by `DetailScreen`.
///
/// For `.system` mode we set `.unspecified` on the window so it inherits
/// from the scene's trait collection — which means iOS handles live
/// system theme changes for us, no manual observation needed.
private struct AppWindowAppearance: UIViewRepresentable {
    let appearance: AppAppearance
    /// Reading `colorScheme` here makes this representable depend on the
    /// scene's resolved color scheme, so SwiftUI re-invokes
    /// `updateUIView` when the user toggles dark mode in iOS Settings
    /// while we're in `.system` mode.
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {
        let resolved = appearance.uiInterfaceStyle
        DispatchQueue.main.async {
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows where window.overrideUserInterfaceStyle != resolved {
                    window.overrideUserInterfaceStyle = resolved
                }
            }
        }
    }
}

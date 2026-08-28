import SwiftUI
import UIKit

// MARK: - ContentView
// Root view. Uses the native iOS 26 `TabView` + `Tab(value:)` API so the
// tab bar renders with the system's Liquid Glass material — the same look
// you get in Music, News, and App Store. The system handles all safe-area
// insets, blur, scroll-edge effects, and minimize-on-scroll for us.
//
// Appearance (light/dark) is owned by `MclimeApp` at the scene root.

struct ContentView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        tabContent
            // Haptic on tab change to match the tactile feel of native bars.
            .onChange(of: appState.selectedTab) { _, _ in
                HapticManager.shared.selection()
            }
            // Tap-anywhere-to-dismiss for the keyboard, installed at the
            // UIWindow level so it never competes with any SwiftUI gesture
            // (text selection long-press, buttons, scroll, drag, etc.).
            // See `KeyboardDismissOnTap` for the gory details.
            .background(KeyboardDismissOnTap())
    }

    @ViewBuilder
    private var tabContent: some View {
        let tabs = TabView(selection: $appState.selectedTab) {
            Tab("Search", systemImage: "magnifyingglass", value: TabSelection.search) {
                SearchView()
            }

            Tab("Drive", systemImage: "folder", value: TabSelection.drive) {
                DriveView()
            }

            Tab("Settings", systemImage: "gearshape", value: TabSelection.settings) {
                SettingsView()
            }
        }

        // iOS 26 native tab-bar behavior used by Music, News, and App Store:
        // the bar collapses into a single capsule while scrolling down through
        // content and re-expands when scrolling back up. Gives long-form
        // content (the Q&A view, the Drive list) more vertical breathing room.
        // Wrapped in `#available` so the project still compiles cleanly even
        // when an older SDK is used for tooling.
        if #available(iOS 26.0, *) {
            tabs.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            tabs
        }
    }
}

// MARK: - KeyboardDismissOnTap
//
// Adds a window-level `UITapGestureRecognizer` that dismisses the keyboard
// on any tap anywhere in the app — without ever stealing touches from
// other recognizers. Three rules make this work:
//
//   • `cancelsTouchesInView = false` lets the original touch travel through
//     to whatever view is underneath (button, TextField, scroll view, the
//     UITextView that backs `Text.textSelection(.enabled)`, etc.).
//   • `shouldRecognizeSimultaneouslyWith` returning `true` tells UIKit
//     this recognizer is happy to fire alongside any other recognizer,
//     including the system's text-selection long-press, so neither one
//     gets cancelled by the other.
//   • `shouldReceive` returns `false` for hits inside a text field /
//     text view. A simultaneous tap on those views used to resign first
//     responder on the same touch iOS uses to present the Paste / Select
//     edit menu, so the menu never stayed up.
//
// We tried the SwiftUI equivalent (`.simultaneousGesture(TapGesture())`)
// at this same spot and it broke `Text.textSelection(.enabled)` — SwiftUI
// resolves competing gesture priorities differently from UIKit and was
// stealing the long-press needed to start a selection.
private struct KeyboardDismissOnTap: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        WindowAwareTapView(coordinator: context.coordinator)
    }

    func updateUIView(_ uiView: UIView, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        @objc func handleTap() {
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil, from: nil, for: nil
            )
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldReceive touch: UITouch
        ) -> Bool {
            // A window tap on a text input resigns first responder on the
            // same touch iOS uses to show Paste / Select. That makes the
            // system edit menu flash away or never appear — exactly the
            // "can't paste in Ask a question" failure. Skip those hits;
            // tap-to-dismiss still runs for everything else.
            !Self.isInTextInputHierarchy(touch.view)
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Always allow other recognizers (long-press for text selection,
            // button taps, scroll drags, etc.) to fire alongside us.
            true
        }

        /// Walks from the hit view up to the window looking for a field
        /// that owns the system edit menu (Paste, Select, Copy). SwiftUI
        /// `TextField(axis: .vertical)` and selectable answer text are
        /// both backed by `UITextView`; single-line fields use
        /// `UITextField`. The hit view is often an inner canvas/label,
        /// so we have to walk ancestors rather than type-check the leaf.
        private static func isInTextInputHierarchy(_ view: UIView?) -> Bool {
            var current = view
            while let candidate = current {
                if candidate is UITextField
                    || candidate is UITextView
                    || candidate is UISearchBar {
                    return true
                }
                current = candidate.superview
            }
            return false
        }
    }

    /// Tracks `didMoveToWindow` so we install the recognizer on the actual
    /// window once SwiftUI has placed our representable in the hierarchy.
    /// We also remove the previous recognizer if we ever move windows
    /// (e.g. multiple-scene support, sheet dismissal) to avoid duplicates.
    private final class WindowAwareTapView: UIView {
        private weak var installedWindow: UIWindow?
        private weak var installedRecognizer: UITapGestureRecognizer?
        private let coordinator: Coordinator

        init(coordinator: Coordinator) {
            self.coordinator = coordinator
            super.init(frame: .zero)
            // The view itself shouldn't intercept anything; it exists purely
            // as a window-attachment hook.
            isUserInteractionEnabled = false
            backgroundColor = .clear
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()

            if let oldWindow = installedWindow, let oldRecognizer = installedRecognizer {
                oldWindow.removeGestureRecognizer(oldRecognizer)
            }
            installedWindow = nil
            installedRecognizer = nil

            guard let window else { return }
            let recognizer = UITapGestureRecognizer(
                target: coordinator,
                action: #selector(Coordinator.handleTap)
            )
            recognizer.cancelsTouchesInView = false
            recognizer.delegate = coordinator
            window.addGestureRecognizer(recognizer)
            installedWindow = window
            installedRecognizer = recognizer
        }
    }
}

#Preview {
    ContentView()
        .environmentObject(AppState())
}

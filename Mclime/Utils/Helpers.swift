import SwiftUI
import UIKit

// MARK: - Spacing Constants

enum Spacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let base: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40
}

// MARK: - Corner Radius Constants

enum CornerRadius {
    static let card: CGFloat = 16
    static let button: CGFloat = 12
    static let input: CGFloat = 12
    static let badge: CGFloat = 8
    static let tab: CGFloat = 24
}

// MARK: - App Error

enum AppError: LocalizedError {
    case networkUnavailable
    case serverError(Int)
    case decodingFailed
    case uploadFailed(String)
    case deleteFailed(String)
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .networkUnavailable: return "No internet connection. Check your network and try again."
        case .serverError(let code): return "Server returned an error (code \(code)). Please try again."
        case .decodingFailed: return "Failed to process server response. Please try again."
        case .uploadFailed(let name): return "Failed to upload \"\(name)\". Please try again."
        case .deleteFailed(let name): return "Failed to delete \"\(name)\". Please try again."
        case .unknown(let msg): return msg
        }
    }
}

// MARK: - Haptic Helpers
//
// `NavigationLink` and `ShareLink` are system controls — we cannot
// intercept their built-in tap action without breaking the underlying
// behavior (push, share-sheet present). To still give the user a tactile
// "I tapped that" cue, attach a `simultaneousGesture` that fires a light
// haptic *alongside* the system tap, without consuming it. Keeping this
// in one place means call sites stay one line and we can globally tune
// the feel later.

extension View {
    /// Attaches a light tap haptic that fires *alongside* the wrapped
    /// view's own tap handling. Use on `NavigationLink` rows.
    func navHaptic() -> some View {
        simultaneousGesture(
            TapGesture().onEnded {
                HapticManager.shared.light()
            }
        )
    }

    /// Same as `navHaptic()`, named for clarity at share-sheet call sites.
    func shareHaptic() -> some View {
        simultaneousGesture(
            TapGesture().onEnded {
                HapticManager.shared.light()
            }
        )
    }
}

// MARK: - Detail Screen Container
//
// A single reusable container for every pushed Settings/Drive sub-screen.
// It encapsulates four production concerns in one place so individual
// screens stay short and identical in chrome:
//
//   1. Background fill: `Color.mcBackground.ignoresSafeArea()` so the body
//      always resolves the asset (no white slivers behind any layer).
//   2. Custom chrome: a circular liquid-glass back button + large title
//      with the same vertical rhythm as the root tab views — there is no
//      iOS-introduced push-down because we own the layout.
//   3. Hidden system nav bar: `.toolbar(.hidden, for: .navigationBar)`
//      removes the reserved nav-bar area that would otherwise shift
//      content down on iOS 26.
//   4. Color-scheme re-enforcement: the appearance preference from
//      `AppState.appearanceMode` is re-applied at the destination so the
//      destination's own `UIHostingController` resolves traits correctly.
//      This sidesteps an iOS 26 propagation gap where a top-level
//      `.preferredColorScheme(_)` on a `WindowGroup` does not always
//      reach `NavigationStack` push destinations.
//
// Usage:
//   DetailScreen("Trash", trailing: AnyView(emptyTrashButton)) { content }

struct DetailScreen<Content: View>: View {
    let title: String
    var trailing: AnyView? = nil
    let content: Content

    @EnvironmentObject private var appState: AppState

    init(_ title: String, trailing: AnyView? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.trailing = trailing
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.mcBackground.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center) {
                    DetailScreenBackButton()
                    Spacer()
                    trailing
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.sm)

                Text(title)
                    .font(.system(size: 34, weight: .bold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, Spacing.xs)
                    .padding(.bottom, Spacing.lg)

                content
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        .background(HostControllerAppearance(appearance: appState.appearanceMode))
    }
}

/// Forces the destination's own `UIHostingController` trait collection.
///
/// SwiftUI's `.preferredColorScheme(_)` is a scene-level modifier that, on
/// iOS 26, does not reliably reach `NavigationStack` push destinations.
/// The destination's host controller is created with a frozen trait
/// collection that the modifier never updates.
///
/// Setting `overrideUserInterfaceStyle` directly on the host controller is
/// the canonical UIKit primitive for this — it propagates to every subview
/// of *that controller only* (no window-wide invalidation), so it cannot
/// interfere with sibling tabs or in-flight transitions.
///
/// We always set a *concrete* style (`.dark` or `.light`) rather than
/// `.unspecified`, because `.unspecified` triggers inheritance — and
/// inheritance is what's broken in this exact iOS 26 view chain. For the
/// `.system` appearance preference, we read the scene's current trait
/// collection and pin the host to that concrete value; reading
/// `@Environment(\.colorScheme)` makes SwiftUI re-invoke `updateUIView`
/// when the system theme changes mid-session, so we re-pin to the new
/// value automatically.
///
/// Window-level appearance is owned by `MclimeApp` (`AppWindowAppearance`),
/// so it is set once when the user changes `appearanceMode` and is *not*
/// touched here. That separation prevents any tab-transition / window
/// re-layout collisions.
private struct HostControllerAppearance: UIViewRepresentable {
    let appearance: AppAppearance
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> AppearanceProbeView {
        AppearanceProbeView()
    }

    func updateUIView(_ view: AppearanceProbeView, context: Context) {
        view.appearance = appearance
        view.apply()
    }

    final class AppearanceProbeView: UIView {
        var appearance: AppAppearance = .system

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            // Run on the next runloop tick so the responder chain is wired
            // up (in particular, this view's window) before we walk it.
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard self.window != nil else { return }
                guard let host = self.findHostController() else { return }
                let resolved = self.resolvedStyle()
                // Idempotency guard: avoid kicking off a redundant
                // traitCollectionDidChange cascade if the controller
                // already has the right style.
                guard host.overrideUserInterfaceStyle != resolved else { return }
                host.overrideUserInterfaceStyle = resolved
            }
        }

        /// The system's userInterfaceStyle, read from the scene's trait
        /// collection (which is unaffected by per-window overrides), so
        /// the "follow system" path produces a concrete style we can apply.
        private func systemStyle() -> UIUserInterfaceStyle {
            if let scene = self.window?.windowScene {
                return scene.traitCollection.userInterfaceStyle
            }
            let scene = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .first
            return scene?.traitCollection.userInterfaceStyle ?? .light
        }

        private func resolvedStyle() -> UIUserInterfaceStyle {
            switch appearance {
            case .system: return systemStyle()
            case .light:  return .light
            case .dark:   return .dark
            }
        }

        private func findHostController() -> UIViewController? {
            var responder: UIResponder? = self
            while let r = responder {
                if let vc = r as? UIViewController { return vc }
                responder = r.next
            }
            return nil
        }
    }
}

/// Circular liquid-glass back button used by `DetailScreen`. iOS 26 ships
/// its own glass back button for system navigation bars; this matches its
/// shape and feel for screens that own their chrome.
private struct DetailScreenBackButton: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            HapticManager.shared.light()
            dismiss()
        } label: {
            Image(systemName: "chevron.left")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.mcTextPrimary)
                .frame(width: 40, height: 40)
                .background(BackButtonBackground())
                .clipShape(Circle())
                .overlay(
                    Circle().strokeBorder(
                        Color.white.opacity(colorScheme == .dark ? 0.16 : 0.45),
                        lineWidth: 0.5
                    )
                )
                .shadow(
                    color: .black.opacity(colorScheme == .dark ? 0.25 : 0.08),
                    radius: 6, x: 0, y: 2
                )
        }
        .accessibilityLabel("Back")
    }
}

private struct BackButtonBackground: View {
    var body: some View {
        Group {
            if #available(iOS 26.0, *) {
                Circle().fill(.clear).glassEffect(.regular, in: Circle())
            } else {
                Circle().fill(.ultraThinMaterial)
            }
        }
    }
}

// MARK: - HTML → plain text

extension String {
    /// Converts HTML — the format the backend sends notification bodies
    /// in (full email templates, `<style>` blocks and all) — into clean,
    /// readable plain text while preserving paragraph breaks. Crucially
    /// it removes `<style>` / `<script>` / `<head>` blocks *including
    /// their contents*, so CSS rules like `body{font-family:…}` never
    /// leak into the visible text. Kept regex-based rather than using
    /// `NSAttributedString`'s HTML importer, which is slow, main-thread
    /// only, and would drag the email's hardcoded colors (e.g. #333)
    /// into our dark theme.
    func htmlToPlainText() -> String {
        var text = self

        // 1. Drop blocks whose *content* is not display text.
        let dropBlocks = [
            "(?is)<style[^>]*>.*?</style>",
            "(?is)<script[^>]*>.*?</script>",
            "(?is)<head[^>]*>.*?</head>",
            "(?s)<!--.*?-->"
        ]
        for pattern in dropBlocks {
            text = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }

        // 2. Turn line-breaking tags into real newlines so the message
        //    keeps its structure.
        text = text.replacingOccurrences(
            of: "(?i)<\\s*br\\s*/?>",
            with: "\n",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "(?i)</\\s*(p|div|li|tr|h[1-6]|table|ul|ol|blockquote)\\s*>",
            with: "\n",
            options: .regularExpression
        )

        // 3. Remove every remaining tag.
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)

        // 4. Decode the common entities.
        let entities: [String: String] = [
            "&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">",
            "&quot;": "\"", "&#39;": "'", "&apos;": "'", "&hellip;": "…",
            "&mdash;": "—", "&ndash;": "–"
        ]
        for (entity, value) in entities {
            text = text.replacingOccurrences(of: entity, with: value)
        }

        // 5. Normalize whitespace line-by-line: collapse runs of spaces,
        //    trim each line, and squeeze blank-line runs down to one.
        let rawLines = text.components(separatedBy: "\n")
        var lines: [String] = []
        for raw in rawLines {
            let collapsed = raw
                .replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if collapsed.isEmpty && (lines.last?.isEmpty ?? true) { continue }
            lines.append(collapsed)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One-line preview (used in list rows): the full clean text with
    /// every newline flattened to a single space.
    func strippingHTML() -> String {
        htmlToPlainText()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Tab Selection

enum TabSelection: Int, CaseIterable {
    case search = 0
    case drive = 1
    case settings = 2

    var icon: String {
        switch self {
        case .search: return "magnifyingglass"
        case .drive: return "folder"
        case .settings: return "gearshape"
        }
    }

    var iconFilled: String {
        switch self {
        case .search: return "magnifyingglass"
        case .drive: return "folder.fill"
        case .settings: return "gearshape.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .search: return "Search"
        case .drive: return "Drive"
        case .settings: return "Settings"
        }
    }
}

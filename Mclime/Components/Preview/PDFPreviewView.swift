import SwiftUI
import PDFKit

// MARK: - PDFPreviewView
//
// SwiftUI wrapper around `PDFView`. PDFKit handles zoom, gesture
// recognition, link tracking, and accessibility for free — we just
// have to feed it a `PDFDocument` and reach into its `currentPage`
// when our own toolbar (page jumper / share) needs to query state.
//
// The view exposes two pieces of optional state to the host:
//   • `currentPageIndex` — 0-based page number, updated whenever PDFKit
//     scrolls to a new page. Lets the host show "Page 4 of 12".
//   • `pageCount` — published once on load.
//
// Thumbnails live in a separate sibling view (`PDFThumbnailStrip`) so
// the host can decide whether to surface them for a given preview
// surface (we hide them for short documents where they'd be noise).

struct PDFPreviewView: View {
    let url: URL
    @Binding var currentPageIndex: Int
    @Binding var pageCount: Int
    /// `true` while the user is "browsing" thumbnails — the strip
    /// expands and the page indicator dims. Owned by the host so it
    /// can sync with toolbar buttons.
    @Binding var showThumbnails: Bool

    /// Loaded once per `url` and cached on the view. PDFKit's own
    /// "load on demand" path goes through the file URL, but we want a
    /// concrete document handle so the thumbnail strip can render
    /// without needing its own copy.
    @State private var document: PDFDocument?
    @State private var loadFailed = false

    var body: some View {
        ZStack {
            if let document {
                PDFKitContainer(
                    document: document,
                    currentPageIndex: $currentPageIndex,
                    pageCount: $pageCount
                )
                .ignoresSafeArea(edges: .horizontal)

                if showThumbnails {
                    VStack {
                        Spacer()
                        PDFThumbnailStrip(
                            document: document,
                            currentPageIndex: $currentPageIndex
                        )
                        .padding(.bottom, Spacing.lg)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
            } else if loadFailed {
                VStack(spacing: Spacing.md) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.mcDestructive)
                    Text("Couldn't load PDF")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                    Text("The file may be corrupt or unsupported.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                }
            } else {
                ProgressView()
                    .tint(Color.mcAccent)
            }
        }
        .task(id: url) { await loadDocument() }
    }

    private func loadDocument() async {
        loadFailed = false
        document = nil
        // PDFDocument(url:) does synchronous I/O on the calling thread.
        // Punt to a detached task so we don't stall the main actor on
        // a multi-megabyte PDF.
        let url = self.url
        let loaded = await Task.detached(priority: .userInitiated) {
            PDFDocument(url: url)
        }.value

        if let loaded {
            document = loaded
            pageCount = loaded.pageCount
            currentPageIndex = min(currentPageIndex, max(0, loaded.pageCount - 1))
        } else {
            loadFailed = true
        }
    }
}

// MARK: - PDFKitContainer

private struct PDFKitContainer: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPageIndex: Int
    @Binding var pageCount: Int

    func makeUIView(context: Context) -> AutoFitPDFView {
        let view = AutoFitPDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        // The default page-break inset is 8pt which makes adjacent
        // pages collide visually; bumping to 14 reads as a clean
        // "stack of cards" appearance once you scroll between pages.
        view.pageBreakMargins = .init(top: 0, left: 0, bottom: 14, right: 0)
        view.usePageViewController(false)
        view.backgroundColor = UIColor(named: "mcBackground") ?? .systemBackground

        // Zoom ceiling. The floor (`minScaleFactor`) is set inside
        // `AutoFitPDFView.layoutSubviews` once we have valid bounds —
        // computing `scaleFactorForSizeToFit` here would read it
        // while the view is still 0×0 and bake in a wrong value.
        view.maxScaleFactor = 5.0

        view.document = document

        context.coordinator.attach(to: view)
        return view
    }

    func updateUIView(_ view: AutoFitPDFView, context: Context) {
        guard let target = document.page(at: currentPageIndex),
              view.currentPage != target else {
            return
        }
        // Programmatic page jumps from the thumbnail strip / toolbar
        // funnel through here. PDFKit animates implicitly.
        view.go(to: target)
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    final class Coordinator: NSObject {
        let parent: PDFKitContainer
        private weak var view: PDFView?

        init(parent: PDFKitContainer) {
            self.parent = parent
        }

        func attach(to view: PDFView) {
            self.view = view
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(pageChanged),
                name: .PDFViewPageChanged,
                object: view
            )
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func pageChanged() {
            guard let view, let current = view.currentPage,
                  let document = view.document,
                  let index = document.index(for: current) as Int? else {
                return
            }
            // Hop to the main actor before mutating SwiftUI state — the
            // notification fires on whichever thread PDFKit happens to
            // be using for layout.
            Task { @MainActor in
                if parent.currentPageIndex != index {
                    parent.currentPageIndex = index
                }
            }
        }
    }
}

// MARK: - AutoFitPDFView
//
// `PDFView` subclass that performs its first "fit page to viewport"
// pass from `layoutSubviews` — i.e. *after* UIKit has set bounds —
// rather than during `makeUIView` where bounds are still 0×0 and
// `scaleFactorForSizeToFit` returns a stale value. This is what
// caused new previews to open at near-native page resolution
// (effectively "zoomed in" until the user pinched out).
//
// `autoScales = true` continues to handle subsequent bounds changes
// (rotation, sheet resize). We only intervene on the *first* valid
// layout, plus we keep `minScaleFactor` synced to the current fit
// scale on every layout so users can never zoom out below "page
// fits viewport".

final class AutoFitPDFView: PDFView {
    private var didInitialFit = false

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }

        let fit = scaleFactorForSizeToFit
        guard fit > 0 else { return }

        // Floor at fit so the user can't pinch out into whitespace.
        // Recomputing every layout keeps the floor correct across
        // rotations / toolbar toggles.
        if abs(minScaleFactor - fit) > 0.001 {
            minScaleFactor = fit
        }

        if !didInitialFit {
            scaleFactor = fit
            didInitialFit = true
        }
    }
}

// MARK: - PDFThumbnailStrip

private struct PDFThumbnailStrip: View {
    let document: PDFDocument
    @Binding var currentPageIndex: Int

    private let thumbHeight: CGFloat = 96

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Spacing.sm) {
                    ForEach(0..<document.pageCount, id: \.self) { index in
                        thumbnail(for: index)
                            .id(index)
                            .onTapGesture {
                                HapticManager.shared.light()
                                currentPageIndex = index
                            }
                    }
                }
                .padding(.horizontal, Spacing.lg)
            }
            .onChange(of: currentPageIndex) { _, newValue in
                withAnimation(.smooth(duration: 0.25)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
        .frame(height: thumbHeight + 24)
        .background(
            // Light-vignette backdrop so the strip reads as a discrete
            // toolbar over the document content below it.
            Rectangle()
                .fill(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                .padding(.horizontal, Spacing.md)
        )
    }

    @ViewBuilder
    private func thumbnail(for index: Int) -> some View {
        if let page = document.page(at: index) {
            ThumbnailImage(page: page, height: thumbHeight)
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(
                            index == currentPageIndex
                            ? Color.mcAccent
                            : Color.mcDivider.opacity(0.6),
                            lineWidth: index == currentPageIndex ? 2 : 0.5
                        )
                )
                .overlay(alignment: .bottomTrailing) {
                    Text("\(index + 1)")
                        .font(.system(size: 10, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                        .padding(4)
                }
        }
    }
}

// MARK: - ThumbnailImage
//
// Lazily renders a `PDFPage` to a UIImage on a background queue. We
// cache the rendered image on the view so scroll-recycling doesn't
// thrash PDFKit, but the cache is per-instance — a global LRU was
// considered and rejected as overkill until we ship a docs-with-
// hundreds-of-pages workflow.

private struct ThumbnailImage: View {
    let page: PDFPage
    let height: CGFloat

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                Rectangle()
                    .fill(Color.mcSurface)
                    .overlay(ProgressView().scaleEffect(0.6))
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .task(id: ObjectIdentifier(page)) {
            await renderIfNeeded()
        }
    }

    private func renderIfNeeded() async {
        guard image == nil else { return }
        // Snapshot the page bounds on the main actor before hopping
        // off; `PDFPage` itself is not Sendable but `CGRect` is.
        let bounds = page.bounds(for: .mediaBox)
        let aspect = max(bounds.width, 1) / max(bounds.height, 1)
        let pixelHeight = height * UIScreen.main.scale
        let pixelWidth = pixelHeight * aspect
        let size = CGSize(width: pixelWidth, height: pixelHeight)
        let rendered = await Task.detached(priority: .utility) { [page] in
            page.thumbnail(of: size, for: .mediaBox)
        }.value
        image = rendered
    }
}

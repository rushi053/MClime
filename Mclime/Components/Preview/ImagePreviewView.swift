import SwiftUI
import UIKit

// MARK: - ImagePreviewView
//
// Pinch-zoom + pan + double-tap-to-toggle, all riding on a real
// `UIScrollView`. SwiftUI's own `MagnificationGesture` works for the
// happy path but tends to fight the parent navigation view when the
// user pans near the edges; UIScrollView gives us the polished native
// behavior for free.
//
// The image is loaded from a local file URL on a background queue so
// large camera-roll exports (think 10MB HEICs) don't stall the
// transition into the preview sheet.

struct ImagePreviewView: View {
    let url: URL

    @State private var image: UIImage?
    @State private var loadFailed = false

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            if let image {
                ZoomableImageScrollView(image: image)
                    .ignoresSafeArea()
            } else if loadFailed {
                VStack(spacing: Spacing.md) {
                    Image(systemName: "photo.badge.exclamationmark")
                        .font(.system(size: 36))
                        .foregroundStyle(Color.mcDestructive)
                    Text("Couldn't load image")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                    Text("The file may be corrupt or unsupported.")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                }
            } else {
                ProgressView().tint(Color.mcAccent)
            }
        }
        .task(id: url) { await loadImage() }
    }

    private func loadImage() async {
        loadFailed = false
        image = nil
        let url = self.url
        let loaded = await Task.detached(priority: .userInitiated) {
            UIImage(contentsOfFile: url.path)
        }.value
        if let loaded {
            image = loaded
        } else {
            loadFailed = true
        }
    }
}

// MARK: - ZoomableImageScrollView
//
// Layout strategy (canonical Apple pattern):
//
//   • The `UIImageView` is added at its *natural* size (`image.size`)
//     and `scrollView.contentSize` is set to match. We never resize
//     the imageView's frame manually — UIScrollView does that via
//     its zoom transform when `zoomScale` changes.
//   • "Fit to bounds" is expressed by setting `minimumZoomScale` to
//     the scale that aspect-fits the image into the current viewport,
//     and snapping `zoomScale` to that value on the first layout.
//   • All of this runs from a `LayoutAwareScrollView` subclass that
//     overrides `layoutSubviews`. UIKit guarantees `layoutSubviews`
//     fires *after* bounds are set, which the previous
//     `DispatchQueue.main.async`-from-`updateUIView` pattern did
//     not — that's where "image looks zoomed in to its top-left
//     corner" was coming from on first appear.
//   • Rotation / toolbar-show-hide simply nudge `minimumZoomScale`
//     and re-center; the user's pinch-zoom is preserved across
//     bounds changes.

private struct ZoomableImageScrollView: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> LayoutAwareScrollView {
        let scrollView = LayoutAwareScrollView()
        scrollView.delegate = context.coordinator
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear
        scrollView.contentInsetAdjustmentBehavior = .never

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = true
        imageView.frame = CGRect(origin: .zero, size: image.size)
        scrollView.addSubview(imageView)
        scrollView.contentSize = image.size

        // Provisional bounds — the real values land in
        // `Coordinator.refit(in:)` once the view has a non-zero size.
        // Without these, UIScrollView complains about zoomScale
        // being below minimumZoomScale during the first layout pass.
        scrollView.minimumZoomScale = 0.001
        scrollView.maximumZoomScale = 1.0

        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView

        scrollView.onLayout = { [weak coordinator = context.coordinator] in
            coordinator?.refitForCurrentBounds()
        }

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDoubleTap(_:))
        )
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        return scrollView
    }

    func updateUIView(_ scrollView: LayoutAwareScrollView, context: Context) {
        // Image swaps in-place (rare — same `URL` typically renders
        // the same image, but we handle it for correctness). When it
        // happens, we reset the "didInitialFit" flag so the new
        // image gets snapped to fit on the next layout pass.
        if context.coordinator.imageView?.image !== image {
            context.coordinator.imageView?.image = image
            context.coordinator.imageView?.frame = CGRect(origin: .zero, size: image.size)
            scrollView.contentSize = image.size
            context.coordinator.didInitialFit = false
            scrollView.setNeedsLayout()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var scrollView: UIScrollView?
        weak var imageView: UIImageView?

        /// Tracks whether we've performed the one-time
        /// "snap to fit" zoom. Without this flag we'd reset the
        /// user's pinch-zoom on every layout pass (toolbar toggle,
        /// rotation, etc.).
        var didInitialFit = false

        /// Called from the scroll view's `layoutSubviews` override.
        /// Recomputes the fit-floor (`minimumZoomScale`) and the
        /// zoom ceiling, snaps to fit on the first valid layout, and
        /// always re-centers content so a smaller-than-viewport
        /// image stays in the middle.
        func refitForCurrentBounds() {
            guard let scrollView, let imageView,
                  let image = imageView.image else { return }
            let bounds = scrollView.bounds
            guard bounds.width > 0, bounds.height > 0,
                  image.size.width > 0, image.size.height > 0 else { return }

            let widthScale = bounds.width / image.size.width
            let heightScale = bounds.height / image.size.height
            let fitScale = min(widthScale, heightScale)

            scrollView.minimumZoomScale = fitScale
            // Allow zooming up to 5× the fit scale or 1.0 native
            // (whichever is larger). For a typical phone photo
            // (~10× downscale to fit) this caps zoom at native
            // resolution; for a smaller image it gives 5× of fit
            // so users can still zoom in for detail.
            scrollView.maximumZoomScale = max(fitScale * 5.0, 1.0)

            if !didInitialFit {
                scrollView.zoomScale = fitScale
                didInitialFit = true
            } else if scrollView.zoomScale < fitScale {
                // Bounds grew (e.g. rotation to a wider orientation)
                // and the user's previous zoom is now below the new
                // fit floor. Clamp up so they can't see whitespace
                // around the image.
                scrollView.zoomScale = fitScale
            }

            centerContent()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            centerContent()
        }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView, let imageView else { return }
            // Toggle between fit and ~2.5× fit, centered on the tap.
            let fit = scrollView.minimumZoomScale
            if scrollView.zoomScale > fit + 0.01 {
                UIView.animate(withDuration: 0.25) {
                    scrollView.setZoomScale(fit, animated: false)
                }
            } else {
                let target = min(fit * 2.5, scrollView.maximumZoomScale)
                let point = gesture.location(in: imageView)
                let size = scrollView.bounds.size
                let zoomRect = CGRect(
                    x: point.x - (size.width / target) / 2,
                    y: point.y - (size.height / target) / 2,
                    width: size.width / target,
                    height: size.height / target
                )
                scrollView.zoom(to: zoomRect, animated: true)
            }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }

        /// Pads the scroll view with insets so a smaller-than-viewport
        /// image is centered both axes instead of pinned to the
        /// top-left corner. Called on every layout and zoom event.
        private func centerContent() {
            guard let scrollView, let imageView else { return }
            let bounds = scrollView.bounds.size
            let content = imageView.frame.size

            let horizontal = max(0, (bounds.width - content.width) / 2)
            let vertical = max(0, (bounds.height - content.height) / 2)

            scrollView.contentInset = UIEdgeInsets(
                top: vertical,
                left: horizontal,
                bottom: vertical,
                right: horizontal
            )
        }
    }
}

// MARK: - LayoutAwareScrollView
//
// Plain `UIScrollView` subclass whose only job is to forward
// `layoutSubviews` callbacks to a closure. We use this to drive the
// fit-to-bounds math from a layout pass that's *guaranteed* to run
// after UIKit has set the scroll view's bounds — unlike scheduling
// the work from `updateUIView` via `DispatchQueue.main.async`, which
// races the layout pass and was the source of the "photo renders
// at native pixel size" bug.

final class LayoutAwareScrollView: UIScrollView {
    var onLayout: (() -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout?()
    }
}

import SwiftUI
import QuickLook

// MARK: - QuickLookPreviewView
//
// Hosts `QLPreviewController` so we can render anything PDFKit /
// `UIImage` doesn't already cover — Word, Excel, PowerPoint, plain
// text, ZIPs, etc. QuickLook ships built-in viewers for ~30+ formats
// and is the iOS-standard "open this file" surface.
//
// The data source has to retain the file URL strongly because the
// controller calls back into it lazily; SwiftUI tears down the
// representable's struct between layout passes, so we live the URL
// on the coordinator instead.

struct QuickLookPreviewView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {
        if context.coordinator.url != url {
            context.coordinator.url = url
            controller.reloadData()
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(
            _ controller: QLPreviewController,
            previewItemAt index: Int
        ) -> QLPreviewItem {
            url as NSURL
        }
    }
}

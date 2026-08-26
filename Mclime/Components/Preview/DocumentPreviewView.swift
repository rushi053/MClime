import SwiftUI

// MARK: - DocumentPreviewView
//
// Top-level preview surface presented when the user taps a document
// row. Coordinates three things:
//
//   1. Download the file to disk via `DocumentPreviewService` (auto-
//      caches per session; second open is instant).
//   2. Route the bytes to the right viewer — PDFKit, our zoomable
//      image view, or QuickLook for everything else.
//   3. Surface a navigation chrome with a close button, the share
//      affordance, and PDF-specific controls (page indicator,
//      thumbnail toggle) when relevant.
//
// Loading + error states share a layout so the swap doesn't feel
// jumpy: file icon, title, then a status row that flips between
// "Downloading…" / "Couldn't load" / "Loading…".

struct DocumentPreviewView: View {
    let document: Document
    @Environment(\.dismiss) private var dismiss

    @State private var phase: Phase = .loading(progress: 0)
    @State private var pdfPageIndex: Int = 0
    @State private var pdfPageCount: Int = 0
    @State private var showPDFThumbnails = false
    @State private var shareItems: [Any]?

    enum Phase {
        case loading(progress: Double)
        case ready(URL)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.mcBackground.ignoresSafeArea()

                Group {
                    switch phase {
                    case .loading(let progress):
                        loadingView(progress: progress)
                    case .ready(let url):
                        readyView(url: url)
                    case .failed(let message):
                        errorView(message: message)
                    }
                }
            }
            .navigationTitle(document.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .sheet(isPresented: shareSheetBinding) {
                if let shareItems {
                    ActivityShareSheet(items: shareItems)
                        .presentationDetents([.medium, .large])
                }
            }
        }
        .task(id: document.id) { await load() }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Close") {
                HapticManager.shared.light()
                dismiss()
            }
            .foregroundStyle(Color.mcAccent)
        }

        if case .ready(let url) = phase {
            // PDF-only chrome — a thumbnail toggle and a centered page
            // indicator. We hide both when there's only one page since
            // they'd be redundant.
            if document.fileType == .pdf, pdfPageCount > 1 {
                ToolbarItem(placement: .principal) {
                    Text("Page \(pdfPageIndex + 1) of \(pdfPageCount)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.mcTextSecondary)
                        .monospacedDigit()
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        HapticManager.shared.light()
                        withAnimation(.smooth(duration: 0.25)) {
                            showPDFThumbnails.toggle()
                        }
                    } label: {
                        Image(systemName: showPDFThumbnails
                              ? "rectangle.grid.1x2.fill"
                              : "rectangle.grid.1x2")
                            .foregroundStyle(Color.mcAccent)
                    }
                    .accessibilityLabel(showPDFThumbnails ? "Hide thumbnails" : "Show thumbnails")
                }
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    HapticManager.shared.light()
                    Task { await prepareShare(for: url) }
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .foregroundStyle(Color.mcAccent)
                }
                .accessibilityLabel("Share")
            }
        }
    }

    // MARK: - Phase: ready

    @ViewBuilder
    private func readyView(url: URL) -> some View {
        switch document.fileType {
        case .pdf:
            PDFPreviewView(
                url: url,
                currentPageIndex: $pdfPageIndex,
                pageCount: $pdfPageCount,
                showThumbnails: $showPDFThumbnails
            )
        case .image:
            ImagePreviewView(url: url)
        case .word, .excel, .other:
            QuickLookPreviewView(url: url)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    // MARK: - Phase: loading

    private func loadingView(progress: Double) -> some View {
        VStack(spacing: Spacing.xl) {
            Spacer()

            FileTypeIcon(type: document.fileType, size: 96)
                .opacity(0.8)

            VStack(spacing: Spacing.xs) {
                Text(document.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                Text(document.fileSize.formattedFileSize())
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
            }
            .padding(.horizontal, Spacing.xl)

            VStack(spacing: Spacing.sm) {
                // Indeterminate ring while we wait for the first byte;
                // determinate bar once we have any progress reading. In
                // practice the service only reports 0 → 1 today, but
                // the UI is ready for finer grained values.
                if progress <= 0.001 {
                    ProgressView()
                        .tint(Color.mcAccent)
                        .scaleEffect(1.1)
                } else {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(Color.mcAccent)
                        .frame(width: 200)
                }

                Text("Downloading…")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
            }

            Spacer()
        }
    }

    // MARK: - Phase: failed

    private func errorView(message: String) -> some View {
        VStack(spacing: Spacing.lg) {
            Spacer()

            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 44))
                .foregroundStyle(Color.mcDestructive)

            VStack(spacing: Spacing.xs) {
                Text("Couldn't open file")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)

                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, Spacing.xl)
            }

            Button {
                HapticManager.shared.medium()
                Task { await load() }
            } label: {
                Label("Try Again", systemImage: "arrow.clockwise")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, Spacing.xl)
                    .padding(.vertical, Spacing.base)
                    .background(Color.mcAccent)
                    .foregroundStyle(.white)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .pressAnimation()

            Spacer()
        }
    }

    // MARK: - Loading

    private func load() async {
        phase = .loading(progress: 0)
        do {
            let url = try await DocumentPreviewService.shared.localURL(
                for: document,
                progress: { value in
                    if case .loading = phase {
                        phase = .loading(progress: value)
                    }
                }
            )
            phase = .ready(url)
        } catch {
            let message = (error as? LocalizedError)?.errorDescription
                ?? error.localizedDescription
            phase = .failed(message)
        }
    }

    // MARK: - Share

    private var shareSheetBinding: Binding<Bool> {
        Binding(
            get: { shareItems != nil },
            set: { if !$0 { shareItems = nil } }
        )
    }

    private func prepareShare(for localURL: URL) async {
        do {
            let url = try await DocumentPreviewService.shared.shareableURL(for: document)
            shareItems = [url]
        } catch {
            // Fall back to the raw cache file — the recipient sees the
            // `<id>.<ext>` filename but the share still works.
            shareItems = [localURL]
        }
    }
}

// MARK: - ActivityShareSheet
//
// Plain SwiftUI bridge for `UIActivityViewController`. Used here (and
// reused by `DocumentShareButton`) so the share affordance can present
// a fully-featured iOS share sheet against whichever items we have.

struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {
        // No-op: items are static for the lifetime of the sheet.
    }
}

import SwiftUI

// MARK: - DocumentShareButton
//
// Drop-in replacement for `ShareLink(item: document.title, …)`. The
// previous behavior shared the document's *title string* — i.e. the
// recipient got plain text like "Annual Report 2026" — which isn't
// what users expect from a "Share" affordance on a file.
//
// This view downloads (or reuses the cache) and then presents the
// system share sheet against the real file URL. Because the staging
// copy is named after the user's original filename, the recipient
// sees the right title in their preview / save UI.
//
// Two states:
//   • idle  — renders the supplied `label`. Tapping kicks off prep.
//   • busy  — replaces the label with a spinner so the user knows
//             we're fetching bytes.
//
// On error we surface a localized alert; the share sheet only appears
// when we have a usable file URL in hand.

struct DocumentShareButton<Label: View>: View {
    let document: Document
    @ViewBuilder var label: () -> Label

    @State private var isPreparing = false
    @State private var shareItems: [Any]?
    @State private var errorMessage: String?

    var body: some View {
        Button {
            prepare()
        } label: {
            ZStack {
                label().opacity(isPreparing ? 0 : 1)
                if isPreparing {
                    ProgressView()
                        .tint(Color.mcAccent)
                        .scaleEffect(0.8)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isPreparing)
        .sheet(isPresented: shareSheetBinding) {
            if let shareItems {
                ActivityShareSheet(items: shareItems)
                    .presentationDetents([.medium, .large])
            }
        }
        .alert(
            "Couldn't share file",
            isPresented: errorAlertBinding,
            presenting: errorMessage
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .accessibilityLabel("Share \(document.title)")
    }

    private var shareSheetBinding: Binding<Bool> {
        Binding(
            get: { shareItems != nil },
            set: { if !$0 { shareItems = nil } }
        )
    }

    private var errorAlertBinding: Binding<Bool> {
        Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )
    }

    private func prepare() {
        HapticManager.shared.light()

        // Fast path: file's already in cache. Skip the spinner entirely
        // — common when the user has already opened the preview.
        if let cached = DocumentPreviewService.shared.cachedURLIfPresent(for: document) {
            Task {
                let staged = (try? await DocumentPreviewService.shared.shareableURL(for: document)) ?? cached
                shareItems = [staged]
            }
            return
        }

        isPreparing = true
        Task {
            defer { isPreparing = false }
            do {
                let url = try await DocumentPreviewService.shared.shareableURL(for: document)
                shareItems = [url]
            } catch {
                errorMessage = (error as? LocalizedError)?.errorDescription
                    ?? error.localizedDescription
            }
        }
    }
}

import SwiftUI

// MARK: - DocumentRow
//
// Shared list/grid wrapper around a single document with the full set
// of file-level actions (view, share, star, move, rename, trash).
// Lives outside the screen files so both `DriveView` and
// `FolderDetailView` render the same affordances; the host screen
// supplies callbacks for the actions it wants to wire and passes
// `onMove: nil` to suppress the move affordance entirely (e.g. in
// search results, trash views, etc.).

struct DocumentRow: View {
    let document: Document
    let layout: DriveLayout
    let onDelete: () -> Void
    let onRename: (String) -> Void
    let onToggleStar: () -> Void
    /// Optional. When `nil`, the Move action is hidden from the menu.
    let onMove: (() -> Void)?
    /// Optional. When set, a "Retry processing" affordance appears on
    /// failed-AI documents in both the context menu and the detail
    /// sheet. Defaults to `nil` for hosts that don't yet wire it
    /// (e.g. trash).
    let onRetryAI: (() -> Void)?
    /// Optional. Async fetch for the failure reason, surfaced in
    /// the detail sheet. Defaults to `nil`.
    let onLoadFailureReason: (() async -> String?)?
    /// Opt-in multi-select. When non-nil the row renders a checkmark
    /// overlay; tap toggles selection (instead of opening the
    /// preview); the context menu and per-row sheets are suppressed.
    let selection: SelectionBinding?

    @State private var showDetails = false
    @State private var showFileViewer = false
    @State private var showRenameAlert = false
    @State private var renameText = ""
    /// When non-nil the row presents a share sheet against these
    /// items. Set asynchronously after the file is downloaded so the
    /// recipient gets the actual document instead of just the title
    /// string.
    @State private var shareItems: [Any]?

    init(
        document: Document,
        layout: DriveLayout,
        onDelete: @escaping () -> Void,
        onRename: @escaping (String) -> Void,
        onToggleStar: @escaping () -> Void,
        onMove: (() -> Void)? = nil,
        onRetryAI: (() -> Void)? = nil,
        onLoadFailureReason: (() async -> String?)? = nil,
        selection: SelectionBinding? = nil
    ) {
        self.document = document
        self.layout = layout
        self.onDelete = onDelete
        self.onRename = onRename
        self.onToggleStar = onToggleStar
        self.onMove = onMove
        self.onRetryAI = onRetryAI
        self.onLoadFailureReason = onLoadFailureReason
        self.selection = selection
    }

    /// `true` while the host is in multi-select mode. Used to swap
    /// the row's tap behavior, hide the context menu, and keep
    /// per-row sheets from intercepting taps that should toggle
    /// selection instead.
    private var isSelecting: Bool { selection != nil }

    var body: some View {
        Group {
            switch layout {
            case .list:
                listRow
            case .grid:
                gridRow
            }
        }
        .contextMenu {
            // Suppress entirely while selecting — the long-press would
            // otherwise fight the tap-to-toggle gesture.
            if !isSelecting { documentMenuItems }
        }
        .sheet(isPresented: $showDetails) {
            DocumentDetailSheet(
                document: document,
                onView: {
                    showDetails = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        showFileViewer = true
                    }
                },
                onRename: {
                    showDetails = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        renameText = document.title
                        showRenameAlert = true
                    }
                },
                onDelete: {
                    showDetails = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        onDelete()
                    }
                },
                onRetryAI: onRetryAI.map { retry in
                    {
                        retry()
                        showDetails = false
                    }
                },
                onLoadFailureReason: onLoadFailureReason
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented: $showFileViewer) {
            DocumentPreviewView(document: document)
        }
        .sheet(isPresented: shareSheetBinding) {
            if let shareItems {
                ActivityShareSheet(items: shareItems)
                    .presentationDetents([.medium, .large])
            }
        }
        .alert("Rename File", isPresented: $showRenameAlert) {
            TextField("File name", text: $renameText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
            Button("Save") {
                onRename(renameText)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter a new name for this file.")
        }
    }

    // MARK: - Layout variants

    /// Inset checkmark sits to the leading edge of the existing list
    /// card. We only insert the column while selecting so the
    /// non-selecting layout is byte-identical to before — no risk of
    /// the row visually jiggling between modes if SwiftUI's diffing
    /// gets confused.
    private var listRow: some View {
        HStack(spacing: Spacing.sm) {
            if isSelecting {
                SelectionCheckmark(isSelected: selection?.isSelected ?? false)
                    .padding(.leading, Spacing.xs)
                    .transition(.scale.combined(with: .opacity))
            }
            DocumentCard(document: document) {
                handlePrimaryTap()
            }
        }
        .animation(.smooth(duration: 0.18), value: isSelecting)
    }

    /// Grid layout puts the checkmark in the top-leading corner so it
    /// doesn't push the card content around. The card itself takes
    /// care of `cardShadow`; the checkmark sits in front via overlay.
    private var gridRow: some View {
        DocumentGridCard(document: document) {
            handlePrimaryTap()
        }
        .overlay(alignment: .topLeading) {
            if isSelecting {
                SelectionCheckmark(isSelected: selection?.isSelected ?? false)
                    .padding(Spacing.sm)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.18), value: isSelecting)
    }

    /// Tap dispatch — toggle when selecting, otherwise open preview.
    /// `DocumentCard` / `DocumentGridCard` already fire a light
    /// haptic before invoking `onTap`, so we don't double up here.
    private func handlePrimaryTap() {
        if let selection {
            selection.toggle()
        } else {
            showFileViewer = true
        }
    }

    @ViewBuilder
    private var documentMenuItems: some View {
        Button {
            HapticManager.shared.light()
            showFileViewer = true
        } label: {
            Label("View File", systemImage: "doc.text.magnifyingglass")
        }

        Button {
            HapticManager.shared.light()
            onToggleStar()
        } label: {
            Label(
                document.isStarred ? "Unstar" : "Star",
                systemImage: document.isStarred ? "star.slash" : "star"
            )
        }

        Button {
            HapticManager.shared.light()
            Task { await prepareShare() }
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }

        Button {
            HapticManager.shared.light()
            showDetails = true
        } label: {
            Label("Get Info", systemImage: "info.circle")
        }

        Button {
            HapticManager.shared.light()
            renameText = document.title
            showRenameAlert = true
        } label: {
            Label("Rename", systemImage: "pencil")
        }

        if let onMove {
            Button {
                HapticManager.shared.light()
                onMove()
            } label: {
                Label("Move", systemImage: "folder")
            }
        }

        if document.status == .failed, let onRetryAI {
            Divider()
            Button {
                HapticManager.shared.medium()
                onRetryAI()
            } label: {
                Label("Retry AI Processing", systemImage: "arrow.clockwise")
            }
        }

        Divider()

        Button(role: .destructive) {
            HapticManager.shared.medium()
            onDelete()
        } label: {
            Label("Move to Trash", systemImage: "trash")
        }
    }

    // MARK: - Share

    private var shareSheetBinding: Binding<Bool> {
        Binding(
            get: { shareItems != nil },
            set: { if !$0 { shareItems = nil } }
        )
    }

    /// Downloads the file (or reuses the cache) and stages a copy
    /// under the document's user-facing filename, then triggers the
    /// system share sheet. We don't surface a spinner because the
    /// context menu has already collapsed by the time we know whether
    /// the cache miss was real — adding chrome here would just be
    /// flicker. The fast path (cached) presents within ~one frame.
    private func prepareShare() async {
        do {
            let url = try await DocumentPreviewService.shared.shareableURL(for: document)
            shareItems = [url]
        } catch {
            #if DEBUG
            print("[DocumentRow] Share failed — \(error.localizedDescription)")
            #endif
        }
    }
}

// MARK: - DocumentDetailSheet

struct DocumentDetailSheet: View {
    let document: Document
    let onView: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    /// Optional retry callback. When set on a `.failed` document the
    /// sheet shows a failure banner with a "Retry" CTA.
    var onRetryAI: (() -> Void)? = nil
    /// Optional async loader that fetches the failure reason from
    /// `GET /api/ai-processing/{id}/failure`. Wired by the Drive /
    /// Folder hosts; when nil the banner falls back to a generic
    /// "Processing failed" message.
    var onLoadFailureReason: (() async -> String?)? = nil

    @State private var failureReason: String?
    @State private var isFetchingReason = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            header

            if document.status == .failed {
                failureBanner
            }

            metadataCard

            quickActions

            Spacer(minLength: Spacing.md)

            primaryActions
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .task(id: document.id) {
            await loadFailureReasonIfNeeded()
        }
    }

    private var failureBanner: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.mcDestructive)

                Text("Processing failed")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.mcDestructive)

                Spacer()
            }

            if isFetchingReason && failureReason == nil {
                HStack(spacing: Spacing.xs) {
                    ProgressView()
                        .scaleEffect(0.7)
                    Text("Loading details…")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.mcTextSecondary)
                }
            } else {
                Text(failureReason ?? "We couldn't process this document. Try retrying — if it still fails, the file may be corrupt or unsupported.")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineSpacing(2)
            }

            if let onRetryAI {
                Button {
                    HapticManager.shared.medium()
                    onRetryAI()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Retry processing")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.mcDestructive))
                }
                .buttonStyle(.plain)
                .pressAnimation()
                .padding(.top, 2)
            }
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous)
                .fill(Color.mcDestructive.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous)
                .stroke(Color.mcDestructive.opacity(0.25), lineWidth: 0.6)
        )
    }

    private func loadFailureReasonIfNeeded() async {
        guard document.status == .failed,
              let onLoadFailureReason,
              failureReason == nil,
              !isFetchingReason
        else { return }

        isFetchingReason = true
        let reason = await onLoadFailureReason()
        if let reason, !reason.isEmpty {
            failureReason = reason
        }
        isFetchingReason = false
    }

    private var header: some View {
        HStack(spacing: Spacing.base) {
            FileTypeIcon(type: document.fileType, size: 56)

            VStack(alignment: .leading, spacing: 6) {
                Text(document.displayName)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineLimit(2)

                HStack(spacing: 6) {
                    StatusBadge(status: document.status)
                    Text(document.status.accessibilityLabel)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.mcTextSecondary)
                }
            }

            Spacer()
        }
    }

    private var metadataCard: some View {
        VStack(spacing: 0) {
            metadataRow(label: "Type", value: friendlyTypeName)
            MCDivider()
            metadataRow(label: "Size", value: document.fileSize.formattedFileSize())
            MCDivider()
            metadataRow(label: "Uploaded", value: document.uploadedAt.relativeString())
        }
        .background(Color.mcBackground)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
    }

    private var quickActions: some View {
        HStack(spacing: Spacing.md) {
            quickActionTile(icon: "pencil", label: "Rename", action: onRename)

            DocumentShareButton(document: document) {
                quickActionContent(icon: "square.and.arrow.up", label: "Share")
            }
        }
    }

    private var primaryActions: some View {
        HStack(spacing: Spacing.md) {
            Button {
                HapticManager.shared.light()
                onView()
            } label: {
                Label("View File", systemImage: "doc.text.magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.base)
                    .background(Color.mcAccent)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
            }
            .buttonStyle(.plain)
            .pressAnimation()

            Button(role: .destructive) {
                HapticManager.shared.medium()
                onDelete()
            } label: {
                Label("Trash", systemImage: "trash")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.base)
                    .background(Color.mcDestructive.opacity(0.1))
                    .foregroundStyle(Color.mcDestructive)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
            }
            .buttonStyle(.plain)
            .pressAnimation()
        }
    }

    private func quickActionTile(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            HapticManager.shared.light()
            action()
        } label: {
            quickActionContent(icon: icon, label: label)
        }
        .buttonStyle(.plain)
    }

    private func quickActionContent(icon: String, label: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.mcAccent.opacity(0.12)))

            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.mcTextPrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.md)
        .background(Color.mcBackground.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
    }

    private func metadataRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)

            Spacer()

            Text(value)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.mcTextPrimary)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
    }

    private var friendlyTypeName: String {
        switch document.fileType {
        case .pdf: return "PDF Document"
        case .excel: return "Spreadsheet"
        case .word: return "Text Document"
        case .image: return "Image"
        case .other: return document.fileExtension.uppercased()
        }
    }
}


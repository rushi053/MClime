import SwiftUI

// MARK: - UploadProgressStrip
//
// Visual companion to `UploadCoordinator`. Shows one row per active
// (or recently completed) upload with name, byte size, status, and a
// progress bar. Each row exposes a Cancel / Dismiss / Retry action
// depending on its current state.
//
// When 2+ uploads are in flight the strip wears a summary header
// ("2 uploading · 1 failed") with a chevron to collapse the list into
// just that header — keeps the document list visible during a big
// batch. Single-upload strips skip the header entirely; the chrome
// adds nothing when there's just one row to summarize.
//
// The strip is rendered inline above the document list in both
// `DriveView` and `FolderDetailView`. Outer transitions are animated
// by the host (`.transition(.opacity.combined(with: .move(edge: .top)))`),
// so this view's own animation work is limited to the collapse toggle.

struct UploadProgressStrip: View {
    /// Pre-filtered uploads — caller decides whether this is the
    /// root-level subset or a folder's subset.
    let uploads: [UploadTask]
    let coordinator: UploadCoordinator

    /// Per-session collapse preference. Resets on navigation back into
    /// the surface — that's intentional: most uploads are short-lived
    /// enough that the user benefits from seeing them on re-entry.
    @State private var isCollapsed: Bool = false

    /// Skip the summary header when there's only one task. A
    /// "1 uploading" summary above a single row is just clutter.
    private var showsHeader: Bool { uploads.count >= 2 }

    var body: some View {
        VStack(spacing: Spacing.sm) {
            if showsHeader {
                summaryHeader
            }

            if !isCollapsed || !showsHeader {
                ForEach(uploads) { task in
                    UploadProgressRow(task: task, coordinator: coordinator)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .animation(.smooth(duration: 0.25), value: isCollapsed)
        .animation(.smooth(duration: 0.25), value: uploads.count)
    }

    // MARK: - Summary header

    private var summaryHeader: some View {
        Button {
            HapticManager.shared.light()
            withAnimation(.smooth(duration: 0.25)) { isCollapsed.toggle() }
        } label: {
            HStack(spacing: Spacing.sm) {
                summaryIcon

                VStack(alignment: .leading, spacing: 2) {
                    Text(summaryTitle)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .lineLimit(1)

                    if let subtitle = summarySubtitle {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.mcTextSecondary)
                            .lineLimit(1)
                    }
                }

                Spacer()

                Image(systemName: isCollapsed ? "chevron.down" : "chevron.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.mcTextSecondary)
                    .frame(width: 28, height: 28)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.md)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardShadow()
        }
        .buttonStyle(.plain)
        .accessibilityLabel(summaryAccessibilityLabel)
        .accessibilityHint(isCollapsed ? "Tap to show all uploads" : "Tap to hide the upload list")
    }

    // MARK: - Summary copy

    private var counts: (uploading: Int, failed: Int, completed: Int) {
        var uploading = 0
        var failed = 0
        var completed = 0
        for task in uploads {
            switch task.status {
            case .pending, .uploading: uploading += 1
            case .failed: failed += 1
            case .completed: completed += 1
            case .cancelled: break
            }
        }
        return (uploading, failed, completed)
    }

    private var summaryTitle: String {
        let c = counts
        // Active uploads dominate the headline; failed counts move to
        // the subtitle so the strip never reads as "everything failed"
        // when something's still in flight behind it.
        if c.uploading > 0 {
            return c.uploading == 1
                ? "1 file uploading"
                : "\(c.uploading) files uploading"
        }
        if c.failed > 0 {
            return c.failed == 1
                ? "1 upload failed"
                : "\(c.failed) uploads failed"
        }
        if c.completed > 0 {
            return c.completed == 1
                ? "1 upload complete"
                : "\(c.completed) uploads complete"
        }
        return "Uploads"
    }

    private var summarySubtitle: String? {
        let c = counts
        var parts: [String] = []
        if c.uploading > 0 && c.failed > 0 {
            parts.append(c.failed == 1 ? "1 failed" : "\(c.failed) failed")
        }
        if c.completed > 0 && (c.uploading > 0 || c.failed > 0) {
            parts.append(c.completed == 1 ? "1 complete" : "\(c.completed) complete")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var summaryIcon: some View {
        let c = counts
        if c.uploading > 0 {
            ZStack {
                Circle()
                    .fill(Color.mcAccent.opacity(0.15))
                    .frame(width: 28, height: 28)
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.mcAccent)
            }
        } else if c.failed > 0 {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 20))
                .foregroundStyle(Color.mcDestructive)
                .frame(width: 28, height: 28)
        } else {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color.green)
                .frame(width: 28, height: 28)
        }
    }

    private var summaryAccessibilityLabel: String {
        var label = summaryTitle
        if let subtitle = summarySubtitle {
            label += ", " + subtitle
        }
        return label
    }
}

// MARK: - UploadProgressRow

private struct UploadProgressRow: View {
    @ObservedObject var task: UploadTask
    let coordinator: UploadCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: Spacing.md) {
                statusIcon
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.fileName)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .lineLimit(1)

                    Text(detailLine)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.mcTextSecondary)
                        .lineLimit(2)
                }

                Spacer()

                trailingControl
            }

            ProgressView(value: task.progress)
                .progressViewStyle(.linear)
                .tint(progressTint)
                .opacity(showProgressBar ? 1 : 0)
                .frame(height: showProgressBar ? nil : 0)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
    }

    // MARK: - State-driven bits

    @ViewBuilder
    private var statusIcon: some View {
        switch task.status {
        case .pending, .uploading:
            ZStack {
                Circle()
                    .strokeBorder(Color.mcAccent.opacity(0.2), lineWidth: 2)
                Circle()
                    .trim(from: 0, to: max(0.05, task.progress))
                    .stroke(Color.mcAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: "arrow.up")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.mcAccent)
            }
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color.green)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color.mcDestructive)
        case .cancelled:
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(Color.mcTextSecondary)
        }
    }

    @ViewBuilder
    private var trailingControl: some View {
        switch task.status {
        case .pending, .uploading:
            iconButton(
                systemImage: "xmark",
                accessibilityLabel: "Cancel upload"
            ) {
                HapticManager.shared.light()
                task.cancel()
            }
        case .failed:
            // Retry sits *next to* dismiss on a failed row — the user
            // shouldn't have to choose between abandoning and trying
            // again.
            HStack(spacing: 6) {
                iconButton(
                    systemImage: "arrow.clockwise",
                    accessibilityLabel: "Retry upload",
                    foreground: Color.mcAccent,
                    fill: Color.mcAccent.opacity(0.15)
                ) {
                    HapticManager.shared.light()
                    coordinator.retry(task)
                }
                iconButton(
                    systemImage: "xmark",
                    accessibilityLabel: "Dismiss"
                ) {
                    HapticManager.shared.light()
                    coordinator.dismiss(task)
                }
            }
        case .completed, .cancelled:
            iconButton(
                systemImage: "xmark",
                accessibilityLabel: "Dismiss"
            ) {
                HapticManager.shared.light()
                coordinator.dismiss(task)
            }
        }
    }

    /// Small circular icon button used by the trailing-control cluster.
    /// Pulled out so the failed row can render two side-by-side
    /// without duplicating styling — and so retries can opt into the
    /// accent tint without affecting cancel/dismiss visuals.
    private func iconButton(
        systemImage: String,
        accessibilityLabel: String,
        foreground: Color = Color.mcTextSecondary,
        fill: Color = Color.mcDivider.opacity(0.6),
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: 28, height: 28)
                .background(fill)
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
    }

    private var progressTint: Color {
        switch task.status {
        case .completed: return .green
        case .failed: return Color.mcDestructive
        case .cancelled: return Color.mcTextSecondary
        default: return Color.mcAccent
        }
    }

    private var showProgressBar: Bool {
        switch task.status {
        case .pending, .uploading: return true
        default: return false
        }
    }

    private var detailLine: String {
        switch task.status {
        case .pending:
            return "Preparing — \(task.totalBytes.formattedFileSize())"
        case .uploading:
            let pct = Int((task.progress * 100).rounded())
            return "Uploading \(pct)% — \(task.totalBytes.formattedFileSize())"
        case .completed:
            return "Uploaded — \(task.totalBytes.formattedFileSize())"
        case .failed(let message):
            return message
        case .cancelled:
            return "Cancelled"
        }
    }
}

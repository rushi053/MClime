import SwiftUI

// MARK: - MCDivider

struct MCDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.mcDivider)
            .frame(height: 0.5)
    }
}

// MARK: - DocumentCard

struct DocumentCard: View {
    let document: Document
    var onTap: (() -> Void)? = nil

    var body: some View {
        Button(action: {
            HapticManager.shared.light()
            onTap?()
        }) {
            HStack(spacing: Spacing.base) {
                FileTypeIcon(type: document.fileType, size: 46)

                VStack(alignment: .leading, spacing: 5) {
                    Text(document.displayName)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Text(document.lastModifiedAt.relativeString())
                        Text("·")
                        Text(document.sizeBytes.formattedFileSize())
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
                }

                Spacer()

                StatusBadge(status: document.status)
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.lg)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardShadow()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(document.name), \(document.lastModifiedAt.relativeString()), \(document.sizeBytes.formattedFileSize()), \(document.status.accessibilityLabel)")
    }
}

// MARK: - DocumentGridCard

struct DocumentGridCard: View {
    let document: Document
    var onTap: (() -> Void)? = nil

    var body: some View {
        Button(action: {
            HapticManager.shared.light()
            onTap?()
        }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    FileTypeIcon(type: document.fileType, size: 56)
                    Spacer()
                    StatusBadge(status: document.status)
                }
                .padding(.bottom, Spacing.base)

                Text(document.displayName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 36, alignment: .top)

                Spacer(minLength: Spacing.sm)

                VStack(alignment: .leading, spacing: 2) {
                    Text(document.lastModifiedAt.relativeString())
                    Text(document.sizeBytes.formattedFileSize())
                }
                .font(.system(size: 12))
                .foregroundStyle(Color.mcTextSecondary)
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardShadow()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(document.name), \(document.lastModifiedAt.relativeString()), \(document.sizeBytes.formattedFileSize()), \(document.status.accessibilityLabel)")
    }
}

// MARK: - SearchResultCard

struct SearchResultCard: View {
    let result: SearchResult
    var onTap: (() -> Void)? = nil

    var body: some View {
        Button(action: {
            HapticManager.shared.light()
            onTap?()
        }) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                HStack(spacing: Spacing.base) {
                    FileTypeIcon(type: result.document.fileType, size: 44)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(result.document.displayName)
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.mcTextPrimary)
                            .lineLimit(1)

                        HStack(spacing: 5) {
                            Text(result.document.lastModifiedAt.relativeString())
                            Text("·")
                            Text(result.document.sizeBytes.formattedFileSize())
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                    }

                    Spacer()
                }

                if !result.truncatedExcerpt.isEmpty {
                    Text(result.truncatedExcerpt)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                        .lineLimit(2)
                }
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.lg)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardShadow()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(result.document.name): \(result.truncatedExcerpt)")
    }
}

// MARK: - FolderCard
//
// List-style folder row. Same height/padding rhythm as `DocumentCard`
// so the two can interleave inside a folder's contents list without
// the eye snagging on size differences. Uses `FolderArtwork` for the
// tactile folder shape — not the previous SF-symbol-in-a-square.

struct FolderCard: View {
    let folder: FolderDto
    var onTap: (() -> Void)? = nil

    var body: some View {
        Button(action: {
            HapticManager.shared.light()
            onTap?()
        }) {
            HStack(spacing: Spacing.base) {
                FolderArtwork(size: 44, badgeCount: nil)

                VStack(alignment: .leading, spacing: 4) {
                    Text(folder.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .lineLimit(1)

                    Text(folder.metaSubtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.mcTextSecondary.opacity(0.55))
            }
            .padding(.horizontal, Spacing.xl)
            .padding(.vertical, Spacing.lg)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardShadowLight()
        }
        .buttonStyle(.plain)
        .pressAnimation()
        .accessibilityLabel(folder.accessibilityLabel)
    }
}

// MARK: - FolderGridCard
//
// Grid-style folder card. Mirrors `DocumentGridCard` for layout
// parity in the grid mode while sharing `FolderArtwork` with the
// row + tile variants for a single visual language.

struct FolderGridCard: View {
    let folder: FolderDto
    var onTap: (() -> Void)? = nil

    var body: some View {
        Button(action: {
            HapticManager.shared.light()
            onTap?()
        }) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    FolderArtwork(size: 52, badgeCount: folder.itemCount)
                    Spacer()
                }
                .padding(.bottom, Spacing.base)

                Text(folder.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 36, alignment: .top)

                Spacer(minLength: Spacing.sm)

                Text(folder.metaSubtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.mcTextSecondary)
                    .lineLimit(1)
            }
            .padding(Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardShadowLight()
        }
        .buttonStyle(.plain)
        .pressAnimation()
        .accessibilityLabel(folder.accessibilityLabel)
    }
}

// MARK: - FolderTile (horizontal-scroll card)
//
// Used in the Drive-root "Folders" rail. Wider and richer than the
// previous 140pt blue-square tile so the user gets real information
// at a glance — name, last-updated, and an integrated count badge.
// Visual weight has shifted off the icon (which is now a soft tinted
// shape) and onto the data the user actually scans for.

struct FolderTile: View {
    let folder: FolderDto

    /// Two-line truncation feels right at this width — most folder
    /// names are 2–3 words and look balanced wrapped, while truly
    /// long names stay readable instead of cutting at the first
    /// space.
    private let nameLineLimit = 2

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Spacing.sm) {
                FolderArtwork(size: 36, badgeCount: nil)

                Spacer(minLength: 0)

                if let count = folder.itemCount, count > 0 {
                    Text(count > 99 ? "99+" : String(count))
                        .font(.system(size: 11, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.mcTextSecondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(Color.mcBackground.opacity(0.75))
                        )
                        .overlay(
                            Capsule().stroke(Color.mcDivider.opacity(0.7), lineWidth: 0.5)
                        )
                        .accessibilityHidden(true)
                }
            }

            Spacer(minLength: Spacing.md)

            Text(folder.name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.mcTextPrimary)
                .lineLimit(nameLineLimit)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 38, alignment: .top)

            Text(folder.metaSubtitle)
                .font(.system(size: 12))
                .foregroundStyle(Color.mcTextSecondary)
                .lineLimit(1)
                .padding(.top, 2)
        }
        .padding(Spacing.md)
        .frame(width: 168, height: 132, alignment: .topLeading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(Color.mcDivider.opacity(0.55), lineWidth: 0.5)
        )
        .cardShadowLight()
        .accessibilityLabel(folder.accessibilityLabel)
    }
}

// MARK: - FolderArtwork
//
// Hand-composed folder silhouette — tab tucked behind a rounded
// body — with a soft accent gradient and a hairline accent stroke.
// Replaces the prior `folder.fill` SF Symbol on a tinted square,
// which read as "default iOS Files app" rather than something
// crafted.
//
// Composed as two layered `RoundedRectangle`s rather than a single
// `Path` so each piece can carry its own gradient + stroke and the
// body cleanly covers the tab's seam at the join. Both are sized in
// fractions of `size` so the artwork scales without re-tuning.

struct FolderArtwork: View {
    var size: CGFloat = 44
    /// When non-nil and > 0, renders a small numeric badge in the
    /// top-right corner of the artwork. Used by the grid card to
    /// fold the "12 items" line into the icon.
    var badgeCount: Int? = nil
    /// Tint colour. Defaults to `mcAccent`; exposed so a future
    /// per-folder-colour design can swap in without re-drawing the
    /// shape.
    var tint: Color = Color.mcAccent

    private var bodyGradient: LinearGradient {
        LinearGradient(
            colors: [tint.opacity(0.20), tint.opacity(0.08)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// The tab sits behind the body, so its tint is a touch deeper
    /// at the visible top edge — gives the silhouette a sense of
    /// depth rather than reading as a flat sticker.
    private var tabGradient: LinearGradient {
        LinearGradient(
            colors: [tint.opacity(0.32), tint.opacity(0.18)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    var body: some View {
        let bodyCorner = size * 0.20
        let tabCorner = size * 0.13
        let tabWidth = size * 0.46
        let tabHeight = size * 0.30
        let tabTopInset = size * 0.06
        let bodyTopInset = size * 0.20
        let bodyHeight = size * 0.66

        ZStack(alignment: .topTrailing) {
            ZStack(alignment: .topLeading) {
                // Tab (back layer) — only the upper portion shows
                // above the body's top edge.
                RoundedRectangle(cornerRadius: tabCorner, style: .continuous)
                    .fill(tabGradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: tabCorner, style: .continuous)
                            .stroke(tint.opacity(0.40), lineWidth: 0.75)
                    )
                    .frame(width: tabWidth, height: tabHeight)
                    .padding(.leading, size * 0.04)
                    .padding(.top, tabTopInset)

                // Body (front layer) — covers the tab's lower half,
                // creating the canonical "tab tucked into folder"
                // silhouette.
                RoundedRectangle(cornerRadius: bodyCorner, style: .continuous)
                    .fill(bodyGradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: bodyCorner, style: .continuous)
                            .stroke(tint.opacity(0.35), lineWidth: 0.75)
                    )
                    .frame(width: size, height: bodyHeight)
                    .padding(.top, bodyTopInset)
            }
            .frame(width: size, height: size, alignment: .topLeading)

            if let count = badgeCount, count > 0 {
                Text(count > 99 ? "99+" : String(count))
                    .font(.system(size: max(9, size * 0.24), weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(tint))
                    .overlay(Capsule().stroke(Color.mcSurface, lineWidth: 1.5))
                    .offset(x: 4, y: -2)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - FolderIcon (legacy alias)
//
// Earlier code paths reach for `FolderIcon` directly. Kept as a thin
// wrapper around `FolderArtwork` so any holdouts pick up the new
// look without a separate sweep.

struct FolderIcon: View {
    var size: CGFloat = 44

    var body: some View {
        FolderArtwork(size: size)
    }
}

// MARK: - FolderDto display helpers

extension FolderDto {
    /// Compact subtitle: "12 items · 2d ago" when both pieces are
    /// available, gracefully degrading when either is missing.
    fileprivate var metaSubtitle: String {
        var parts: [String] = []
        if let count = itemCount {
            parts.append("\(count) item\(count == 1 ? "" : "s")")
        }
        if let date = updatedAt ?? createdAt {
            parts.append(date.relativeString())
        }
        return parts.isEmpty ? "Folder" : parts.joined(separator: " · ")
    }

    fileprivate var accessibilityLabel: String {
        "Folder, \(name), \(metaSubtitle)"
    }
}

// MARK: - FileTypeIcon

struct FileTypeIcon: View {
    let type: FileType
    var size: CGFloat = 44

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                .fill(Color(type.iconColor).opacity(0.08))
                .frame(width: size, height: size)

            Image(systemName: type.systemImage)
                .font(.system(size: size * 0.4, weight: .medium))
                .foregroundStyle(Color(type.iconColor))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - StatusBadge

struct StatusBadge: View {
    let status: Document.ProcessingStatus

    private var color: Color {
        switch status {
        case .ready: return Color.mcPrimary
        case .processing: return Color.mcAccent
        case .failed: return Color.mcDestructive
        }
    }

    var body: some View {
        Group {
            if status == .processing {
                // Clock is the "file is on the server, AI is still
                // working" signal. Pulse it so a newly uploaded PDF
                // doesn't look frozen next to a static grey icon.
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    let pulse = 0.55 + 0.45 * abs(sin(t * 2.3))
                    Image(systemName: status.icon)
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(color)
                        .opacity(pulse)
                        .scaleEffect(0.92 + 0.08 * pulse)
                }
            } else {
                Image(systemName: status.icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(color)
            }
        }
        .accessibilityLabel(status.accessibilityLabel)
    }
}

#Preview {
    ScrollView {
        VStack(spacing: Spacing.md) {
            ForEach(Document.placeholderData) { doc in
                DocumentCard(document: doc)
            }
        }
        .padding(.horizontal, Spacing.lg)
    }
    .background(Color.mcBackground)
}

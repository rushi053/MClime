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

                VStack(alignment: .leading, spacing: 6) {
                    Text(document.displayName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color.mcTextPrimary)
                        .lineLimit(1)

                    HStack(spacing: 6) {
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

                    VStack(alignment: .leading, spacing: 6) {
                        Text(result.document.displayName)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Color.mcTextPrimary)
                            .lineLimit(1)

                        HStack(spacing: 6) {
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
        case .processing: return Color.mcTextSecondary
        case .failed: return Color.mcDestructive
        }
    }

    var body: some View {
        Image(systemName: status.icon)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(color)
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

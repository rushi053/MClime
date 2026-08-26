import SwiftUI

// MARK: - SearchDetailView

struct SearchDetailView: View {
    let document: Document
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                HStack(spacing: Spacing.md) {
                    FileTypeIcon(type: document.fileType, size: 52)

                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text(document.name)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(Color.mcTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: Spacing.xs) {
                            Text(document.lastModifiedAt.relativeString())
                            Text("·")
                            Text(document.sizeBytes.formattedFileSize())
                            Text("·")
                            StatusBadge(status: document.status)
                        }
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcTextSecondary)
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.lg)

                // Categories (if any)
                if !document.categoryNames.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.md) {
                        Text("CATEGORIES")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.mcTextSecondary)
                            .kerning(0.8)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Spacing.sm) {
                                ForEach(document.categoryNames, id: \.self) { name in
                                    Text(name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color.mcAccent)
                                        .padding(.horizontal, Spacing.md)
                                        .padding(.vertical, 6)
                                        .background(Color.mcAccent.opacity(0.1))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                    .padding(Spacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.mcSurface)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardShadow()
                    .padding(.horizontal, Spacing.lg)
                }

                // File Metadata
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("DETAILS")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary)
                        .kerning(0.8)

                    DetailMetadataRow(label: "File name", value: document.originalFileName)
                    DetailMetadataRow(label: "File type", value: document.fileExtension.uppercased())
                    DetailMetadataRow(label: "Size", value: document.fileSize.formattedFileSize())
                    DetailMetadataRow(label: "Uploaded", value: document.uploadedAt.formatted(date: .long, time: .omitted))
                    DetailMetadataRow(label: "Status", value: document.status.accessibilityLabel)
                    if document.isStarred {
                        DetailMetadataRow(label: "Starred", value: "Yes")
                    }
                }
                .padding(Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.mcSurface)
                .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                .cardShadow()
                .padding(.horizontal, Spacing.lg)

                Spacer(minLength: Spacing.xl)
            }
        }
        .background(Color.mcBackground.ignoresSafeArea())
        .navigationTitle("Document")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Supporting Views

private struct DetailMetadataRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .top) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Color.mcTextSecondary)
                .frame(width: 90, alignment: .leading)

            Text(value)
                .font(.system(size: 13))
                .foregroundStyle(Color.mcTextPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

#Preview {
    NavigationStack {
        SearchDetailView(document: Document.placeholderData[0])
    }
}

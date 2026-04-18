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
                            .font(.system(size: 18, weight: .semibold))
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

                // Content Preview
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("CONTENT PREVIEW")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary)
                        .kerning(0.8)

                    if let preview = document.contentPreview {
                        Text(preview)
                            .font(.system(size: 16))
                            .foregroundStyle(Color.mcTextPrimary)
                            .lineSpacing(4)
                    } else {
                        Text("No preview available for this file type.")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.mcTextSecondary)
                    }
                }
                .padding(Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.mcSurface)
                .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                .cardShadow()
                .padding(.horizontal, Spacing.lg)

                // File Metadata
                VStack(alignment: .leading, spacing: Spacing.md) {
                    Text("DETAILS")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary)
                        .kerning(0.8)

                    DetailMetadataRow(label: "File name", value: document.name)
                    DetailMetadataRow(label: "File type", value: document.fileExtension.uppercased())
                    DetailMetadataRow(label: "Size", value: document.sizeBytes.formattedFileSize())
                    DetailMetadataRow(label: "Uploaded", value: document.uploadedAt.formatted(date: .long, time: .omitted))
                    DetailMetadataRow(label: "Status", value: document.status.accessibilityLabel)
                }
                .padding(Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.mcSurface)
                .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                .cardShadow()
                .padding(.horizontal, Spacing.lg)

                // Phase 2 placeholder
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    Text("Q&A (PHASE 2)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary)
                        .kerning(0.8)

                    Text("Ask questions about this document using natural language. This feature will be available after API integration.")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.mcTextSecondary)
                        .lineSpacing(3)
                }
                .padding(Spacing.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.mcSurface)
                .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                .cardShadow()
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, Spacing.xl)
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

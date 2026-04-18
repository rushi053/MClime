import SwiftUI

// MARK: - EmptyStateView

struct EmptyStateView: View {
    let icon: String
    let title: String
    let subtitle: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: Spacing.xl) {
            Image(systemName: icon)
                .font(.system(size: 56, weight: .light))
                .foregroundStyle(Color.mcTextSecondary.opacity(0.6))

            VStack(spacing: Spacing.sm) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let actionTitle, let action {
                MCPrimaryButton(title: actionTitle, action: action)
                    .frame(maxWidth: 220)
            }
        }
        .padding(.horizontal, Spacing.xxl)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Preset Empty States

extension EmptyStateView {
    static func noSearchResults(query: String) -> EmptyStateView {
        EmptyStateView(
            icon: "magnifyingglass",
            title: "No results found",
            subtitle: "No documents match \"\(query)\". Try different keywords or check your filters."
        )
    }

    static func searchPrompt() -> EmptyStateView {
        EmptyStateView(
            icon: "doc.text.magnifyingglass",
            title: "Search your documents",
            subtitle: "Type a query to search across all your uploaded documents using AI-powered semantic search."
        )
    }

    static func noDriveFiles(onUpload: @escaping () -> Void) -> EmptyStateView {
        EmptyStateView(
            icon: "tray",
            title: "No documents yet",
            subtitle: "Upload your first document to get started with semantic search.",
            actionTitle: "Upload Document",
            action: onUpload
        )
    }

    static func noTrashItems() -> EmptyStateView {
        EmptyStateView(
            icon: "trash",
            title: "Trash is empty",
            subtitle: "Deleted documents will appear here. You can restore or permanently delete them."
        )
    }
}

#Preview {
    VStack(spacing: Spacing.xxl) {
        EmptyStateView.searchPrompt()
        EmptyStateView.noSearchResults(query: "invoices")
    }
    .padding(Spacing.lg)
    .background(Color.mcBackground)
}

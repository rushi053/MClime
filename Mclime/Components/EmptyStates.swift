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

    /// Empty state for the inside of a folder. Mirrors the visual
    /// weight of `noDriveFiles` so the user gets the same "you can
    /// fix this with one tap" cue at any depth in the folder tree.
    static func noFolderContents(
        folderName: String,
        onUpload: @escaping () -> Void
    ) -> EmptyStateView {
        EmptyStateView(
            icon: "folder",
            title: "\"\(folderName)\" is empty",
            subtitle: "Upload a file or create a subfolder to start organizing this space.",
            actionTitle: "Upload Document",
            action: onUpload
        )
    }

    /// Empty state for the search results screen when a query
    /// returns no documents. Distinct from `noSearchResults(query:)`
    /// (which is the "no semantic matches" state on the Search tab):
    /// this one is for the Drive / folder search field that filters
    /// the existing list.
    ///
    /// `onClearFilters` is optional so the same preset can be used
    /// in surfaces where there's no single "clear filters" action
    /// that makes sense (e.g. read-only screens). When provided,
    /// the state ships with a primary "Clear Filters" CTA that
    /// gives the user a direct out instead of forcing them to hunt
    /// through the filter bar.
    static func noFilterMatches(
        onClearFilters: (() -> Void)? = nil
    ) -> EmptyStateView {
        EmptyStateView(
            icon: "line.3.horizontal.decrease.circle",
            title: "No matches",
            subtitle: "Try a different search or clear your filters to see more documents.",
            actionTitle: onClearFilters == nil ? nil : "Clear Filters",
            action: onClearFilters
        )
    }

    /// Notification center empty state. Same treatment as Drive /
    /// Trash so the inbox doesn't feel like a different app surface.
    static func noNotifications() -> EmptyStateView {
        EmptyStateView(
            icon: "bell.slash",
            title: "You're all caught up",
            subtitle: "We'll let you know when there are new updates about your documents."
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

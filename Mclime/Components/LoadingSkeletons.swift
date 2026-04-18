import SwiftUI

// MARK: - Skeleton Shape

struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat = 16
    var cornerRadius: CGFloat = CornerRadius.badge

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(Color.mcDivider.opacity(0.6))
            .frame(width: width, height: height)
            .shimmer(isActive: true)
    }
}

// MARK: - Document Row Skeleton

struct DocumentRowSkeleton: View {
    var body: some View {
        HStack(spacing: Spacing.base) {
            SkeletonBlock(width: 46, height: 46, cornerRadius: 11)

            VStack(alignment: .leading, spacing: Spacing.sm) {
                SkeletonBlock(width: 180, height: 14)
                SkeletonBlock(width: 120, height: 12)
            }

            Spacer()

            SkeletonBlock(width: 20, height: 20, cornerRadius: 10)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.lg)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
    }
}

// MARK: - Search Result Skeleton

struct SearchResultSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: Spacing.base) {
                SkeletonBlock(width: 40, height: 40, cornerRadius: CornerRadius.button)
                VStack(alignment: .leading, spacing: Spacing.sm) {
                    SkeletonBlock(width: 160, height: 14)
                    SkeletonBlock(width: 100, height: 12)
                }
                Spacer()
            }
            SkeletonBlock(height: 12)
            SkeletonBlock(width: 200, height: 12)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.lg)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
    }
}

// MARK: - Full List Skeleton

struct FileListSkeletonView: View {
    var count: Int = 5

    var body: some View {
        VStack(spacing: Spacing.md) {
            ForEach(0..<count, id: \.self) { _ in
                DocumentRowSkeleton()
            }
        }
    }
}

struct SearchListSkeletonView: View {
    var count: Int = 4

    var body: some View {
        VStack(spacing: Spacing.md) {
            ForEach(0..<count, id: \.self) { _ in
                SearchResultSkeleton()
            }
        }
    }
}

#Preview {
    ScrollView {
        VStack(spacing: Spacing.md) {
            FileListSkeletonView()
            SearchListSkeletonView()
        }
        .padding(.horizontal, Spacing.lg)
    }
    .background(Color.mcBackground)
}

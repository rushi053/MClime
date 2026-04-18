import SwiftUI

// MARK: - Primary Button

struct MCPrimaryButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: {
            HapticManager.shared.light()
            action()
        }) {
            HStack(spacing: Spacing.sm) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.mcAccent)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        }
        .pressAnimation()
        .accessibilityLabel(title)
    }
}

// MARK: - Secondary Button

struct MCSecondaryButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: {
            HapticManager.shared.light()
            action()
        }) {
            HStack(spacing: Spacing.sm) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(Color.mcAccent)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardShadow()
        }
        .pressAnimation()
        .accessibilityLabel(title)
    }
}

// MARK: - Destructive Button

struct MCDestructiveButton: View {
    let title: String
    var icon: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: {
            HapticManager.shared.medium()
            action()
        }) {
            HStack(spacing: Spacing.sm) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 16, weight: .semibold))
                }
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(Color.mcDestructive)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        }
        .pressAnimation()
        .accessibilityLabel(title)
    }
}

// MARK: - Icon Button (circular)

struct MCIconButton: View {
    let icon: String
    var size: CGFloat = 44
    var iconSize: CGFloat = 20
    var foregroundColor: Color = .white
    var backgroundColor: Color = Color.mcAccent
    let action: () -> Void

    var body: some View {
        Button(action: {
            HapticManager.shared.light()
            action()
        }) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(foregroundColor)
                .frame(width: size, height: size)
                .background(backgroundColor)
                .clipShape(Circle())
        }
        .pressAnimation()
        .shadow(color: backgroundColor.opacity(0.3), radius: 8, x: 0, y: 4)
        .accessibilityLabel(icon)
    }
}

#Preview {
    VStack(spacing: Spacing.lg) {
        MCPrimaryButton(title: "Upload Document", icon: "arrow.up.doc") {}
        MCSecondaryButton(title: "Cancel") {}
        MCDestructiveButton(title: "Sign Out", icon: "rectangle.portrait.and.arrow.right") {}
        MCIconButton(icon: "plus") {}
    }
    .padding(Spacing.lg)
    .background(Color.mcBackground)
}

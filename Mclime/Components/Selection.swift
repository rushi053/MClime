import SwiftUI

// MARK: - SelectionBinding
//
// Lightweight value type passed into a row that participates in
// multi-select. Holds the current selected-ness plus a toggle
// callback the host owns. By making it `nil`-able at the call site,
// rows opt into selection mode just by receiving a non-nil value —
// no separate "isInSelectionMode" flag to keep in sync.
//
// Kept as a struct rather than a Binding so the host can decide how
// it wants to model selection internally (Set<String>, an ordered
// array, etc.). The row only needs the boolean + the callback.

struct SelectionBinding {
    let isSelected: Bool
    let toggle: () -> Void
}

// MARK: - SelectionCheckmark
//
// Pill-shaped checkbox shown to the leading edge (list layout) or
// top-leading corner (grid layout) of any row that's currently
// participating in a multi-select. Visual language matches Photos /
// Files: an empty thin-stroke circle when unselected, an accent-
// filled circle with a white check when selected.

struct SelectionCheckmark: View {
    let isSelected: Bool
    var size: CGFloat = 24

    var body: some View {
        ZStack {
            Circle()
                .fill(isSelected ? Color.mcAccent : Color.mcSurface.opacity(0.95))
                .frame(width: size, height: size)
                .shadow(
                    color: Color.black.opacity(isSelected ? 0.12 : 0.08),
                    radius: 2, x: 0, y: 1
                )

            Circle()
                .strokeBorder(
                    isSelected ? Color.mcAccent : Color.mcDivider.opacity(0.85),
                    lineWidth: isSelected ? 0 : 1
                )
                .frame(width: size, height: size)

            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isSelected)
        .accessibilityLabel(isSelected ? "Selected" : "Not selected")
    }
}

// MARK: - SelectionActionBar
//
// Fixed bottom toolbar shown while the user is in multi-select mode.
// Renders a list of `SelectionAction`s as either icon-and-label
// columns (when there's room) or icon-only buttons (≥4 actions).
// The bar floats above the content with a soft material backdrop so
// the rows underneath stay readable while the user reviews their
// selection count.

struct SelectionAction: Identifiable {
    enum Style {
        case primary
        case destructive
    }

    let id: String
    let label: String
    let systemImage: String
    let style: Style
    /// Disabled buttons render dimmed and ignore taps. Used when an
    /// action requires at least one selected item but the user has
    /// deselected everything mid-flow.
    let isEnabled: Bool
    let action: () -> Void

    init(
        id: String,
        label: String,
        systemImage: String,
        style: Style = .primary,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.id = id
        self.label = label
        self.systemImage = systemImage
        self.style = style
        self.isEnabled = isEnabled
        self.action = action
    }
}

struct SelectionActionBar: View {
    let selectionCount: Int
    let actions: [SelectionAction]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(actions) { action in
                Button {
                    HapticManager.shared.light()
                    action.action()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: action.systemImage)
                            .font(.system(size: 18, weight: .semibold))
                        Text(action.label)
                            .font(.system(size: 11, weight: .medium))
                    }
                    .foregroundStyle(tint(for: action))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!action.isEnabled || selectionCount == 0)
                .opacity(action.isEnabled && selectionCount > 0 ? 1 : 0.4)
                .accessibilityLabel(action.label)
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.mcDivider.opacity(0.6))
                .frame(height: 0.5)
        }
    }

    private func tint(for action: SelectionAction) -> Color {
        switch action.style {
        case .primary: return Color.mcAccent
        case .destructive: return Color.mcDestructive
        }
    }
}

import SwiftUI

// MARK: - CustomTabBar

struct CustomTabBar: View {
    @Binding var selectedTab: TabSelection

    var body: some View {
        HStack(spacing: 0) {
            ForEach(TabSelection.allCases, id: \.self) { tab in
                TabBarButton(tab: tab, isSelected: selectedTab == tab) {
                    if selectedTab != tab {
                        HapticManager.shared.selection()
                    }
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                        selectedTab = tab
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 36, style: .continuous)
                .fill(Color.mcSurface)
                .shadow(color: .black.opacity(0.1), radius: 16, x: 0, y: 6)
        )
        .padding(.horizontal, 48)
    }
}

// MARK: - TabBarButton

private struct TabBarButton: View {
    let tab: TabSelection
    let isSelected: Bool
    let action: () -> Void

    private let buttonSize: CGFloat = 52

    var body: some View {
        Button(action: action) {
            Image(systemName: isSelected ? tab.iconFilled : tab.icon)
                .font(.system(size: 24, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(isSelected ? Color.mcAccent : Color.mcTextSecondary)
                .frame(width: buttonSize, height: buttonSize)
                .background(
                    Group {
                        if isSelected {
                            Circle()
                                .fill(Color.mcAccent.opacity(0.1))
                        }
                    }
                )
                .clipShape(Circle())
                .contentShape(Circle())
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel(tab.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

#Preview {
    @Previewable @State var tab: TabSelection = .drive
    VStack {
        Spacer()
        CustomTabBar(selectedTab: $tab)
    }
    .background(Color.mcBackground)
}

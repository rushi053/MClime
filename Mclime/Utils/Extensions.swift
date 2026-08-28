import SwiftUI

// MARK: - View Extensions

extension View {
    func pressAnimation() -> some View {
        self.buttonStyle(PressScaleButtonStyle())
    }

    func shimmer(isActive: Bool) -> some View {
        self.modifier(ShimmerModifier(isActive: isActive))
    }

    func cardShadow() -> some View {
        modifier(ElevatedShadow(style: .regular))
    }

    func cardShadowLight() -> some View {
        modifier(ElevatedShadow(style: .light))
    }

    /// Edge used to lift a white surface off a white canvas. `Color.primary`
    /// tracks the scheme so the line stays a soft black in light mode and
    /// a soft white in dark mode.
    func cardHairline<S: Shape>(_ shape: S) -> some View {
        modifier(CardHairline(shape: shape))
    }
}

// MARK: - CardHairline

private struct CardHairline<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.overlay(
            shape.stroke(
                Color.primary.opacity(colorScheme == .light ? 0.10 : 0.14),
                lineWidth: 0.6
            )
        )
    }
}

// MARK: - ElevatedShadow
//
// On a white canvas the previous 4–7% shadows washed out. Light mode now
// uses a crisp contact edge plus a wider ambient so the card reads as
// lifted. Dark mode already separates via fill color, so it keeps the
// original single shadow.

private struct ElevatedShadow: ViewModifier {
    enum Style { case regular, light }
    let style: Style
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        switch (colorScheme, style) {
        case (.light, .regular):
            content
                .shadow(color: Color.black.opacity(0.06), radius: 2, x: 0, y: 1)
                .shadow(color: Color.black.opacity(0.10), radius: 18, x: 0, y: 8)
        case (.light, .light):
            content
                .shadow(color: Color.black.opacity(0.05), radius: 1.5, x: 0, y: 1)
                .shadow(color: Color.black.opacity(0.08), radius: 12, x: 0, y: 4)
        case (_, .regular):
            content.shadow(color: .black.opacity(0.06), radius: 12, x: 0, y: 4)
        case (_, .light):
            content.shadow(color: .black.opacity(0.04), radius: 8, x: 0, y: 2)
        }
    }
}

// MARK: - PressScaleButtonStyle

private struct PressScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .opacity(configuration.isPressed ? 0.85 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Shimmer Modifier

private struct ShimmerModifier: ViewModifier {
    let isActive: Bool
    @State private var phase: CGFloat = -1

    func body(content: Content) -> some View {
        if isActive {
            content
                .overlay(
                    GeometryReader { geo in
                        LinearGradient(
                            colors: [
                                Color.white.opacity(0),
                                Color.white.opacity(0.12),
                                Color.white.opacity(0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: geo.size.width * 2)
                        .offset(x: phase * geo.size.width * 2)
                        .onAppear {
                            withAnimation(
                                .linear(duration: 1.5).repeatForever(autoreverses: false)
                            ) {
                                phase = 1
                            }
                        }
                    }
                    .clipped()
                )
                .drawingGroup()
        } else {
            content
        }
    }
}

// MARK: - Date Extensions

extension Date {
    func relativeString() -> String {
        let calendar = Calendar.current
        let now = Date()
        let components = calendar.dateComponents([.minute, .hour, .day, .weekOfYear, .month], from: self, to: now)

        if let months = components.month, months > 0 {
            return months == 1 ? "1 month ago" : "\(months) months ago"
        }
        if let weeks = components.weekOfYear, weeks > 0 {
            return weeks == 1 ? "1 week ago" : "\(weeks) weeks ago"
        }
        if let days = components.day, days > 0 {
            return days == 1 ? "1 day ago" : "\(days) days ago"
        }
        if let hours = components.hour, hours > 0 {
            return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
        }
        if let minutes = components.minute, minutes > 0 {
            return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago"
        }
        return "Just now"
    }
}

// MARK: - Int64 Extensions

extension Int64 {
    func formattedFileSize() -> String {
        let kb = Double(self) / 1_024
        let mb = kb / 1_024
        let gb = mb / 1_024

        if gb >= 1 { return String(format: "%.1f GB", gb) }
        if mb >= 1 { return String(format: "%.1f MB", mb) }
        if kb >= 1 { return String(format: "%.0f KB", kb) }
        return "\(self) B"
    }
}

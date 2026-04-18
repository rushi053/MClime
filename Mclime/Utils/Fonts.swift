import SwiftUI

// MARK: - Typography System
// All type styles use Dynamic Type via `.font(.system(...))` so they scale with
// the user's preferred text size. Custom sizes here are the "design default" —
// the system will scale up/down proportionally.

extension Font {
    // MARK: Display
    static let mcHeadline: Font = .system(size: 28, weight: .bold, design: .default)
    static let mcSubheading: Font = .system(size: 18, weight: .semibold, design: .default)

    // MARK: Body
    static let mcBody: Font = .system(size: 16, weight: .regular, design: .default)
    static let mcBodyMedium: Font = .system(size: 16, weight: .medium, design: .default)

    // MARK: Caption
    static let mcCaption: Font = .system(size: 13, weight: .regular, design: .default)
    static let mcCaptionSmall: Font = .system(size: 12, weight: .regular, design: .default)

    // MARK: Labels
    static let mcLabel: Font = .system(size: 11, weight: .medium, design: .default)
}

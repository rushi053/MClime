import UIKit

// MARK: - HapticManager
// Centralises all haptic feedback so call sites stay readable and
// we can globally disable haptics (e.g. for testing) in one place.

final class HapticManager {
    static let shared = HapticManager()
    private init() {}

    // MARK: Impact

    func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func heavy() {
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
    }

    // MARK: Selection

    func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    // MARK: Notification

    func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }

    func warning() {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
    }

    func error() {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
    }
}

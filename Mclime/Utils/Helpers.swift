import SwiftUI

// MARK: - Spacing Constants

enum Spacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let base: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let xxxl: CGFloat = 40
}

// MARK: - Corner Radius Constants

enum CornerRadius {
    static let card: CGFloat = 16
    static let button: CGFloat = 12
    static let input: CGFloat = 12
    static let badge: CGFloat = 8
    static let tab: CGFloat = 24
}

// MARK: - App Error

enum AppError: LocalizedError {
    case networkUnavailable
    case serverError(Int)
    case decodingFailed
    case uploadFailed(String)
    case deleteFailed(String)
    case unknown(String)

    var errorDescription: String? {
        switch self {
        case .networkUnavailable: return "No internet connection. Check your network and try again."
        case .serverError(let code): return "Server returned an error (code \(code)). Please try again."
        case .decodingFailed: return "Failed to process server response. Please try again."
        case .uploadFailed(let name): return "Failed to upload \"\(name)\". Please try again."
        case .deleteFailed(let name): return "Failed to delete \"\(name)\". Please try again."
        case .unknown(let msg): return msg
        }
    }
}

// MARK: - Tab Selection

enum TabSelection: Int, CaseIterable {
    case search = 0
    case drive = 1
    case settings = 2

    var icon: String {
        switch self {
        case .search: return "magnifyingglass"
        case .drive: return "folder"
        case .settings: return "gearshape"
        }
    }

    var iconFilled: String {
        switch self {
        case .search: return "magnifyingglass"
        case .drive: return "folder.fill"
        case .settings: return "gearshape.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .search: return "Search"
        case .drive: return "Drive"
        case .settings: return "Settings"
        }
    }
}

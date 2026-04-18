import Foundation

// MARK: - Document

struct Document: Identifiable, Hashable, Codable {
    let id: String
    var name: String
    let fileExtension: String
    let sizeBytes: Int64
    let uploadedAt: Date
    var lastModifiedAt: Date
    var status: ProcessingStatus
    var contentPreview: String?

    // MARK: Computed

    var displayName: String {
        name.count > 40 ? String(name.prefix(37)) + "..." : name
    }

    var fileType: FileType {
        FileType(extension: fileExtension)
    }

    // MARK: - Processing Status

    enum ProcessingStatus: String, Codable, CaseIterable {
        case ready
        case processing
        case failed

        var icon: String {
            switch self {
            case .ready: return "checkmark.circle.fill"
            case .processing: return "clock.fill"
            case .failed: return "exclamationmark.triangle.fill"
            }
        }

        var accessibilityLabel: String {
            switch self {
            case .ready: return "Ready"
            case .processing: return "Processing"
            case .failed: return "Failed"
            }
        }
    }
}

// MARK: - FileType

enum FileType: Equatable {
    case pdf
    case excel
    case word
    case image
    case other(String)

    init(extension ext: String) {
        switch ext.lowercased() {
        case "pdf": self = .pdf
        case "xlsx", "xls", "csv": self = .excel
        case "docx", "doc", "txt", "rtf": self = .word
        case "png", "jpg", "jpeg", "gif", "webp", "heic": self = .image
        default: self = .other(ext)
        }
    }

    var systemImage: String {
        switch self {
        case .pdf: return "doc.fill"
        case .excel: return "tablecells.fill"
        case .word: return "doc.text.fill"
        case .image: return "photo.fill"
        case .other: return "doc.fill"
        }
    }

    var iconColor: String {
        switch self {
        case .pdf: return "mcIconPDF"
        case .excel: return "mcIconExcel"
        case .word: return "mcIconWord"
        case .image: return "mcIconImage"
        case .other: return "mcTextSecondary"
        }
    }
}

// MARK: - Placeholder Data

extension Document {
    static let placeholderData: [Document] = [
        Document(
            id: "doc-001",
            name: "Annual_Report_2026.pdf",
            fileExtension: "pdf",
            sizeBytes: 2_516_582,
            uploadedAt: Date().addingTimeInterval(-172_800),
            lastModifiedAt: Date().addingTimeInterval(-172_800),
            status: .ready,
            contentPreview: "This annual report covers the full financial year 2026, including revenue streams, operational costs..."
        ),
        Document(
            id: "doc-002",
            name: "Q1_Revenue_Analysis.xlsx",
            fileExtension: "xlsx",
            sizeBytes: 911_360,
            uploadedAt: Date().addingTimeInterval(-432_000),
            lastModifiedAt: Date().addingTimeInterval(-432_000),
            status: .ready,
            contentPreview: "Q1 revenue breakdown by region and product line. North America led with 42% share..."
        ),
        Document(
            id: "doc-003",
            name: "Contract_Vendor_XYZ.pdf",
            fileExtension: "pdf",
            sizeBytes: 1_258_291,
            uploadedAt: Date().addingTimeInterval(-604_800),
            lastModifiedAt: Date().addingTimeInterval(-604_800),
            status: .processing,
            contentPreview: "Master Service Agreement between Acme Corp and Vendor XYZ. Effective date January 1, 2026..."
        ),
        Document(
            id: "doc-004",
            name: "Product_Mockup_v3.png",
            fileExtension: "png",
            sizeBytes: 3_250_585,
            uploadedAt: Date().addingTimeInterval(-1_209_600),
            lastModifiedAt: Date().addingTimeInterval(-1_209_600),
            status: .ready,
            contentPreview: nil
        ),
        Document(
            id: "doc-005",
            name: "Marketing_Strategy.pdf",
            fileExtension: "pdf",
            sizeBytes: 1_887_437,
            uploadedAt: Date().addingTimeInterval(-1_814_400),
            lastModifiedAt: Date().addingTimeInterval(-1_814_400),
            status: .ready,
            contentPreview: "2026 go-to-market strategy focusing on enterprise verticals, partner ecosystem, and product-led growth..."
        ),
        Document(
            id: "doc-006",
            name: "Team_Org_Chart.docx",
            fileExtension: "docx",
            sizeBytes: 456_789,
            uploadedAt: Date().addingTimeInterval(-2_592_000),
            lastModifiedAt: Date().addingTimeInterval(-2_592_000),
            status: .failed,
            contentPreview: "Organizational chart including all departments and reporting lines as of Q1 2026..."
        )
    ]

    static let trashData: [Document] = [
        Document(
            id: "trash-001",
            name: "Old_Budget_2025.xlsx",
            fileExtension: "xlsx",
            sizeBytes: 654_321,
            uploadedAt: Date().addingTimeInterval(-5_184_000),
            lastModifiedAt: Date().addingTimeInterval(-5_184_000),
            status: .ready,
            contentPreview: nil
        ),
        Document(
            id: "trash-002",
            name: "Draft_Proposal.docx",
            fileExtension: "docx",
            sizeBytes: 234_567,
            uploadedAt: Date().addingTimeInterval(-7_776_000),
            lastModifiedAt: Date().addingTimeInterval(-7_776_000),
            status: .ready,
            contentPreview: nil
        )
    ]
}

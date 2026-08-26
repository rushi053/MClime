import SwiftUI

// MARK: - Legal documents
//
// In-app, fully offline renderings of M'Clime's Terms of Service and
// Privacy Policy. Apple requires functional, in-app access to these
// (Guidelines 5.1.1 / 3.1.2), and shipping the text in-app means the
// pages always load even with no network and never 404. The source of
// truth is the published documents dated 27 March 2026; keep this in
// sync when Legal revises them and bump `effectiveDate`.

// MARK: Model

/// A single block of legal copy. Either a flowing paragraph or a
/// bulleted list item — that's all these documents need.
enum LegalBlock: Identifiable {
    case paragraph(String)
    case bullet(String)

    var id: String {
        switch self {
        case .paragraph(let t): return "p:" + t
        case .bullet(let t): return "b:" + t
        }
    }
}

struct LegalSection: Identifiable {
    let id = UUID()
    let heading: String
    let blocks: [LegalBlock]
}

struct LegalDocument {
    let title: String
    let subtitle: String
    let effectiveDate: String
    let contactEmail: String
    let intro: [LegalBlock]
    let sections: [LegalSection]
}

// MARK: - Renderer

struct LegalDocumentView: View {
    let document: LegalDocument

    var body: some View {
        DetailScreen(document.title) {
            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.lg) {
                    header

                    ForEach(document.intro) { block in
                        blockView(block)
                    }

                    ForEach(document.sections) { section in
                        VStack(alignment: .leading, spacing: Spacing.sm) {
                            Text(section.heading)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(Color.mcTextPrimary)
                                .padding(.top, Spacing.sm)

                            ForEach(section.blocks) { block in
                                blockView(block)
                            }
                        }
                    }

                    contactCard
                        .padding(.top, Spacing.sm)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, 120)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(document.subtitle)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
            Text("Effective \(document.effectiveDate)")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, Spacing.sm)
    }

    @ViewBuilder
    private func blockView(_ block: LegalBlock) -> some View {
        switch block {
        case .paragraph(let text):
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Color.mcTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .bullet(let text):
            HStack(alignment: .top, spacing: Spacing.sm) {
                Circle()
                    .fill(Color.mcAccent.opacity(0.6))
                    .frame(width: 5, height: 5)
                    .padding(.top, 7)
                Text(text)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.mcTextPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var contactCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Contact")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.mcTextSecondary)
            Text("M'Clime · Surat City, Gujarat, India")
                .font(.system(size: 14))
                .foregroundStyle(Color.mcTextPrimary)
            Link(document.contactEmail, destination: URL(string: "mailto:\(document.contactEmail)")!)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .fill(Color.mcSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(Color.mcDivider.opacity(0.6), lineWidth: 0.6)
        )
    }
}

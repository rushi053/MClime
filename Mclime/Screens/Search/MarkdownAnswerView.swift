import SwiftUI

// MARK: - MarkdownAnswerView
//
// Block-aware Markdown renderer for AI search answers. The backend
// hands us rich Markdown — bold/italic, bullet & numbered lists,
// footnote-style citations like `[^1]` paired with `[^1]: Source.pdf,
// Page 1` definitions — and prior versions of this screen rendered
// the whole thing as a single plain-text blob, which buried the
// formatting and made the citations look like raw syntax.
//
// What this view does:
//
//   1. Splits the answer into blocks (heading / paragraph / bullet
//      list / numbered list) so each gets the right SwiftUI shape.
//   2. Extracts footnote *definitions* (`[^N]: …`) out of the visible
//      body — they're redundant with the Sources section below, and
//      the page hint (`Page 1`) gets surfaced on the matching source
//      row instead.
//   3. Rewrites footnote *references* (`[^N]`) inside paragraphs as
//      Markdown links targeting `mclime-cite://N`, which are then
//      styled as small superscript-style accent chips. Taps are
//      routed back through `OpenURLAction` in the parent view.
//
// All blocks share consistent typography (16pt body, 5pt line
// spacing) so the answer reads as one continuous response rather
// than a stack of unrelated views.

struct MarkdownAnswerView: View {
    let parsed: ParsedAnswer
    /// Receives the 1-based footnote index (matches the user-visible
    /// `[^1]` etc.) when a citation is tapped. The caller maps that
    /// to the corresponding `SearchSource`.
    let onSelectFootnote: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(Array(parsed.blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            if url.scheme == "mclime-cite",
               let host = url.host,
               let idx = Int(host) {
                onSelectFootnote(idx)
                return .handled
            }
            return .systemAction
        })
    }

    // MARK: - Block dispatch

    @ViewBuilder
    private func blockView(_ block: ParsedAnswer.Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inlineAttributed(text))
                .font(.system(size: headingSize(for: level), weight: .semibold))
                .foregroundStyle(Color.mcTextPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

        case .paragraph(let text):
            Text(inlineAttributed(text))
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)
                .lineSpacing(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

        case .bulletList(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    listItemRow(marker: bulletMarker, item: item)
                }
            }

        case .numberedList(let items):
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, entry in
                    listItemRow(marker: "\(entry.number).", item: entry.text, isNumber: true)
                }
            }
        }
    }

    /// Single list-item row used by both bullet and numbered variants
    /// so the indentation rhythm stays identical between them.
    @ViewBuilder
    private func listItemRow(marker: String, item: String, isNumber: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(marker)
                .font(.system(size: 16, weight: isNumber ? .semibold : .regular))
                .foregroundStyle(Color.mcAccent)
                .frame(width: isNumber ? 22 : 12, alignment: isNumber ? .trailing : .leading)

            Text(inlineAttributed(item))
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)
                .lineSpacing(4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        }
    }

    // MARK: - Inline formatting

    /// Converts a raw Markdown line into an `AttributedString` with
    /// bold/italic/links rendered, *and* citation references
    /// (`[^N]`) pre-rewritten as `mclime-cite://N` links so the
    /// `OpenURLAction` above can intercept them.
    ///
    /// `interpretedSyntax: .inlineOnlyPreservingWhitespace` keeps the
    /// parser from re-interpreting block-level Markdown — block
    /// detection happens upstream in `MarkdownAnswerParser`, so the
    /// inline pass should only handle inline syntax.
    private func inlineAttributed(_ raw: String) -> AttributedString {
        let rewritten = MarkdownAnswerParser.rewriteFootnoteReferences(raw)

        var options = AttributedString.MarkdownParsingOptions()
        options.interpretedSyntax = .inlineOnlyPreservingWhitespace

        var attr: AttributedString
        do {
            attr = try AttributedString(markdown: rewritten, options: options)
        } catch {
            // Fall back to plain text — better to show a slightly less
            // formatted answer than no answer at all.
            return AttributedString(rewritten)
        }

        // Style citation links as small accent-coloured superscript
        // chips. The default Markdown link styling is a blue underline,
        // which would compete with the answer body — citations should
        // read as inline metadata, not body text.
        for run in attr.runs {
            if let link = run.link, link.scheme == "mclime-cite" {
                let range = run.range
                attr[range].foregroundColor = Color.mcAccent
                attr[range].font = .system(size: 11, weight: .semibold)
                attr[range].baselineOffset = 5
                attr[range].underlineStyle = nil
            }
        }
        return attr
    }

    private func headingSize(for level: Int) -> CGFloat {
        switch level {
        case 1: return 22
        case 2: return 19
        default: return 17
        }
    }

    /// Filled-circle bullet — softer than the typographic `•` (which
    /// sits below the cap line on most fonts and reads as an
    /// afterthought).
    private var bulletMarker: String { "•" }
}

// MARK: - ParsedAnswer

struct ParsedAnswer: Equatable {
    var blocks: [Block]
    /// Footnote-index → display label (e.g. `1` → `Ahm-blr ticket.pdf,
    /// Page 1`). Surfaced separately so the Sources section can pull
    /// out the page hint for each matching source.
    var footnoteLabels: [Int: String]

    enum Block: Equatable {
        case heading(level: Int, text: String)
        case paragraph(String)
        case bulletList([String])
        case numberedList([NumberedItem])
    }

    struct NumberedItem: Equatable {
        let number: Int
        let text: String
    }

    static let empty = ParsedAnswer(blocks: [], footnoteLabels: [:])

    /// Pulls the page reference out of a footnote label, when present.
    /// `"Ahm-blr ticket.pdf, Page 1"` → `"Page 1"`. Returns nil for
    /// labels without a recognizable page hint so callers can fall
    /// back to other subtitle text.
    func pageHint(for index: Int) -> String? {
        guard let label = footnoteLabels[index] else { return nil }
        return MarkdownAnswerParser.extractPageHint(from: label)
    }
}

// MARK: - MarkdownAnswerParser

enum MarkdownAnswerParser {
    /// Top-level entry point. Splits the raw answer into blocks and
    /// extracts the footnote definitions in one pass.
    static func parse(_ raw: String) -> ParsedAnswer {
        let normalized = normalizeLineEndings(raw)
        let (body, footnotes) = extractFootnoteDefinitions(from: normalized)
        let blocks = parseBlocks(from: body)
        return ParsedAnswer(blocks: blocks, footnoteLabels: footnotes)
    }

    // MARK: Footnote handling

    /// Extracts every `[^N]: label` line from the input and returns
    /// the body with those lines removed plus the index→label map.
    /// Lines that contain only a footnote definition are dropped
    /// entirely so we don't leave behind blank lines that distort
    /// paragraph spacing.
    private static func extractFootnoteDefinitions(
        from text: String
    ) -> (body: String, footnotes: [Int: String]) {
        var footnotes: [Int: String] = [:]
        var bodyLines: [String] = []

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if let match = footnoteDefinitionRegex.firstMatch(
                in: trimmed,
                range: NSRange(trimmed.startIndex..., in: trimmed)
            ),
               match.numberOfRanges >= 3,
               let numRange = Range(match.range(at: 1), in: trimmed),
               let labelRange = Range(match.range(at: 2), in: trimmed),
               let num = Int(trimmed[numRange])
            {
                footnotes[num] = String(trimmed[labelRange])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            bodyLines.append(line)
        }

        // Drop the trailing blank lines that footnote stripping often
        // leaves behind so the answer doesn't end with empty space.
        while let last = bodyLines.last,
              last.trimmingCharacters(in: .whitespaces).isEmpty {
            bodyLines.removeLast()
        }

        return (bodyLines.joined(separator: "\n"), footnotes)
    }

    /// Rewrites `[^N]` references in inline text as Markdown links
    /// targeting our custom `mclime-cite://N` scheme. Run after block
    /// detection so we don't touch the footnote *definition* lines
    /// (which are extracted upstream).
    static func rewriteFootnoteReferences(_ text: String) -> String {
        let nsText = text as NSString
        let range = NSRange(location: 0, length: nsText.length)
        let matches = footnoteReferenceRegex.matches(in: text, range: range)
        guard !matches.isEmpty else { return text }

        var result = text
        // Reverse-iterate so each replacement keeps earlier ranges
        // valid in the mutable string.
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2,
                  let numNSRange = Range(match.range(at: 1), in: result),
                  let fullRange = Range(match.range, in: result)
            else { continue }
            let num = result[numNSRange]
            // The visible label is just the number — the surrounding
            // brackets are added back via Markdown styling so the
            // citation reads as `[1]` even though the link text is
            // just `1`. Keeping the link target stable on the bare
            // number makes the regex on the parse side simpler too.
            result.replaceSubrange(fullRange, with: "[\(num)](mclime-cite://\(num))")
        }
        return result
    }

    /// Best-effort extraction of `Page N` (or `p. N`, `pg. N`) from a
    /// footnote definition. Used to enrich source-row subtitles.
    static func extractPageHint(from label: String) -> String? {
        guard let match = pageHintRegex.firstMatch(
            in: label,
            range: NSRange(label.startIndex..., in: label)
        ),
              match.numberOfRanges >= 2,
              let numRange = Range(match.range(at: 1), in: label)
        else { return nil }
        return "Page \(label[numRange])"
    }

    // MARK: Block parsing

    private static func parseBlocks(from text: String) -> [Block] {
        // Treat any run of two-or-more newlines as a paragraph break.
        // Markdown's "two trailing spaces" soft-break is *within* a
        // paragraph and gets handled by AttributedString's inline
        // parser, so we leave those alone here.
        let chunks = text
            .components(separatedBy: paragraphBreak)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var blocks: [Block] = []
        for chunk in chunks {
            blocks.append(contentsOf: classify(chunk: chunk))
        }
        return blocks
    }

    /// Decides whether a chunk is a heading, list, or paragraph.
    /// Lists are returned as a single block even when interleaved
    /// with non-list lines — those non-list lines become a separate
    /// paragraph block — so the renderer can use the right shape for
    /// each segment.
    private static func classify(chunk: String) -> [Block] {
        let lines = chunk.components(separatedBy: "\n")

        // Single-line heading?
        if lines.count == 1, let heading = parseHeading(lines[0]) {
            return [heading]
        }

        // Walk the lines and group runs of bullet/numbered items into
        // list blocks. Anything else collapses into a paragraph block
        // (preserving line breaks via the trailing-spaces convention).
        var blocks: [Block] = []
        var currentBullets: [String] = []
        var currentNumbered: [ParsedAnswer.NumberedItem] = []
        var currentParagraph: [String] = []

        func flushBullets() {
            if !currentBullets.isEmpty {
                blocks.append(.bulletList(currentBullets))
                currentBullets.removeAll()
            }
        }
        func flushNumbered() {
            if !currentNumbered.isEmpty {
                blocks.append(.numberedList(currentNumbered))
                currentNumbered.removeAll()
            }
        }
        func flushParagraph() {
            if !currentParagraph.isEmpty {
                let joined = currentParagraph.joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !joined.isEmpty {
                    blocks.append(.paragraph(joined))
                }
                currentParagraph.removeAll()
            }
        }

        for line in lines {
            if let item = parseBulletItem(line) {
                flushNumbered()
                flushParagraph()
                currentBullets.append(item)
                continue
            }
            if let entry = parseNumberedItem(line) {
                flushBullets()
                flushParagraph()
                currentNumbered.append(entry)
                continue
            }
            flushBullets()
            flushNumbered()
            currentParagraph.append(line)
        }
        flushBullets()
        flushNumbered()
        flushParagraph()
        return blocks
    }

    private static func parseHeading(_ line: String) -> Block? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return nil }
        let hashes = trimmed.prefix { $0 == "#" }.count
        guard hashes >= 1 && hashes <= 6 else { return nil }
        let body = String(trimmed.dropFirst(hashes))
            .trimmingCharacters(in: .whitespaces)
        guard !body.isEmpty else { return nil }
        return .heading(level: hashes, text: body)
    }

    private static func parseBulletItem(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        for marker in ["- ", "* ", "+ "] {
            if trimmed.hasPrefix(marker) {
                return String(trimmed.dropFirst(marker.count))
            }
        }
        return nil
    }

    private static func parseNumberedItem(_ line: String) -> ParsedAnswer.NumberedItem? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard let match = numberedItemRegex.firstMatch(
            in: trimmed,
            range: NSRange(trimmed.startIndex..., in: trimmed)
        ),
              match.numberOfRanges >= 3,
              let numRange = Range(match.range(at: 1), in: trimmed),
              let textRange = Range(match.range(at: 2), in: trimmed),
              let num = Int(trimmed[numRange])
        else { return nil }
        return ParsedAnswer.NumberedItem(
            number: num,
            text: String(trimmed[textRange])
        )
    }

    private static func normalizeLineEndings(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
    }

    // MARK: Regex
    //
    // Compiled once so repeated answer renders don't repeatedly re-
    // compile; failures here are programmer errors.
    // swiftlint:disable force_try

    private static let footnoteDefinitionRegex = try! NSRegularExpression(
        pattern: #"^\[\^(\d+)\]:\s*(.+?)\s*$"#
    )

    private static let footnoteReferenceRegex = try! NSRegularExpression(
        pattern: #"\[\^(\d+)\]"#
    )

    private static let numberedItemRegex = try! NSRegularExpression(
        pattern: #"^(\d+)[.)]\s+(.+)$"#
    )

    private static let pageHintRegex = try! NSRegularExpression(
        pattern: #"(?i)(?:page|pg\.?|p\.)\s*(\d+)"#
    )

    /// Two or more newlines in a row, with optional whitespace
    /// between, separate paragraph chunks.
    private static let paragraphBreak = "\n\n"

    // swiftlint:enable force_try
}

// `Block` is referenced from `parseBlocks` etc. — nominal alias so
// callers inside this file can write `.paragraph(...)` without
// qualifying with `ParsedAnswer.`.
private typealias Block = ParsedAnswer.Block

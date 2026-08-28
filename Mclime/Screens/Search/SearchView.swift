import SwiftUI
import UIKit

// MARK: - SearchView
// Two visual states sharing one ScrollView so the transition between them
// can animate continuously rather than swapping screens:
//   • Idle (home): logo + subtitle + search bar + action pills + suggestions.
//   • Q&A: logo + question + answer card + a "New Chat" button pinned to the
//     top trailing corner that returns the user to the idle home state.
// The split is driven by `viewModel.layoutCollapsed`; the search bar, pills
// and suggestions are removed entirely from the Q&A layout so the answer has
// the full screen to breathe.

struct SearchView: View {
    @StateObject private var viewModel = SearchViewModel()
    @EnvironmentObject private var appState: AppState
    @FocusState private var inputFocused: Bool
    /// Tapped source row, if any. Drives the metadata sheet.
    @State private var selectedSource: SearchSource?
    /// Persisted AI data-sharing consent (Guideline 5.1.1(i)/5.1.2(i)).
    /// No question is sent to the third-party AI service until the user
    /// has agreed in `AIConsentFlow`.
    @ObservedObject private var aiDisclosure = AIDisclosureStore.shared
    @State private var showAIConsent: Bool = false
    /// The search action deferred while the consent flow is shown.
    /// Run once (and only once) after the user agrees.
    @State private var pendingSearch: (() -> Void)?

    private var collapsed: Bool { viewModel.layoutCollapsed }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Color.mcBackground.ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {

                        Spacer()
                            .frame(height: collapsed ? 0 : UIScreen.main.bounds.height * 0.25)

                        // MARK: Logo
                        Image("mcLogo")
                            .resizable()
                            .scaledToFit()
                            .frame(height: collapsed ? 28 : 44)
                            .frame(maxWidth: .infinity)
                            .padding(.top, collapsed ? Spacing.xl : 0)
                            .padding(.bottom, collapsed ? Spacing.lg : 0)
                            .accessibilityLabel("M'Clime")

                        // Spacer between logo area and search bar
                        Spacer()
                            .frame(height: collapsed ? 0 : Spacing.xxxl)

                        // MARK: Search Bar + Pills + Suggestions (idle only)
                        // Driven by `showInputChrome` rather than `collapsed`
                        // so the chrome can fade out *before* the logo starts
                        // shrinking on submit (and fade in *after* the logo
                        // has finished growing on new chat). Decoupling the
                        // two stages is what keeps the logo's motion from
                        // feeling rushed.
                        if viewModel.showInputChrome {
                            SearchInputBar(
                                text: $viewModel.inputText,
                                isFocused: $inputFocused,
                                isLoading: viewModel.isLoading,
                                selectedAction: viewModel.selectedAction,
                                onSubmit: {
                                    submitAndDismissKeyboard()
                                }
                            )
                            .padding(.horizontal, Spacing.lg)
                            .transition(.opacity.combined(with: .offset(y: -8)))

                            SearchActionsRow(
                                selectedAction: viewModel.selectedAction,
                                onToggle: { viewModel.toggleAction($0) }
                            )
                            .padding(.top, Spacing.md)
                            .transition(.opacity.combined(with: .offset(y: -8)))

                            idleSuggestionsSection
                                .padding(.top, Spacing.xl)
                                .transition(.opacity.combined(with: .offset(y: 12)))
                        }

                        if collapsed {
                            // Breathing room between the logo and the question
                            // header now that the search bar is gone.
                            Spacer().frame(height: Spacing.lg)
                        }

                        // MARK: Question Header (phase 2)
                        if viewModel.showQuestion {
                            questionHeader
                                .padding(.horizontal, Spacing.lg)
                                .padding(.bottom, Spacing.lg)
                                .transition(.opacity.combined(with: .offset(y: 10)))
                                .id("questionAnchor")
                        }

                        // MARK: Answer Card (phase 3)
                        // Subtle rise + barely-there scale. Bigger offsets feel
                        // jumpy on a 120 Hz screen; this reads as a soft fade-up.
                        if viewModel.showAnswerCard {
                            answerSection
                                .padding(.horizontal, Spacing.lg)
                                .transition(
                                    .opacity
                                        .combined(with: .offset(y: 14))
                                        .combined(with: .scale(scale: 0.98, anchor: .top))
                                )
                        }

                        // Bottom space — tuned for visual balance only. The
                        // system tab bar provides its own safe-area inset, so
                        // we don't need to push content above it manually.
                        if !collapsed {
                            Spacer()
                                .frame(height: UIScreen.main.bounds.height * 0.12)
                        } else {
                            Spacer().frame(height: Spacing.xxl)
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
        }
        // MARK: New Chat Button (Q&A only)
        // Floats over the scroll content so it stays pinned to the top
        // trailing corner while the conversation scrolls underneath.
        .overlay(alignment: .topTrailing) {
            if collapsed {
                NewChatButton {
                    viewModel.startNewChat()
                }
                .padding(.trailing, Spacing.lg)
                .padding(.top, Spacing.sm)
                .transition(.scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .sheet(item: $selectedSource) { source in
            SourceDetailSheet(source: source)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showAIConsent) {
            AIConsentFlow(
                onAgree: {
                    aiDisclosure.grantConsent()
                    showAIConsent = false
                    let pending = pendingSearch
                    pendingSearch = nil
                    // Let the sheet finish dismissing before we kick off
                    // the search animation, so the two don't fight.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        pending?()
                    }
                },
                onLogout: {
                    showAIConsent = false
                    pendingSearch = nil
                    appState.signOut()
                }
            )
            .presentationDetents([.large])
            .interactiveDismissDisabled(true)
        }
    }

    // MARK: - AI consent gate
    //
    // Any path that would send a question to the third-party AI service
    // must route through here first. If the user hasn't consented yet we
    // stash the action and show the consent flow; the action runs only
    // after they tap "Agree and continue".
    private func runGatedByAIConsent(_ perform: @escaping () -> Void) {
        if aiDisclosure.hasConsented {
            perform()
        } else {
            inputFocused = false
            pendingSearch = perform
            showAIConsent = true
        }
    }

    // MARK: - Submit

    /// Drops keyboard focus first so iOS can begin its native keyboard
    /// dismissal animation, then triggers the question submit on the next
    /// runloop tick. Running both in the same frame would race: the answer
    /// transition would start while the keyboard is still mid-collapse,
    /// which is exactly the jumpy feeling we want to avoid. The 0.05s gap
    /// is enough for the keyboard to commit its slide-out, and short
    /// enough that it still reads as a single, intentional motion.
    private func submitAndDismissKeyboard() {
        inputFocused = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            runGatedByAIConsent { viewModel.submitQuestion() }
        }
    }

    // MARK: - Answer Section

    @ViewBuilder
    private var answerSection: some View {
        if viewModel.isLoading {
            LoadingAnswerCard()
                .transition(
                    .asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.97, anchor: .top)),
                        removal: .opacity.combined(with: .scale(scale: 0.98))
                    )
                )
        } else if !viewModel.currentAnswer.isEmpty {
            AnswerCard(
                answer: viewModel.currentAnswer,
                isError: viewModel.isError,
                refinedQuery: viewModel.refinedQuery,
                processingTimeMs: viewModel.processingTimeMs,
                totalDocuments: viewModel.totalDocuments,
                sources: viewModel.relevantSources,
                vote: viewModel.vote,
                onVote: { viewModel.submitVote($0) },
                onSelectSource: { selectedSource = $0 },
                onRetry: { viewModel.retryLast() }
            )
            .transition(
                .asymmetric(
                    insertion: .opacity
                        .combined(with: .offset(y: 16))
                        .combined(with: .scale(scale: 0.97, anchor: .top)),
                    removal: .opacity
                )
            )
        }
    }

    // MARK: - Question Header
    // Now a card. The visual weight previously sat on the answer; inverting
    // it puts the user's question in the "envelope" and lets the answer
    // breathe across the full width of the screen.

    private var questionHeader: some View {
        ExpandableText(
            text: viewModel.currentQuestion,
            collapsedLineLimit: 4,
            font: .system(size: 17, weight: .semibold),
            lineSpacing: 2
        )
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardHairline(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
    }

    // MARK: - Idle Suggestions

    /// Shown only on the home (idle) state. When the user has prior
    /// searches we surface the most recent ones first; if the list
    /// is empty we fall back to the static "try this" suggestions.
    @ViewBuilder
    private var idleSuggestionsSection: some View {
        if !viewModel.recentSearches.isEmpty {
            VStack(spacing: Spacing.md) {
                HStack {
                    Text("Recent")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary)
                        .kerning(0.6)
                        .textCase(.uppercase)
                    Spacer()
                    Button {
                        viewModel.clearAllRecents()
                    } label: {
                        Text("Clear")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.mcAccent)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear all recent searches")
                }
                .padding(.horizontal, Spacing.lg)

                VStack(spacing: Spacing.sm) {
                    ForEach(viewModel.recentSearches.prefix(5)) { recent in
                        RecentSearchRow(
                            recent: recent,
                            onTap: {
                                HapticManager.shared.light()
                                viewModel.openRecent(recent)
                            },
                            onRemove: {
                                viewModel.removeRecent(recent)
                            }
                        )
                    }
                }
                .padding(.horizontal, Spacing.lg)
            }
        } else {
            staticSuggestions
        }
    }

    private var staticSuggestions: some View {
        VStack(spacing: Spacing.md) {
            ForEach(suggestions, id: \.self) { suggestion in
                Button {
                    HapticManager.shared.light()
                    viewModel.inputText = suggestion
                    submitAndDismissKeyboard()
                } label: {
                    HStack(spacing: Spacing.md) {
                        Image(systemName: "sparkle")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Color.mcAccent)

                        Text(suggestion)
                            .font(.system(size: 15))
                            .foregroundStyle(Color.mcTextPrimary)
                            .lineLimit(1)

                        Spacer()

                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.mcTextSecondary)
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.base)
                    .background(Color.mcSurface)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardHairline(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                    .cardShadowLight()
                }
                .pressAnimation()
            }
        }
        .padding(.horizontal, Spacing.lg)
    }

    private let suggestions = [
        "Summarize the annual report",
        "What are the key revenue metrics?",
        "Compare Q1 vs Q2 performance"
    ]
}

// MARK: - RecentSearchRow

private struct RecentSearchRow: View {
    let recent: RecentSearch
    let onTap: () -> Void
    let onRemove: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.md) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.mcAccent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(recent.question)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.mcTextPrimary)
                        .lineLimit(1)
                    Text(recent.createdAt.relativeString())
                        .font(.system(size: 12))
                        .foregroundStyle(Color.mcTextSecondary)
                }

                Spacer()

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.base)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardHairline(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .cardShadowLight()
        }
        .pressAnimation()
        .accessibilityLabel("Recent search: \(recent.question)")
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive, action: onRemove) {
                Label("Delete", systemImage: "trash")
            }
        }
        .contextMenu {
            Button(role: .destructive, action: onRemove) {
                Label("Remove from Recents", systemImage: "trash")
            }
        }
    }
}

// MARK: - SearchInputBar

private struct SearchInputBar: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let isLoading: Bool
    let selectedAction: SearchAction?
    let onSubmit: () -> Void

    private var canSubmit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isLoading
    }

    private var placeholder: String {
        selectedAction?.placeholder ?? "Ask a question..."
    }

    var body: some View {
        // Two-row layout: the typed text fills the full bar width
        // above a hairline divider, and the search-context icon plus
        // mic / send buttons live in a dedicated action row beneath.
        // This is the pattern Cursor, Claude desktop, Notion AI, and
        // recent ChatGPT builds all use — long prompts get the bar's
        // entire horizontal real estate instead of being squeezed
        // between leading and trailing controls.
        VStack(spacing: 0) {

            // MARK: Text area (full width, top of the bar)
            TextField(placeholder, text: $text, axis: .vertical)
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)
                .tint(Color.mcAccent)
                // Now that the text area owns the full width we can
                // afford a couple more lines before forcing scroll —
                // bumped from 5 → 6.
                .lineLimit(1...6)
                .focused(isFocused)
                .submitLabel(.send)
                .onSubmit {
                    if canSubmit { onSubmit() }
                }
                .accessibilityHint("Type your question and tap Send")
                // `topLeading` so the placeholder and growing text
                // anchor to the top-left rather than vertically
                // recentering as the field's height changes.
                //
                // `minHeight: 44` gives the empty state a deliberate
                // "writing surface" feel — without it the placeholder
                // is a single thin line stranded above the action row,
                // making the bar look bottom-heavy. Once the user
                // types past two short lines this floor stops mattering
                // and the field just grows naturally from there.
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.md)
                .padding(.bottom, Spacing.sm)

            // MARK: Hairline divider
            // mcDivider at full opacity is too heavy on the surface
            // card; the soft 60% reads as a structural separator
            // without competing with the typed text.
            Rectangle()
                .fill(Color.mcDivider.opacity(0.6))
                .frame(height: 0.5)

            // MARK: Action row (bottom)
            HStack(spacing: Spacing.sm) {
                // Leading: search-context indicator. Mirrors the
                // highlighted pill below the bar — accent tint with a
                // soft fill when an action is active, neutral otherwise.
                // Filling the otherwise-empty bottom-left area answers
                // the brief about not leaving blank space on the sides.
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selectedAction == nil ? Color.mcTextSecondary : Color.mcAccent)
                    .frame(width: 32, height: 32)
                    .background(
                        Circle()
                            .fill(selectedAction == nil ? Color.clear : Color.mcAccent.opacity(0.12))
                    )
                    .animation(.smooth(duration: 0.2), value: selectedAction)

                Spacer(minLength: 0)

                Button(action: onSubmit) {
                    ZStack {
                        Circle()
                            .fill(canSubmit ? Color.mcAccent : Color.mcDivider)
                            .frame(width: 36, height: 36)

                        if isLoading {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(0.65)
                                .tint(.white)
                        } else {
                            Image(systemName: "arrow.up")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(canSubmit ? .white : Color.mcTextSecondary)
                        }
                    }
                }
                .disabled(!canSubmit)
                .animation(.spring(response: 0.25, dampingFraction: 0.7), value: canSubmit)
                .accessibilityLabel("Send question")
            }
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, 6)
        }
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .cardHairline(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .cardShadow()
        .animation(.smooth(duration: 0.2), value: text.count)
    }
}

// MARK: - NewChatButton (top-right, only shown on the Q&A screen)

private struct NewChatButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.mcTextPrimary)
                .frame(width: 40, height: 40)
                .background(
                    Circle()
                        .fill(Color.mcSurface)
                )
                .overlay(
                    Circle()
                        .stroke(Color.mcDivider.opacity(0.6), lineWidth: 0.5)
                )
                .cardShadowLight()
        }
        .buttonStyle(.plain)
        .pressAnimation()
        .accessibilityLabel("New chat")
        .accessibilityHint("Returns to the home screen to start a new conversation")
    }
}

// MARK: - SearchActionsRow (horizontal pills under search bar)

private struct SearchActionsRow: View {
    let selectedAction: SearchAction?
    let onToggle: (SearchAction) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(SearchAction.allCases) { action in
                    SearchActionPill(
                        action: action,
                        isSelected: selectedAction == action,
                        onTap: { onToggle(action) }
                    )
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, 4)
        }
    }
}

private struct SearchActionPill: View {
    let action: SearchAction
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: action.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : Color.mcAccent)

                Text(action.label)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(isSelected ? .white : Color.mcTextPrimary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(isSelected ? Color.mcAccent : Color.mcSurface)
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : Color.primary.opacity(0.10), lineWidth: 0.6)
            )
        }
        .pressAnimation()
        .accessibilityLabel(action.label)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - M'Clime Icon Badge

private struct MCIconBadge: View {
    let size: CGFloat
    var isError: Bool = false

    private var tint: Color { isError ? Color.mcDestructive : Color.mcAccent }

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.mcSurface)
                .frame(width: size, height: size)

            Circle()
                .strokeBorder(tint.opacity(0.25), lineWidth: 1.5)
                .frame(width: size, height: size)

            Image("mcIcon")
                .resizable()
                .scaledToFit()
                .frame(width: size * 0.45, height: size * 0.45)
                .foregroundStyle(tint)
        }
    }
}

// MARK: - Answer Card

private struct AnswerCard: View {
    let answer: String
    let isError: Bool
    let refinedQuery: String?
    let processingTimeMs: Int?
    let totalDocuments: Int?
    let sources: [SearchSource]
    let vote: SearchVote
    let onVote: (SearchVote) -> Void
    let onSelectSource: (SearchSource) -> Void
    /// Re-runs the failed search. Only shown in the error state.
    var onRetry: (() -> Void)? = nil

    /// Parses the raw markdown answer once per render. The parser is
    /// pure / cheap (string scanning + a couple of regex passes) so
    /// it's fine to recompute on each body invalidation rather than
    /// caching it across views.
    private var parsed: ParsedAnswer {
        isError ? .empty : MarkdownAnswerParser.parse(answer)
    }

    var body: some View {
        // No surface, no shadow — the answer reads directly on the page
        // so it has the full screen width to breathe. The visual weight
        // sits on the question card above instead.
        VStack(alignment: .leading, spacing: Spacing.base) {
            HStack(spacing: Spacing.sm) {
                MCIconBadge(size: 38, isError: isError)

                Text(isError ? "Error" : "Answer")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isError ? Color.mcDestructive : Color.mcAccent)

                Spacer()

                if !isError {
                    // Tight cluster of feedback affordances. Order follows
                    // the convention users already expect from chat
                    // assistants: copy first, then the two vote buttons.
                    HStack(spacing: Spacing.xs) {
                        CopyTextButton(text: answer)
                        VoteButton(kind: .up, isSelected: vote == .up) {
                            onVote(.up)
                        }
                        VoteButton(kind: .down, isSelected: vote == .down) {
                            onVote(.down)
                        }
                    }
                }
            }

            answerBody
                .frame(maxWidth: .infinity, alignment: .leading)

            if !isError {
                if !sources.isEmpty {
                    sourcesSection
                        .padding(.top, Spacing.sm)
                }
                metaFooter
                    .padding(.top, Spacing.xs)
            } else if let onRetry {
                Button {
                    HapticManager.shared.light()
                    onRetry()
                } label: {
                    HStack(spacing: Spacing.sm) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 14, weight: .semibold))
                        Text("Try again")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(Color.mcAccent)
                    .padding(.vertical, Spacing.sm)
                    .padding(.horizontal, Spacing.base)
                    .background(Color.mcAccent.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, Spacing.xs)
                .accessibilityLabel("Try again")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Either the structured Markdown renderer (happy path) or a
    /// plain-text fallback for error states. Errors come through as
    /// short single-line strings, so they don't benefit from block
    /// parsing and are easier to read in the destructive colour.
    @ViewBuilder
    private var answerBody: some View {
        if isError {
            Text(answer)
                .font(.system(size: 16))
                .foregroundStyle(Color.mcDestructive)
                .lineSpacing(5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        } else {
            MarkdownAnswerView(parsed: parsed) { footnoteIndex in
                HapticManager.shared.light()
                // Footnotes are 1-indexed in the source text; sources
                // are 0-indexed in the array. Guard against malformed
                // citation indexes so a stale `[^9]` never crashes.
                guard let source = sources[safeIndex: footnoteIndex - 1] else {
                    return
                }
                onSelectSource(source)
            }
        }
    }

    /// Subtle metadata row underneath the answer + sources. The raw
    /// `processingTimeMs` is humanized (`42903 ms` → `42.9 s`) and the
    /// "documents scanned" copy is singular/plural-correct so the line
    /// reads as polished metadata rather than a raw debug string.
    @ViewBuilder
    private var metaFooter: some View {
        let parts: [String] = [
            refinedQuery.map { "Refined: \($0)" },
            processingTimeMs.map(formatProcessingTime),
            totalDocuments.map { count in
                "\(count) source\(count == 1 ? "" : "s") scanned"
            }
        ].compactMap { $0 }

        if !parts.isEmpty {
            Text(parts.joined(separator: "  ·  "))
                .font(.system(size: 12))
                .foregroundStyle(Color.mcTextSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func formatProcessingTime(_ ms: Int) -> String {
        if ms < 1000 { return "\(ms) ms" }
        let seconds = Double(ms) / 1000
        if seconds < 10 {
            return String(format: "%.1f s", seconds)
        }
        return "\(Int(seconds.rounded())) s"
    }

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            MCDivider()

            HStack(spacing: Spacing.sm) {
                Text("Sources")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)

                Text("\(sources.count)")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.mcAccent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.mcAccent.opacity(0.1))
                    .clipShape(Capsule())

                Spacer()
            }
            .padding(.top, Spacing.sm)

            VStack(spacing: Spacing.sm) {
                ForEach(Array(sources.enumerated()), id: \.element.id) { idx, source in
                    SourceRow(
                        source: source,
                        index: idx + 1,
                        pageHint: parsed.pageHint(for: idx + 1)
                    ) {
                        HapticManager.shared.light()
                        onSelectSource(source)
                    }
                }
            }
        }
    }
}

// Safe-subscript helper used to map `[^N]` citation indexes to the
// `sources` array without trapping when the AI emits a citation that
// doesn't have a matching entry.
private extension Array {
    subscript(safeIndex index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

// MARK: - Source Row & Detail

private struct SourceRow: View {
    let source: SearchSource
    /// 1-based citation index — matches the `[^N]` chips in the
    /// answer body so the user can connect "[1]" inline to "1" in
    /// this list at a glance.
    let index: Int
    /// Optional page reference harvested from the matching footnote
    /// definition (`[^1]: foo.pdf, Page 3` → `Page 3`). When present
    /// it's shown as the lead subtitle line so the citation has real
    /// signal instead of a generic file-type label.
    let pageHint: String?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: Spacing.md) {
                ZStack(alignment: .topLeading) {
                    FileTypeIcon(type: source.fileType, size: 38)

                    // Citation badge tucks into the icon's top-left
                    // corner, mirroring how the inline `[1]` chip
                    // appears next to its bullet point above. The
                    // visual rhyme is what makes the connection
                    // obvious without a legend.
                    Text("\(index)")
                        .font(.system(size: 10, weight: .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .frame(minWidth: 16, minHeight: 16)
                        .padding(.horizontal, 3)
                        .background(Circle().fill(Color.mcAccent))
                        .overlay(Circle().stroke(Color.mcSurface, lineWidth: 1.5))
                        .offset(x: -6, y: -6)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(source.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .lineLimit(1)

                    Text(subtitleText)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.mcTextSecondary)
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.mcTextSecondary.opacity(0.7))
            }
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, Spacing.md)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous)
                    .stroke(Color.mcDivider.opacity(0.7), lineWidth: 0.5)
            )
            .cardShadowLight()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Source \(index), \(source.title)\(pageHint.map { ", \($0)" } ?? "")")
    }

    /// Prefer the page hint when we have one — it's the most useful
    /// piece of context the citation can carry. Fall back to the
    /// existing source subtitle (categories or file extension)
    /// otherwise so the row never reads as empty.
    private var subtitleText: String {
        if let pageHint, !pageHint.isEmpty {
            return pageHint
        }
        return source.subtitle
    }
}

private struct SourceDetailSheet: View {
    let source: SearchSource
    @Environment(\.dismiss) private var dismiss

    @State private var isLoadingDetail = false
    @State private var loadError: String?
    @State private var resolvedDocument: Document?
    /// Drives the full-screen preview surface. Source rows synthesize
    /// a slim `Document` from their projection — the preview only needs
    /// id + content type + filename, all of which are present.
    @State private var showFileViewer = false

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                HStack(spacing: Spacing.base) {
                    FileTypeIcon(type: source.fileType, size: 52)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(source.title)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(Color.mcTextPrimary)
                            .lineLimit(2)

                        Text(metadataLine)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.mcAccent)
                            .lineLimit(2)
                    }
                }

                if !source.categoryNames.isEmpty {
                    VStack(alignment: .leading, spacing: Spacing.sm) {
                        Text("Categories")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.mcTextSecondary)
                            .textCase(.uppercase)
                            .kerning(0.6)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: Spacing.sm) {
                                ForEach(source.categoryNames, id: \.self) { name in
                                    Text(name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color.mcAccent)
                                        .padding(.horizontal, Spacing.md)
                                        .padding(.vertical, 6)
                                        .background(Color.mcAccent.opacity(0.1))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }

                if let loadError {
                    Text(loadError)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcDestructive)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                        .background(Color.mcDestructive.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
                }

                Spacer()

                // Two-tier action: the "View File" primary opens the
                // actual document in the in-app preview (PDFKit /
                // image / QuickLook); the smaller "Open Details" link
                // pushes the metadata view for users who want context
                // (categories, upload date, etc.) without committing
                // to a download.
                Button {
                    HapticManager.shared.light()
                    showFileViewer = true
                } label: {
                    HStack {
                        Image(systemName: "doc.text.magnifyingglass")
                        Text("View File")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Spacing.base)
                    .background(Color.mcAccent)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
                }
                .buttonStyle(.plain)
                .pressAnimation()

                Button(action: openDetail) {
                    HStack(spacing: 6) {
                        if isLoadingDetail {
                            ProgressView()
                                .tint(Color.mcAccent)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "info.circle")
                                .font(.system(size: 13, weight: .semibold))
                        }
                        Text(isLoadingDetail ? "Loading…" : "Open Details")
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(Color.mcAccent)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                }
                .buttonStyle(.plain)
                .disabled(isLoadingDetail)
            }
            .padding(Spacing.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.mcSurface)
            .navigationDestination(item: $resolvedDocument) { doc in
                SearchDetailView(document: doc)
            }
            .fullScreenCover(isPresented: $showFileViewer) {
                DocumentPreviewView(document: source.asDocument)
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(Color.mcAccent)
                }
            }
        }
    }

    private var metadataLine: String {
        var parts: [String] = []
        if !source.fileExtension.isEmpty {
            parts.append(source.fileExtension.uppercased())
        }
        if let size = source.fileSize, size > 0 {
            parts.append(size.formattedFileSize())
        }
        if let date = source.uploadedAt {
            parts.append(date.relativeString())
        }
        return parts.joined(separator: " · ")
    }

    /// Pulls the full `DocumentMetadataDto` so the detail screen can
    /// show the canonical state (categories, latest title, etc.).
    /// Falls back to a doc constructed from the lighter `SearchSource`
    /// projection if the document fetch fails.
    private func openDetail() {
        HapticManager.shared.light()
        loadError = nil
        isLoadingDetail = true
        Task {
            do {
                let dto = try await DocumentService.shared.get(id: source.id)
                resolvedDocument = Document(from: dto)
            } catch {
                #if DEBUG
                print("[SearchSource] Couldn't fetch document — \(error.localizedDescription)")
                #endif
                loadError = (error as? APIError)?.errorDescription ?? error.localizedDescription
            }
            isLoadingDetail = false
        }
    }
}

// MARK: - Copy Text Button

private struct CopyTextButton: View {
    let text: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = text
            HapticManager.shared.success()
            withAnimation(.smooth(duration: 0.25)) {
                copied = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
                withAnimation(.smooth(duration: 0.25)) {
                    copied = false
                }
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(copied ? Color.mcPrimary : Color.mcTextSecondary)
                .frame(width: 30, height: 30)
                .background(
                    Circle()
                        .fill(copied ? Color.mcPrimary.opacity(0.12) : Color.mcBackground.opacity(0.7))
                )
                .overlay(
                    Circle()
                        .stroke(Color.mcDivider.opacity(0.6), lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? "Answer copied" : "Copy answer")
    }
}

// MARK: - Vote Button (thumbs up / thumbs down)

private struct VoteButton: View {
    enum Kind {
        case up, down

        var icon: String {
            self == .up ? "hand.thumbsup" : "hand.thumbsdown"
        }
        var iconFilled: String {
            self == .up ? "hand.thumbsup.fill" : "hand.thumbsdown.fill"
        }
        var tint: Color {
            self == .up ? Color.mcAccent : Color.mcDestructive
        }
        var accessibilityLabel: String {
            self == .up ? "Mark answer as helpful" : "Mark answer as unhelpful"
        }
    }

    let kind: Kind
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // Visual language mirrors `CopyTextButton` so the three actions
            // read as one cluster: 30pt circle, hairline border, tinted fill
            // when active.
            Image(systemName: isSelected ? kind.iconFilled : kind.icon)
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(isSelected ? kind.tint : Color.mcTextSecondary)
                .frame(width: 30, height: 30)
                .background(
                    Circle()
                        .fill(isSelected ? kind.tint.opacity(0.12) : Color.mcBackground.opacity(0.7))
                )
                .overlay(
                    Circle()
                        .stroke(
                            isSelected ? kind.tint.opacity(0.45) : Color.mcDivider.opacity(0.6),
                            lineWidth: 0.5
                        )
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(kind.accessibilityLabel)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - SelectableText
//
// Bridges SwiftUI to a non-editable `UITextView` so the user gets the
// full system text-selection behavior — drag handles ("grippers"),
// partial-substring selection, and the standard Copy / Look Up / Share
// menu. SwiftUI's native `Text(...).textSelection(.enabled)` only
// surfaces a whole-string Copy / Share callout on iOS, which is what
// users had been seeing on the answer view.
//
// The tricky part is sizing. `UITextView` reports an intrinsic content
// size that depends on its current `bounds.width`, which is a chicken-
// and-egg problem when SwiftUI hasn't placed the view yet. We solve it
// by implementing `sizeThatFits(_:uiView:context:)` (iOS 16+, deployment
// target is 26) and asking the text view to size itself against
// whatever width SwiftUI proposes.
//
// Critical guard: if SwiftUI hands us a nil / infinite / nonsense
// width — which is what caused the previous "answer runs off-screen on
// a single line" regression — we return `nil` and fall back to the
// view's own intrinsic sizing rather than trying to fit the entire
// string on one line.
private struct SelectableText: UIViewRepresentable {
    let string: String
    var font: UIFont = .systemFont(ofSize: 16)
    /// Asset-catalog name (e.g. `"mcTextPrimary"`). Resolved via
    /// `UIColor(named:)` so the color stays adaptive across light/dark
    /// without us having to recreate the view on a trait change.
    var textColorAssetName: String = "mcTextPrimary"
    var lineSpacing: CGFloat = 5

    func makeUIView(context: Context) -> UITextView {
        let textView = UITextView()
        textView.isEditable = false
        textView.isSelectable = true
        // Disable the text view's own scrolling — we want it to grow
        // to fit content height and let the parent ScrollView in
        // SearchView handle scrolling.
        textView.isScrollEnabled = false
        textView.backgroundColor = .clear
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
        textView.dataDetectorTypes = []
        // Without these the SwiftUI layout system is willing to squish
        // the view vertically and clip the text. Pinning compression
        // resistance + hugging both to `.required` commits the view to
        // exactly the height we report from `sizeThatFits`.
        textView.setContentCompressionResistancePriority(.required, for: .vertical)
        textView.setContentHuggingPriority(.required, for: .vertical)
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = lineSpacing

        let textColor = UIColor(named: textColorAssetName) ?? .label
        let attributed = NSAttributedString(
            string: string,
            attributes: [
                .font: font,
                .foregroundColor: textColor,
                .paragraphStyle: paragraph
            ]
        )

        // Diff before assigning to avoid pointlessly tearing down the
        // current selection if SwiftUI re-runs `updateUIView` for
        // unrelated state changes.
        if textView.attributedText != attributed {
            textView.attributedText = attributed
            textView.invalidateIntrinsicContentSize()
        }
    }

    @available(iOS 16.0, *)
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        // Resolve the width SwiftUI is proposing. If it's nil, infinite,
        // or absurdly large, return nil so SwiftUI uses our intrinsic
        // size instead of asking us to lay the string out on one
        // infinite line. This is the guard that prevents the prior
        // "text overflows off-screen" regression.
        guard let proposedWidth = proposal.width,
              proposedWidth.isFinite,
              proposedWidth > 0,
              proposedWidth < CGFloat.greatestFiniteMagnitude / 2
        else {
            return nil
        }

        let fittingSize = uiView.sizeThatFits(
            CGSize(width: proposedWidth, height: .greatestFiniteMagnitude)
        )
        return CGSize(
            width: proposedWidth,
            height: ceil(fittingSize.height)
        )
    }
}

// MARK: - Loading Answer Card

private struct LoadingAnswerCard: View {
    @State private var animating = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.base) {
            HStack(spacing: Spacing.sm) {
                MCIconBadge(size: 38)

                Text("Thinking...")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.mcAccent)
            }

            VStack(alignment: .leading, spacing: Spacing.md) {
                SkeletonBlock(width: nil, height: 14)
                SkeletonBlock(width: nil, height: 14)
                SkeletonBlock(width: 200, height: 14)
            }

            HStack(spacing: 7) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(Color.mcAccent.opacity(0.5))
                        .frame(width: 8, height: 8)
                        .scaleEffect(animating ? 1.0 : 0.5)
                        .opacity(animating ? 1.0 : 0.3)
                        .animation(
                            .easeInOut(duration: 0.6)
                                .repeatForever()
                                .delay(Double(index) * 0.2),
                            value: animating
                        )
                }
            }
            .padding(.top, Spacing.xs)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { animating = true }
        .accessibilityLabel("Loading answer")
    }
}

// MARK: - ExpandableText
//
// Renders `text` clamped to `collapsedLineLimit` lines with a "Show more"
// toggle that only appears when the text actually overflows. Truncation is
// detected by rendering a hidden pair (clamped vs unconstrained) of the same
// text in the same width and comparing their measured heights, which is
// reliable across Dynamic Type sizes and locales.
private struct ExpandableText: View {
    let text: String
    let collapsedLineLimit: Int
    let font: Font
    let lineSpacing: CGFloat

    @State private var isExpanded = false
    @State private var clampedHeight: CGFloat = 0
    @State private var fullHeight: CGFloat = 0

    private var isTruncated: Bool {
        clampedHeight > 0 && fullHeight > clampedHeight + 0.5
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(text)
                .font(font)
                .foregroundStyle(Color.mcTextPrimary)
                .lineSpacing(lineSpacing)
                .lineLimit(isExpanded ? nil : collapsedLineLimit)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(truncationProbe)
                .animation(.smooth(duration: 0.22), value: isExpanded)
                .textSelection(.enabled)

            if isTruncated {
                Button {
                    withAnimation(.smooth(duration: 0.25)) { isExpanded.toggle() }
                    HapticManager.shared.selection()
                } label: {
                    HStack(spacing: 4) {
                        Text(isExpanded ? "Show less" : "Show more")
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.mcAccent)
                    .padding(.top, 2)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "Show less" : "Show full question")
                .transition(.opacity)
            }
        }
        .onChange(of: text) { _, _ in
            isExpanded = false
        }
    }

    private var truncationProbe: some View {
        ZStack(alignment: .topLeading) {
            Text(text)
                .font(font)
                .lineSpacing(lineSpacing)
                .lineLimit(collapsedLineLimit)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: ClampedHeightKey.self,
                            value: proxy.size.height
                        )
                    }
                )

            Text(text)
                .font(font)
                .lineSpacing(lineSpacing)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: FullHeightKey.self,
                            value: proxy.size.height
                        )
                    }
                )
        }
        .hidden()
        .onPreferenceChange(ClampedHeightKey.self) { clampedHeight = $0 }
        .onPreferenceChange(FullHeightKey.self) { fullHeight = $0 }
    }
}

private struct ClampedHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct FullHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

#Preview {
    SearchView()
        .environmentObject(AppState())
}

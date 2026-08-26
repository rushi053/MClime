import SwiftUI
import Combine

// MARK: - SearchAction

enum SearchAction: String, CaseIterable, Identifiable {
    case summarize
    case analyze
    case compare
    case review
    case extract
    case translate

    var id: String { rawValue }

    var label: String {
        switch self {
        case .summarize: return "Summarize"
        case .analyze: return "Analyze"
        case .compare: return "Compare"
        case .review: return "Review"
        case .extract: return "Extract"
        case .translate: return "Translate"
        }
    }

    var icon: String {
        switch self {
        case .summarize: return "text.alignleft"
        case .analyze: return "chart.bar.xaxis"
        case .compare: return "arrow.left.arrow.right"
        case .review: return "checkmark.seal"
        case .extract: return "scissors"
        case .translate: return "globe"
        }
    }

    var placeholder: String {
        switch self {
        case .summarize: return "What should I summarize?"
        case .analyze: return "What should I analyze?"
        case .compare: return "What should I compare?"
        case .review: return "What should I review?"
        case .extract: return "What should I extract?"
        case .translate: return "What should I translate?"
        }
    }
}

// MARK: - SearchViewModel
//
// Owns the full search lifecycle: question submission, animated
// idle ↔ Q&A transitions, real `POST /api/search` call, vote
// feedback, and the locally-persisted recents list.

@MainActor
final class SearchViewModel: ObservableObject {
    // MARK: - Input
    @Published var inputText: String = ""
    @Published var selectedAction: SearchAction?

    // MARK: - Current Q&A state
    @Published var currentQuestion: String = ""
    @Published var currentAnswer: String = ""
    @Published var currentSearchId: String?
    @Published var refinedQuery: String?
    @Published var processingTimeMs: Int?
    @Published var totalDocuments: Int?
    @Published var relevantSources: [SearchSource] = []
    @Published var isLoading: Bool = false
    @Published var isError: Bool = false
    /// Inline error text rendered inside the answer card. Distinct
    /// from a transient toast — when search fails the answer area
    /// itself shows the message.
    @Published var errorMessage: String = ""
    @Published var vote: SearchVote = .none

    // MARK: - Animation phases
    /// Phase 1a: search bar + pills + suggestions fade out (or in)
    @Published var showInputChrome: Bool = true
    /// Phase 1b: logo shrinks/moves up (or grows/moves down)
    @Published var layoutCollapsed: Bool = false
    /// Phase 2: question text appears
    @Published var showQuestion: Bool = false
    /// Phase 3: answer card slides in
    @Published var showAnswerCard: Bool = false

    // MARK: - History
    @Published private(set) var recentSearches: [RecentSearch] = []

    // MARK: - Dependencies

    private let service: SearchService
    private let recents: RecentSearchStore

    // MARK: - Retry
    /// The last submitted question / replay id, kept so the "Try again"
    /// affordance in the error card can re-run the exact same request
    /// after a transient failure.
    private var lastQuestion: String?
    private var lastReplayId: String?

    init() {
        self.service = .shared
        self.recents = .shared
        self.recentSearches = self.recents.load()
    }

    /// Test/preview-friendly initializer.
    init(service: SearchService, recents: RecentSearchStore) {
        self.service = service
        self.recents = recents
        self.recentSearches = recents.load()
    }

    // MARK: - Action chip

    func toggleAction(_ action: SearchAction) {
        HapticManager.shared.selection()
        withAnimation(.smooth(duration: 0.28, extraBounce: 0.08)) {
            selectedAction = (selectedAction == action) ? nil : action
        }
    }

    func clearAction() {
        HapticManager.shared.light()
        withAnimation(.smooth(duration: 0.25)) {
            selectedAction = nil
        }
    }

    // MARK: - Submit

    func submitQuestion() {
        let raw = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, !isLoading else { return }

        let question: String
        if let action = selectedAction {
            question = "\(action.label): \(raw)"
        } else {
            question = raw
        }

        runSearch(question: question)
    }

    /// Replays a recent search by its server-assigned id. The full
    /// answer + sources come back from `GET /api/search/{id}`; we
    /// reuse the same animation pipeline as a fresh submit so the
    /// transition is consistent.
    func openRecent(_ recent: RecentSearch) {
        guard !isLoading else { return }
        currentQuestion = recent.question
        runSearch(question: recent.question, replayId: recent.id)
    }

    func removeRecent(_ recent: RecentSearch) {
        recentSearches = recents.remove(id: recent.id)
        HapticManager.shared.light()
    }

    /// Re-runs the most recent search. Wired to the "Try again" button
    /// that appears when a search fails — a single tap retries the same
    /// question, which recovers cleanly from transient backend/network
    /// hiccups without the user retyping anything.
    func retryLast() {
        guard !isLoading, let question = lastQuestion else { return }
        runSearch(question: question, replayId: lastReplayId)
    }

    func clearAllRecents() {
        recents.clear()
        recentSearches = []
        HapticManager.shared.medium()
    }

    /// Reverses `submitQuestion()` step-for-step so the trip back to
    /// the home layout mirrors the trip out.
    func startNewChat() {
        guard layoutCollapsed else { return }
        HapticManager.shared.light()

        withAnimation(.smooth(duration: 0.3)) {
            showAnswerCard = false
            showQuestion = false
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            withAnimation(.easeInOut(duration: 0.55)) {
                self.layoutCollapsed = false
                self.selectedAction = nil
            }

            self.resetCurrent()
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) {
            withAnimation(.smooth(duration: 0.45)) {
                self.showInputChrome = true
            }
        }
    }

    // MARK: - Feedback

    /// Toggles the vote and fires `POST /api/search/{id}/feedback`.
    /// Optimistic — the UI updates immediately; on failure we revert
    /// and surface the message inline.
    func submitVote(_ newVote: SearchVote) {
        guard let id = currentSearchId else { return }
        let previous = vote
        // Tapping the active vote a second time clears it.
        let resolved: SearchVote = (previous == newVote) ? .none : newVote

        withAnimation(.smooth(duration: 0.25)) { vote = resolved }
        HapticManager.shared.selection()

        // No body to send when clearing — the API only accepts
        // `1` / `-1` ratings, so we can't represent "revoked". For
        // now we only post a feedback event when there's a non-none
        // resolved vote; clearing is a UI-only operation.
        guard let rating = resolved.rating else { return }

        Task { [service] in
            do {
                try await service.submitFeedback(
                    searchLogId: id,
                    rating: rating,
                    comment: nil
                )
            } catch {
                #if DEBUG
                print("[SearchVM] Feedback failed — \(error.localizedDescription)")
                #endif
                // Roll back the vote silently — we don't want to
                // cover the answer with an error toast for a
                // background-priority action.
                if vote == resolved {
                    withAnimation(.smooth(duration: 0.25)) { vote = previous }
                }
                HapticManager.shared.error()
            }
        }
    }

    // MARK: - Internals

    /// Drives the animation cascade and the network call. When
    /// `replayId` is set, we hit `GET /api/search/{id}` instead of
    /// posting a new search so we don't double-charge the user's
    /// LLM budget for re-opening a recent.
    private func runSearch(question: String, replayId: String? = nil) {
        HapticManager.shared.light()

        lastQuestion = question
        lastReplayId = replayId

        currentQuestion = question
        inputText = ""
        currentAnswer = ""
        errorMessage = ""
        isError = false
        isLoading = true
        showQuestion = false
        showAnswerCard = false
        currentSearchId = nil
        refinedQuery = nil
        processingTimeMs = nil
        totalDocuments = nil
        relevantSources = []
        vote = .none

        // Four-stage cascade — fade chrome, collapse layout, reveal
        // question, reveal answer. Springs were removed across the
        // board because their slight overshoot reads as "stiff"
        // against the rest of the app.
        withAnimation(.smooth(duration: 0.3)) {
            showInputChrome = false
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            withAnimation(.easeInOut(duration: 0.55)) {
                self.layoutCollapsed = true
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) {
            withAnimation(.smooth(duration: 0.45)) {
                self.showQuestion = true
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.87) {
            withAnimation(.smooth(duration: 0.5)) {
                self.showAnswerCard = true
            }
        }

        Task { [service, recents] in
            do {
                let response = try await self.withOneRetry {
                    if let replayId {
                        return try await service.getSearch(id: replayId)
                    } else {
                        return try await service.ask(question: question)
                    }
                }
                applyResponse(response, isReplay: replayId != nil)

                // Persist (or bubble up) on a fresh ask only — replays
                // already exist in the recents list and should keep
                // their original timestamp.
                if replayId == nil {
                    let entry = RecentSearch(
                        id: response.id,
                        question: response.query,
                        createdAt: response.createdAt ?? Date()
                    )
                    recentSearches = recents.add(entry)
                }
                HapticManager.shared.success()
            } catch is CancellationError {
                // The view tore down during the call — silently bail.
            } catch {
                applyError(error)
                HapticManager.shared.error()
            }
        }
    }

    private func applyResponse(_ response: SearchResponseDto, isReplay: Bool) {
        withAnimation(.smooth(duration: 0.4)) {
            currentQuestion = response.query
            currentAnswer = response.answerText
            currentSearchId = response.id
            refinedQuery = response.refinedQuery?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .nilIfEmptyVM
            processingTimeMs = response.processingTimeMs
            totalDocuments = response.totalDocuments
            relevantSources = (response.relevantDocuments ?? [])
                .map(SearchSource.init(from:))
            isLoading = false
            isError = false
            errorMessage = ""
        }
    }

    /// Runs a search operation, retrying it once after a short pause if
    /// the first attempt fails with a transient error (cold-start
    /// timeout, dropped connection, or a 5xx from the server). A single
    /// automatic retry turns the majority of flaky first-calls into a
    /// successful answer instead of a user-visible error.
    private func withOneRetry(
        _ operation: () async throws -> SearchResponseDto
    ) async throws -> SearchResponseDto {
        do {
            return try await operation()
        } catch {
            if isCancellationError(error) { throw error }
            guard Self.isRetryable(error) else { throw error }
            #if DEBUG
            print("[SearchVM] transient failure — retrying once: \(error.localizedDescription)")
            #endif
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            return try await operation()
        }
    }

    /// Whether an error is worth an automatic retry. Timeouts, dropped
    /// connections, and server 5xx responses are transient; auth,
    /// validation (4xx), and decoding errors are not.
    private static func isRetryable(_ error: Error) -> Bool {
        if let api = error as? APIError {
            switch api {
            case .transport(let urlError):
                switch urlError.code {
                case .timedOut, .networkConnectionLost, .cannotConnectToHost,
                     .cannotFindHost, .dnsLookupFailed:
                    return true
                default:
                    return false
                }
            case .server(let status, _, _, _):
                return (500...599).contains(status)
            case .unexpectedStatus(let status):
                return (500...599).contains(status)
            default:
                return false
            }
        }
        if let urlError = error as? URLError {
            return urlError.code == .timedOut
                || urlError.code == .networkConnectionLost
        }
        return false
    }

    private func applyError(_ error: Error) {
        // A debounced or replaced search throws cancellation — that's
        // expected churn, not a failure to show the user.
        if isCancellationError(error) {
            #if DEBUG
            print("[SearchVM] ask cancelled — swallowed.")
            #endif
            return
        }

        let message = Self.friendlyMessage(for: error)
        #if DEBUG
        // Pair this with the [API] log lines so a search failure can
        // be matched to its request/response cycle in the console.
        print("[SearchVM] ask failed — \(message)")
        #endif
        withAnimation(.smooth(duration: 0.35)) {
            currentAnswer = message
            errorMessage = message
            isError = true
            isLoading = false
        }
    }

    /// A short, human, actionable message for a failed search. Transient
    /// failures get a "try again" nudge (the error card also shows a
    /// button); the server's own message is trusted when it provides a
    /// meaningful one.
    private static func friendlyMessage(for error: Error) -> String {
        guard let api = error as? APIError else {
            return "Something went wrong generating your answer. Please try again."
        }
        switch api {
        case .transport(let urlError):
            switch urlError.code {
            case .timedOut:
                return "That took longer than expected. Please try again."
            case .notConnectedToInternet, .networkConnectionLost:
                return "You appear to be offline. Check your connection and try again."
            default:
                return "We couldn't reach the service. Please try again."
            }
        case .server(let status, let serverMessage, _, _):
            let trimmed = serverMessage.trimmingCharacters(in: .whitespacesAndNewlines)
            if (500...599).contains(status) {
                return "The AI service is busy right now. Please try again in a moment."
            }
            if !trimmed.isEmpty,
               trimmed.lowercased() != "bad request",
               trimmed.lowercased() != "internal server error" {
                return trimmed
            }
            return "We couldn't generate an answer for that. Please try again."
        case .unexpectedStatus(let status) where (500...599).contains(status):
            return "The AI service is busy right now. Please try again in a moment."
        case .unauthorized:
            return "Your session expired. Please sign in again."
        default:
            return api.errorDescription ?? "Something went wrong. Please try again."
        }
    }

    private func resetCurrent() {
        currentQuestion = ""
        currentAnswer = ""
        currentSearchId = nil
        refinedQuery = nil
        processingTimeMs = nil
        totalDocuments = nil
        relevantSources = []
        isError = false
        isLoading = false
        errorMessage = ""
        inputText = ""
        vote = .none
    }
}

// MARK: - Helpers

private extension String {
    var nilIfEmptyVM: String? {
        isEmpty ? nil : self
    }
}

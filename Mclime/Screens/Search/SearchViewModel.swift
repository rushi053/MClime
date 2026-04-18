import SwiftUI
import Combine

// MARK: - SearchViewModel

@MainActor
final class SearchViewModel: ObservableObject {
    @Published var inputText: String = ""
    @Published var currentQuestion: String = ""
    @Published var currentAnswer: String = ""
    @Published var isLoading: Bool = false
    @Published var isError: Bool = false

    /// Phase 1: logo + bar glide up
    @Published var layoutCollapsed: Bool = false
    /// Phase 2: question text appears
    @Published var showQuestion: Bool = false
    /// Phase 3: answer card slides in
    @Published var showAnswerCard: Bool = false

    private let api = APIService.shared

    func submitQuestion() {
        let question = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isLoading else { return }

        HapticManager.shared.light()

        currentQuestion = question
        inputText = ""
        isError = false
        currentAnswer = ""
        isLoading = true
        showQuestion = false
        showAnswerCard = false

        withAnimation(.easeInOut(duration: 0.7)) {
            layoutCollapsed = true
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
                self.showQuestion = true
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
                self.showAnswerCard = true
            }
        }

        Task {
            do {
                let answer = try await api.askQuestion(question)
                withAnimation(.spring(response: 0.45, dampingFraction: 0.82)) {
                    currentAnswer = answer
                    isLoading = false
                }
                HapticManager.shared.success()
            } catch {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                    currentAnswer = "Something went wrong. Please try again."
                    isError = true
                    isLoading = false
                }
                HapticManager.shared.error()
            }
        }
    }
}

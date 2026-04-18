import SwiftUI

// MARK: - SearchView
// Single unified layout — no view swapping.
// The logo, subtitle, search bar, suggestions, question, and answer
// all live in one ScrollView. Their visibility and position are
// driven by animated state booleans so the motion is continuous.

struct SearchView: View {
    @StateObject private var viewModel = SearchViewModel()
    @FocusState private var inputFocused: Bool

    private var collapsed: Bool { viewModel.layoutCollapsed }

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {

                        // Flexible top spacer — pushes content to center when idle,
                        // collapses to 0 when results are showing.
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

                        // MARK: Subtitle (idle only)
                        if !collapsed {
                            Text("What would you like to know?")
                                .font(.system(size: 17))
                                .foregroundStyle(Color.mcTextSecondary)
                                .multilineTextAlignment(.center)
                                .padding(.top, Spacing.sm)
                                .transition(.opacity.combined(with: .scale(scale: 0.95)))
                        }

                        // Spacer between logo area and search bar
                        Spacer()
                            .frame(height: collapsed ? 0 : Spacing.xxxl)

                        // MARK: Search Bar
                        SearchInputBar(
                            text: $viewModel.inputText,
                            isFocused: $inputFocused,
                            isLoading: viewModel.isLoading,
                            onSubmit: { viewModel.submitQuestion() }
                        )
                        .padding(.horizontal, Spacing.lg)
                        .padding(.bottom, collapsed ? Spacing.xxl : 0)

                        // MARK: Suggestions (idle only)
                        if !collapsed {
                            suggestedQuestions
                                .padding(.top, Spacing.xxl)
                                .transition(.opacity.combined(with: .offset(y: 12)))
                        }

                        // MARK: Question Header (phase 2)
                        if viewModel.showQuestion {
                            questionHeader
                                .padding(.horizontal, Spacing.lg)
                                .padding(.bottom, Spacing.lg)
                                .transition(.opacity.combined(with: .offset(y: 18)))
                                .id("questionAnchor")
                        }

                        // MARK: Answer Card (phase 3)
                        if viewModel.showAnswerCard {
                            answerSection
                                .padding(.horizontal, Spacing.lg)
                                .transition(
                                    .opacity
                                        .combined(with: .offset(y: 24))
                                        .combined(with: .scale(scale: 0.97, anchor: .top))
                                )
                        }

                        // Bottom space so content doesn't sit behind tab bar
                        if !collapsed {
                            Spacer()
                                .frame(height: UIScreen.main.bounds.height * 0.18)
                        } else {
                            Spacer().frame(height: 120)
                        }
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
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
                isError: viewModel.isError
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

    private var questionHeader: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            Text("YOUR QUESTION")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.mcTextSecondary)
                .kerning(0.8)

            Text(viewModel.currentQuestion)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.mcTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Suggested Questions

    private var suggestedQuestions: some View {
        VStack(spacing: Spacing.md) {
            ForEach(suggestions, id: \.self) { suggestion in
                Button {
                    viewModel.inputText = suggestion
                    viewModel.submitQuestion()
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

// MARK: - SearchInputBar

private struct SearchInputBar: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let isLoading: Bool
    let onSubmit: () -> Void

    private var canSubmit: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isLoading
    }

    var body: some View {
        HStack(alignment: .center, spacing: Spacing.md) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)

            TextField("Ask a question...", text: $text, axis: .vertical)
                .font(.system(size: 16))
                .foregroundStyle(Color.mcTextPrimary)
                .tint(Color.mcAccent)
                .lineLimit(1...4)
                .focused(isFocused)
                .submitLabel(.send)
                .onSubmit {
                    if canSubmit { onSubmit() }
                }
                .toolbar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button {
                            isFocused.wrappedValue = false
                        } label: {
                            Image(systemName: "keyboard.chevron.compact.down")
                                .font(.system(size: 18, weight: .medium))
                                .foregroundStyle(Color.mcAccent)
                                .frame(width: 44, height: 36)
                        }
                        .accessibilityLabel("Dismiss keyboard")
                    }
                }
                .accessibilityHint("Type your question and tap Send")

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
        .padding(.leading, Spacing.lg)
        .padding(.trailing, Spacing.md)
        .padding(.vertical, Spacing.md)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .cardShadow()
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

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.base) {
            HStack(spacing: Spacing.sm) {
                MCIconBadge(size: 38, isError: isError)

                Text(isError ? "Error" : "Answer")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isError ? Color.mcDestructive : Color.mcAccent)
            }

            Text(answer)
                .font(.system(size: 16))
                .foregroundStyle(isError ? Color.mcDestructive : Color.mcTextPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(5)
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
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
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
        .onAppear { animating = true }
        .accessibilityLabel("Loading answer")
    }
}

#Preview {
    SearchView()
        .environmentObject(AppState())
}

import SwiftUI

// MARK: - PrivacyPolicyView

struct PrivacyPolicyView: View {
    var body: some View {
        PlaceholderWebView(title: "Privacy Policy", icon: "lock.shield")
    }
}

// MARK: - TermsView

struct TermsView: View {
    var body: some View {
        PlaceholderWebView(title: "Terms of Service", icon: "doc.text")
    }
}

// MARK: - FeedbackView

struct FeedbackView: View {
    @State private var feedbackText: String = ""
    @State private var submitted = false
    @FocusState private var editorFocused: Bool

    var body: some View {
        Group {
            if submitted {
                ZStack {
                    Color.mcBackground.ignoresSafeArea()

                    VStack(spacing: Spacing.xl) {
                        Spacer()

                        ZStack {
                            Circle()
                                .fill(Color.mcSurface)
                                .frame(width: 88, height: 88)

                            Circle()
                                .strokeBorder(Color.mcPrimary.opacity(0.25), lineWidth: 1.5)
                                .frame(width: 88, height: 88)

                            Image(systemName: "checkmark")
                                .font(.system(size: 34, weight: .medium))
                                .foregroundStyle(Color.mcPrimary)
                        }
                        .cardShadowLight()

                        Text("Thanks for your feedback!")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(Color.mcTextPrimary)

                        Text("We'll review it and get back to you soon.")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.mcTextSecondary)
                            .multilineTextAlignment(.center)

                        Spacer()
                        Spacer()
                    }
                    .padding(.horizontal, Spacing.xxl)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Spacing.xl) {
                        Text("Share your thoughts, report bugs, or suggest features.")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.mcTextSecondary)

                        TextEditor(text: $feedbackText)
                            .font(.system(size: 16))
                            .foregroundStyle(Color.mcTextPrimary)
                            .tint(Color.mcAccent)
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 200)
                            .padding(Spacing.lg)
                            .background(Color.mcSurface)
                            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
                            .cardShadow()
                            .focused($editorFocused)
                            .toolbar {
                                ToolbarItemGroup(placement: .keyboard) {
                                    Spacer()
                                    Button {
                                        editorFocused = false
                                    } label: {
                                        Image(systemName: "keyboard.chevron.compact.down")
                                            .font(.system(size: 18, weight: .medium))
                                            .foregroundStyle(Color.mcAccent)
                                            .frame(width: 44, height: 36)
                                    }
                                    .accessibilityLabel("Dismiss keyboard")
                                }
                            }
                            .accessibilityHint("Enter your feedback here")

                        MCPrimaryButton(title: "Send Feedback") {
                            guard !feedbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                            editorFocused = false
                            withAnimation { submitted = true }
                        }
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.top, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)
                }
                .background(Color.mcBackground.ignoresSafeArea())
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .navigationTitle("Feedback & Support")
        .navigationBarTitleDisplayMode(.large)
    }
}

// MARK: - PlaceholderWebView

private struct PlaceholderWebView: View {
    let title: String
    let icon: String

    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()
            VStack(spacing: Spacing.xl) {
                ZStack {
                    Circle()
                        .fill(Color.mcSurface)
                        .frame(width: 80, height: 80)

                    Image(systemName: icon)
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(Color.mcTextSecondary)
                }
                .cardShadowLight()

                Text("This page will load in the browser.")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(Spacing.xxl)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.large)
    }
}

// MARK: - AppVersionView

struct AppVersionView: View {
    var body: some View {
        ZStack {
            Color.mcBackground.ignoresSafeArea()
            VStack(spacing: Spacing.xl) {
                ZStack {
                    Circle()
                        .fill(Color.mcSurface)
                        .frame(width: 96, height: 96)

                    Circle()
                        .strokeBorder(Color.mcAccent.opacity(0.25), lineWidth: 1.5)
                        .frame(width: 96, height: 96)

                    Image("mcIcon")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 44, height: 44)
                        .foregroundStyle(Color.mcAccent)
                }
                .cardShadow()

                VStack(spacing: Spacing.sm) {
                    Text("M'Clime")
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)
                    Text("Version 1.0.0 (1)")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.mcTextSecondary)
                    Text("Built with SwiftUI")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.mcTextSecondary)
                }
            }
        }
        .navigationTitle("Version")
        .navigationBarTitleDisplayMode(.inline)
    }
}

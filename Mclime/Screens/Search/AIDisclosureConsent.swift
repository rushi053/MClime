import SwiftUI
import Combine

// MARK: - AI Data-Sharing Disclosure & Consent
//
// App Store Guidelines 5.1.1(i) / 5.1.2(i): before an app transmits a
// user's personal data to third-party services (cloud storage + a
// third-party AI model) it must, IN THE APP, (1) disclose what data is
// sent, (2) identify who it's sent to, and (3) obtain the user's
// explicit permission. This file provides all three via a short consent
// flow shown before the first AI-powered search, plus a persisted flag
// so we never send anything before the user agrees.
//
// Flow (matches product design):
//   intro  → "How M'Clime uses AI"  [Agree & continue] [Not now]  + "See what data is shared"
//   gate   → shown after "Not now": "AI processing is needed to continue"  [Review and enable] [Log out]
//   details→ "What data is shared": providers + protections + full policy, with [Agree and continue]
//
// The provider names here MUST match the Privacy Policy (§17) and the
// reply sent to App Review.

// MARK: - Config
enum AIDisclosureConfig {
    /// Third-party AI model provider that receives questions + relevant
    /// document text to generate answers.
    static let aiProvider = "OpenAI"
    /// Cloud infrastructure providers used for hosting/storage.
    static let cloudProviders = "Google Cloud and AWS"
}

// MARK: - Store
//
// UserDefaults-backed consent flag. `@MainActor` because it's read and
// mutated from SwiftUI views on the main actor only.
@MainActor
final class AIDisclosureStore: ObservableObject {
    static let shared = AIDisclosureStore()

    private let key = "ai_data_sharing_consent_v1"
    private let defaults: UserDefaults

    @Published private(set) var hasConsented: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.hasConsented = defaults.bool(forKey: key)
    }

    func grantConsent() {
        guard !hasConsented else { return }
        hasConsented = true
        defaults.set(true, forKey: key)
    }

    func revokeConsent() {
        hasConsented = false
        defaults.set(false, forKey: key)
    }
}

// MARK: - Consent Flow

struct AIConsentFlow: View {
    /// Fired when the user explicitly agrees (from the intro sheet or
    /// the detail screen). Caller persists consent and runs the pending
    /// search.
    let onAgree: () -> Void
    /// Fired when the user chooses to log out rather than enable AI.
    let onLogout: () -> Void

    private enum Page { case intro, gate, details }

    @State private var page: Page = .intro
    /// Which page the detail screen should return to when the user taps
    /// the back chevron ("See what data is shared" comes from intro,
    /// "Review and enable" comes from the gate).
    @State private var detailsReturn: Page = .intro
    @State private var showPrivacyPolicy = false

    var body: some View {
        Group {
            switch page {
            case .intro:   intro
            case .gate:    gate
            case .details: details
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.mcBackground.ignoresSafeArea())
        .animation(.smooth(duration: 0.25), value: page)
        .sheet(isPresented: $showPrivacyPolicy) {
            NavigationStack {
                PrivacyPolicyView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("Done") { showPrivacyPolicy = false }
                                .foregroundStyle(Color.mcAccent)
                        }
                    }
            }
        }
    }

    // MARK: Intro ("How M'Clime uses AI")

    private var intro: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Spacing.xl)

            VStack(spacing: Spacing.xl) {
                heroBadge(icon: "checkmark.shield.fill")

                VStack(spacing: Spacing.md) {
                    Text("How M'Clime uses AI")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                    Text("M'Clime uses third-party services to run the app and answer your questions. Your documents are stored on \(AIDisclosureConfig.cloudProviders), and when you ask a question, your query and relevant document text are sent to \(AIDisclosureConfig.aiProvider) to generate an answer. \(AIDisclosureConfig.aiProvider) does not use this data to train its models.")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.mcTextSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Button {
                    HapticManager.shared.light()
                    detailsReturn = .intro
                    page = .details
                } label: {
                    Text("See what data is shared")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.mcAccent)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, Spacing.xl)

            Spacer(minLength: Spacing.xl)

            footerButtons(
                primaryTitle: "Agree and continue",
                primaryAction: onAgree,
                secondaryTitle: "Not now",
                secondaryAction: {
                    HapticManager.shared.light()
                    page = .gate
                }
            )
        }
    }

    // MARK: Gate ("AI processing is needed to continue")

    private var gate: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Spacing.xl)

            VStack(spacing: Spacing.xl) {
                heroBadge(icon: "lock.fill")

                VStack(spacing: Spacing.md) {
                    Text("AI processing is needed to continue")
                        .font(.system(size: 25, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .multilineTextAlignment(.center)
                        .accessibilityAddTraits(.isHeader)

                    Text("M'Clime searches and answers questions about your documents using AI. To do that, it needs your permission to send your questions and document text to \(AIDisclosureConfig.aiProvider). You can turn this on whenever you're ready.")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.mcTextSecondary)
                        .multilineTextAlignment(.center)
                        .lineSpacing(5)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Spacing.xl)

            Spacer(minLength: Spacing.xl)

            footerButtons(
                primaryTitle: "Review and enable",
                primaryAction: {
                    detailsReturn = .gate
                    page = .details
                },
                secondaryTitle: "Log out",
                secondaryAction: {
                    HapticManager.shared.light()
                    onLogout()
                }
            )
        }
    }

    // MARK: Details ("What data is shared")

    private var details: some View {
        VStack(spacing: 0) {
            // Custom header with a back chevron (matches the design).
            HStack(spacing: Spacing.md) {
                Button {
                    HapticManager.shared.light()
                    page = detailsReturn
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                        .frame(width: 36, height: 36)
                        .background(Color.mcSurface, in: Circle())
                        .overlay(Circle().stroke(Color.mcDivider.opacity(0.5), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")

                Text("What data is shared")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color.mcTextPrimary)

                Spacer()
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.md)
            .padding(.bottom, Spacing.lg)

            ScrollView {
                VStack(alignment: .leading, spacing: Spacing.xxl) {
                    section(title: "WHAT WE SEND") {
                        Text("Your account details, uploaded documents, the text extracted from them, your questions, and the answers generated for you.")
                            .font(.system(size: 16))
                            .foregroundStyle(Color.mcTextPrimary)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    section(title: "WHO RECEIVES IT") {
                        VStack(spacing: Spacing.md) {
                            recipientCard(
                                icon: "cloud.fill",
                                name: "Google Cloud & AWS",
                                detail: "Store and secure your documents. Hosting only — not used to read or analyse your data."
                            )
                            recipientCard(
                                icon: "sparkles",
                                name: AIDisclosureConfig.aiProvider,
                                detail: "Receives your question and relevant document text to generate an answer."
                            )
                        }
                    }

                    section(title: "YOUR PROTECTIONS") {
                        VStack(alignment: .leading, spacing: Spacing.md) {
                            protectionRow("Not used to train AI models")
                            protectionRow("Never sold or used for advertising")
                            protectionRow("Retained by \(AIDisclosureConfig.aiProvider) up to 30 days for abuse monitoring, then deleted")
                        }
                    }

                    Button {
                        HapticManager.shared.light()
                        showPrivacyPolicy = true
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            Text("Read the full Privacy Policy")
                                .font(.system(size: 15, weight: .semibold))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 12, weight: .bold))
                        }
                        .foregroundStyle(Color.mcAccent)
                        .frame(maxWidth: .infinity, alignment: .center)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, Spacing.xs)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.xl)
            }

            MCPrimaryButton(title: "Agree and continue", action: onAgree)
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.lg)
                .background(
                    Color.mcBackground
                        .shadow(color: .black.opacity(0.04), radius: 8, y: -4)
                        .ignoresSafeArea()
                )
        }
    }

    // MARK: Building blocks

    /// Shared bottom action stack used by the intro and gate pages: a
    /// filled primary button over a quiet text button.
    private func footerButtons(
        primaryTitle: String,
        primaryAction: @escaping () -> Void,
        secondaryTitle: String,
        secondaryAction: @escaping () -> Void
    ) -> some View {
        VStack(spacing: Spacing.xs) {
            MCPrimaryButton(title: primaryTitle, action: primaryAction)
            Button(secondaryTitle, action: secondaryAction)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.mcTextSecondary)
                .padding(.vertical, Spacing.md)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.lg)
    }

    private func heroBadge(icon: String) -> some View {
        ZStack {
            Circle()
                .fill(Color.mcAccent.opacity(0.10))
                .frame(width: 96, height: 96)

            Image(systemName: icon)
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
                .symbolRenderingMode(.hierarchical)
        }
        .accessibilityHidden(true)
    }

    private func section<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .kerning(0.8)
                .foregroundStyle(Color.mcTextSecondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func recipientCard(icon: String, name: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
                .frame(width: 40, height: 40)
                .background(Color.mcAccent.opacity(0.10), in: Circle())

            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.mcTextSecondary)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(Spacing.base)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(Color.mcDivider.opacity(0.5), lineWidth: 0.5)
        )
    }

    private func protectionRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: Spacing.md) {
            Image(systemName: "checkmark")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Color.mcPrimary)
                .frame(width: 28, height: 28)
                .background(Color.mcPrimary.opacity(0.12), in: Circle())

            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Color.mcTextPrimary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 28, alignment: .center)

            Spacer(minLength: 0)
        }
    }
}

#Preview("Intro") {
    Color.mcBackground
        .ignoresSafeArea()
        .sheet(isPresented: .constant(true)) {
            AIConsentFlow(onAgree: {}, onLogout: {})
                .presentationDetents([.large])
        }
}

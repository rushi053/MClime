import SwiftUI

// MARK: - TermsView / PrivacyPolicyView
//
// Both legal pages render their published text fully in-app (see
// `LegalDocumentView` + `LegalContent*`). Shipping the copy in-app
// means the pages always load — offline, and without depending on a
// hosted URL that could 404 during App Review.

struct TermsView: View {
    var body: some View {
        LegalDocumentView(document: .termsOfService)
    }
}

// MARK: - PrivacyPolicyView

struct PrivacyPolicyView: View {
    var body: some View {
        LegalDocumentView(document: .privacyPolicy)
    }
}

// MARK: - FeedbackView

struct FeedbackView: View {
    @EnvironmentObject private var appState: AppState

    @State private var category: FeedbackCategory = .bug
    @State private var message: String = ""
    @State private var includeContact: Bool = true
    @State private var contactEmail: String = ""
    @State private var isSubmitting = false
    @State private var submitted = false
    @State private var submittedSummary: SubmittedFeedback?
    @State private var errorMessage: String?

    @FocusState fileprivate var focusedField: Field?

    fileprivate enum Field: Hashable { case message, email }

    private let messageLimit = 1000

    private var canSubmit: Bool {
        !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        message.count <= messageLimit &&
        (!includeContact || isValidEmail(contactEmail))
    }

    var body: some View {
        DetailScreen("Feedback & Support") {
            Group {
                if submitted, let summary = submittedSummary {
                    FeedbackSuccessContent(summary: summary) {
                        resetForm()
                    }
                } else {
                    formContent
                }
            }
        }
        .onAppear {
            if contactEmail.isEmpty { contactEmail = appState.currentUser.email }
        }
    }

    // MARK: Form

    private var formContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.md) {
                FeedbackCategoryRow(selection: $category)

                MessageEditor(
                    text: $message,
                    placeholder: category.placeholder,
                    limit: messageLimit,
                    focus: $focusedField,
                    field: .message
                )

                ContactRow(
                    includeContact: $includeContact,
                    email: $contactEmail,
                    focus: $focusedField,
                    field: .email,
                    isValid: isValidEmail(contactEmail)
                )

                if let errorMessage {
                    Text(errorMessage)
                        .font(.system(size: 13))
                        .foregroundStyle(Color.mcDestructive)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, Spacing.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.mcDestructive.opacity(0.08))
                        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous))
                }

                submitButton
                    .padding(.top, Spacing.xs)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, 120)
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button {
                    focusedField = nil
                } label: {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Color.mcAccent)
                        .frame(width: 44, height: 36)
                }
                .accessibilityLabel("Dismiss keyboard")
            }
        }
    }

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            HStack(spacing: Spacing.sm) {
                if isSubmitting {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                } else {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(isSubmitting ? "Sending…" : "Send Feedback")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .fill(canSubmit ? Color.mcAccent : Color.mcAccent.opacity(0.35))
            )
        }
        .disabled(!canSubmit || isSubmitting)
        .pressAnimation()
        .accessibilityLabel("Send Feedback")
    }

    // MARK: Actions

    private func submit() {
        guard canSubmit, !isSubmitting else { return }
        focusedField = nil
        HapticManager.shared.medium()
        isSubmitting = true
        errorMessage = nil

        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let chosenCategory = category
        let includeEmail = includeContact
        let email = contactEmail

        Task {
            do {
                let response = try await ContactUsService.shared.submit(
                    category: chosenCategory.contactUsCategory,
                    subject: chosenCategory.label,
                    message: composedMessage(
                        body: trimmed,
                        includeContact: includeEmail,
                        email: email
                    )
                )
                let summary = SubmittedFeedback(
                    category: chosenCategory,
                    message: trimmed,
                    contactEmail: includeEmail ? email : nil,
                    requestId: response.requestId
                )
                submittedSummary = summary
                isSubmitting = false
                HapticManager.shared.success()
                withAnimation(.smooth(duration: 0.35)) { submitted = true }
            } catch {
                #if DEBUG
                print("[Feedback] submit failed — \(error.localizedDescription)")
                #endif
                errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
                isSubmitting = false
                HapticManager.shared.error()
            }
        }
    }

    /// Server only sees `subject` + `message`. We append the user's
    /// chosen reply-to email at the bottom of the message body when
    /// they opted in, so support has a clear "follow up here" line.
    private func composedMessage(body: String, includeContact: Bool, email: String) -> String {
        guard includeContact else { return body }
        let trimmedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedEmail.isEmpty else { return body }
        return "\(body)\n\n— Reply to: \(trimmedEmail)"
    }

    private func resetForm() {
        category = .bug
        message = ""
        includeContact = true
        contactEmail = appState.currentUser.email
        submittedSummary = nil
        errorMessage = nil
        withAnimation(.smooth(duration: 0.35)) { submitted = false }
    }

    private func isValidEmail(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let pattern = "^[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}$"
        return trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }
}

// MARK: - Feedback Models

enum FeedbackCategory: String, CaseIterable, Identifiable {
    case bug, feature, praise, question

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bug: return "Bug"
        case .feature: return "Feature"
        case .praise: return "Praise"
        case .question: return "Question"
        }
    }

    var icon: String {
        switch self {
        case .bug: return "ladybug.fill"
        case .feature: return "lightbulb.max.fill"
        case .praise: return "heart.fill"
        case .question: return "questionmark.bubble.fill"
        }
    }

    var tint: Color {
        switch self {
        case .bug: return Color.mcDestructive
        case .feature: return Color.mcAccent
        case .praise: return Color.mcPrimary
        case .question: return Color.mcAccent
        }
    }

    var placeholder: String {
        switch self {
        case .bug: return "What went wrong? Steps to reproduce help."
        case .feature: return "What would you love to see?"
        case .praise: return "Tell us what you love."
        case .question: return "What's on your mind?"
        }
    }
}

struct SubmittedFeedback {
    let category: FeedbackCategory
    let message: String
    let contactEmail: String?
    /// Server-assigned `MCL-XXXXX` ticket id from `POST /api/contact-us`.
    let requestId: String?
}

extension FeedbackCategory {
    /// Maps our 4-way client category to the 2-way API enum:
    /// praise / feature / question are all "feedback" upstream;
    /// bug becomes "inquiry" (closer to "I need help with this").
    var contactUsCategory: ContactUsCategory {
        switch self {
        case .bug: return .inquiry
        case .feature, .praise, .question: return .feedback
        }
    }
}

// MARK: - Category Pills (compact horizontal row)

private struct FeedbackCategoryRow: View {
    @Binding var selection: FeedbackCategory

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Spacing.sm) {
                ForEach(FeedbackCategory.allCases) { category in
                    FeedbackCategoryPill(
                        category: category,
                        isSelected: selection == category
                    ) {
                        HapticManager.shared.selection()
                        withAnimation(.smooth(duration: 0.22, extraBounce: 0.08)) {
                            selection = category
                        }
                    }
                }
            }
            .padding(.vertical, 2)
        }
        .scrollClipDisabled()
    }
}

private struct FeedbackCategoryPill: View {
    let category: FeedbackCategory
    let isSelected: Bool
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: category.icon)
                    .font(.system(size: 12, weight: .semibold))
                Text(category.label)
                    .font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(isSelected ? .white : Color.mcTextSecondary)
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(isSelected ? category.tint : Color.mcSurface)
            )
            .overlay(
                Capsule()
                    .stroke(isSelected ? Color.clear : Color.mcDivider.opacity(0.6), lineWidth: 0.6)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(category.label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Message Editor (single combined input)

private struct MessageEditor: View {
    @Binding var text: String
    let placeholder: String
    let limit: Int
    var focus: FocusState<FeedbackView.Field?>.Binding
    let field: FeedbackView.Field

    private var isFocused: Bool { focus.wrappedValue == field }
    private var overLimit: Bool { text.count > limit }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 15))
                        .foregroundStyle(Color.mcTextSecondary.opacity(0.7))
                        .padding(.horizontal, Spacing.md + 4)
                        .padding(.top, Spacing.sm + 6)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $text)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.mcTextPrimary)
                    .tint(Color.mcAccent)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, Spacing.xs)
                    .focused(focus, equals: field)
            }
            .frame(minHeight: 130)

            HStack {
                Spacer()
                Text("\(text.count)/\(limit)")
                    .font(.system(size: 11, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(overLimit ? Color.mcDestructive : Color.mcTextSecondary.opacity(0.7))
            }
            .padding(.horizontal, Spacing.md)
            .padding(.bottom, Spacing.sm)
        }
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .fill(Color.mcSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(isFocused ? Color.mcAccent.opacity(0.5) : Color.mcDivider.opacity(0.6),
                        lineWidth: isFocused ? 1.0 : 0.6)
        )
        .animation(.easeInOut(duration: 0.18), value: isFocused)
        .onChange(of: text) { _, newValue in
            if newValue.count > limit {
                text = String(newValue.prefix(limit))
            }
        }
    }
}

// MARK: - Contact Row (compact toggle + inline email)

private struct ContactRow: View {
    @Binding var includeContact: Bool
    @Binding var email: String
    var focus: FocusState<FeedbackView.Field?>.Binding
    let field: FeedbackView.Field
    let isValid: Bool

    private var isFocused: Bool { focus.wrappedValue == field }

    var body: some View {
        VStack(spacing: 0) {
            Toggle(isOn: $includeContact) {
                HStack(spacing: Spacing.sm) {
                    Image(systemName: "envelope.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.mcAccent)
                    Text("Allow follow-up")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.mcTextPrimary)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: Color.mcAccent))
            .padding(.horizontal, Spacing.md)
            .padding(.vertical, 10)

            if includeContact {
                Divider()
                    .background(Color.mcDivider.opacity(0.6))

                HStack(spacing: Spacing.sm) {
                    TextField("you@email.com", text: $email)
                        .font(.system(size: 14))
                        .foregroundStyle(Color.mcTextPrimary)
                        .tint(Color.mcAccent)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .focused(focus, equals: field)

                    if !email.isEmpty {
                        Image(systemName: isValid ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(isValid ? Color.mcPrimary : Color.mcDestructive)
                            .transition(.opacity.combined(with: .scale))
                    }
                }
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 10)
                .animation(.easeInOut(duration: 0.18), value: isValid)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .fill(Color.mcSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(isFocused ? Color.mcAccent.opacity(0.5) : Color.mcDivider.opacity(0.6),
                        lineWidth: isFocused ? 1.0 : 0.6)
        )
        .animation(.easeInOut(duration: 0.22), value: includeContact)
    }
}

// MARK: - Success State (rendered inside the DetailScreen container)

private struct FeedbackSuccessContent: View {
    let summary: SubmittedFeedback
    let onSendAnother: () -> Void

    @State private var checkScale: CGFloat = 0.6
    @State private var checkOpacity: Double = 0

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xl) {
                ZStack {
                    Circle()
                        .fill(Color.mcPrimary.opacity(0.14))
                        .frame(width: 112, height: 112)
                    Circle()
                        .strokeBorder(Color.mcPrimary.opacity(0.35), lineWidth: 1.5)
                        .frame(width: 112, height: 112)
                    Image(systemName: "checkmark")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(Color.mcPrimary)
                        .scaleEffect(checkScale)
                        .opacity(checkOpacity)
                }
                .padding(.top, Spacing.lg)

                VStack(spacing: Spacing.sm) {
                    Text("Feedback sent")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(Color.mcTextPrimary)
                    Text("Thanks for helping shape M'Clime.")
                        .font(.system(size: 15))
                        .foregroundStyle(Color.mcTextSecondary)
                        .multilineTextAlignment(.center)
                    if let requestId = summary.requestId {
                        Text("Reference: \(requestId)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.mcAccent)
                            .padding(.top, 4)
                    }
                }

                summaryCard
                    .padding(.top, Spacing.sm)

                VStack(spacing: Spacing.md) {
                    MCPrimaryButton(title: "Send another", icon: "plus.circle.fill") {
                        onSendAnother()
                    }
                    if let email = summary.contactEmail {
                        Text("We'll reach out at \(email) if needed.")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.mcTextSecondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(.top, Spacing.sm)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, 120)
        }
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.55).delay(0.05)) {
                checkScale = 1.0
                checkOpacity = 1.0
            }
        }
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: summary.category.icon)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(summary.category.tint)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(summary.category.tint.opacity(0.15)))
                Text(summary.category.label.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.6)
                    .foregroundStyle(Color.mcTextSecondary)
                Spacer()
            }

            Text(summary.message)
                .font(.system(size: 14))
                .foregroundStyle(Color.mcTextPrimary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .lineLimit(6)
        }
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

// MARK: - AppVersionView

struct AppVersionView: View {
    var body: some View {
        DetailScreen("About") {
            VStack(spacing: Spacing.xl) {
                Spacer(minLength: Spacing.lg)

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
                    // Live values from the build's Info.plist — the
                    // marketing string + build number flow through
                    // `AppInfo` so a version bump in the project
                    // settings is reflected here automatically.
                    Text("Version \(AppInfo.fullVersion)")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.mcTextSecondary)
                    Text("Built with SwiftUI")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.mcTextSecondary)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 100)
        }
    }
}

import SwiftUI

// MARK: - Shared Auth Components
//
// All the small building blocks used across `AuthFlowView`, `SignInView`,
// and `SignUpView`. Kept in one file so the auth folder stays flat — the
// flow is small enough that splitting each component into its own file
// would add ceremony without payoff.

// MARK: - AuthFeatureFlags
//
// Third-party social login (Google) is temporarily DISABLED for App
// Store compliance. Guideline 4.8 requires that any app offering a
// third-party login (Google) must ALSO offer a privacy-focused
// equivalent — i.e. Sign in with Apple. Until Sign in with Apple is
// implemented (which needs a backend endpoint to exchange the Apple
// identity token for our own tokens), we ship with email/password only,
// which is a first-party service and not subject to 4.8.
//
// To re-enable: implement Sign in with Apple + backend support, add the
// Apple button next to Google below, then flip this flag to `true`. Both
// social buttons must appear together to stay compliant.
enum AuthFeatureFlags {
    static let socialLoginEnabled = false
}

// MARK: - AuthHeader
// Centered logo + heading + supporting line. Used at the top of the
// sign-in and sign-up screens to anchor the form below it.

struct AuthHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: Spacing.lg) {
            Image("mcLogo")
                .resizable()
                .scaledToFit()
                .frame(height: 32)
                .accessibilityLabel("M'Clime")

            VStack(spacing: Spacing.xs) {
                Text(title)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .multilineTextAlignment(.center)

                Text(subtitle)
                    .font(.system(size: 15))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - AuthTextField
// Form input with leading SF Symbol, optional trailing accessory (used
// for the password visibility toggle), and a focus-aware border that
// promotes the field to `mcAccent` when the user is typing into it.

struct AuthTextField<Trailing: View>: View {
    let icon: String
    let placeholder: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .default
    var textContentType: UITextContentType? = nil
    var autocapitalization: TextInputAutocapitalization = .never
    var submitLabel: SubmitLabel = .next
    var isSecure: Bool = false
    var onSubmit: () -> Void = {}
    @ViewBuilder var trailing: () -> Trailing

    @FocusState private var isFocused: Bool

    init(
        icon: String,
        placeholder: String,
        text: Binding<String>,
        keyboardType: UIKeyboardType = .default,
        textContentType: UITextContentType? = nil,
        autocapitalization: TextInputAutocapitalization = .never,
        submitLabel: SubmitLabel = .next,
        isSecure: Bool = false,
        onSubmit: @escaping () -> Void = {},
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.icon = icon
        self.placeholder = placeholder
        self._text = text
        self.keyboardType = keyboardType
        self.textContentType = textContentType
        self.autocapitalization = autocapitalization
        self.submitLabel = submitLabel
        self.isSecure = isSecure
        self.onSubmit = onSubmit
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: Spacing.md) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(isFocused ? Color.mcAccent : Color.mcTextSecondary)
                .frame(width: 20)
                .animation(.smooth(duration: 0.2), value: isFocused)

            Group {
                if isSecure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .font(.system(size: 16))
            .foregroundStyle(Color.mcTextPrimary)
            .tint(Color.mcAccent)
            .keyboardType(keyboardType)
            .textContentType(textContentType)
            .textInputAutocapitalization(autocapitalization)
            .autocorrectionDisabled(true)
            .submitLabel(submitLabel)
            .focused($isFocused)
            .onSubmit { onSubmit() }

            trailing()
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, 14)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .strokeBorder(
                    isFocused ? Color.mcAccent.opacity(0.7) : Color.mcDivider.opacity(0.7),
                    lineWidth: isFocused ? 1.4 : 0.6
                )
                .animation(.smooth(duration: 0.2), value: isFocused)
        )
        .contentShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .onTapGesture {
            // Tapping anywhere in the field should put the cursor in the
            // text input — useful when the user taps the icon or padding.
            isFocused = true
        }
    }
}

// MARK: - PasswordRevealButton
// Eye icon that toggles a password field between secure and plain text.
// Lives in its own component because it shows up in both Sign In and
// Sign Up; keeping the symbol-replace transition consistent matters.

struct PasswordRevealButton: View {
    @Binding var isRevealed: Bool

    var body: some View {
        Button {
            HapticManager.shared.light()
            withAnimation(.smooth(duration: 0.2)) {
                isRevealed.toggle()
            }
        } label: {
            Image(systemName: isRevealed ? "eye.slash" : "eye")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 24, height: 24)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isRevealed ? "Hide password" : "Show password")
    }
}

// MARK: - SocialAuthButton
//
// Single Google entry-point. Apple Sign-In has no backend support and
// has been removed; Google is wired through the backend-relay OAuth
// flow (`/api/auth/google/login?platform=ios`) and stays in
// `.enabled` while the user can tap, swaps to `.loading` while the
// `ASWebAuthenticationSession` is in flight, and `.comingSoon` for
// any deployment surface where the backend hasn't been wired yet.

struct SocialAuthButton: View {
    enum Provider {
        case google

        var label: String {
            switch self {
            case .google: return "Continue with Google"
            }
        }
    }

    enum State {
        case enabled
        case loading
        case comingSoon
    }

    let provider: Provider
    var state: State = .comingSoon
    let action: () -> Void

    var body: some View {
        Button {
            guard state == .enabled else { return }
            HapticManager.shared.light()
            action()
        } label: {
            HStack(spacing: Spacing.md) {
                providerMark
                Text(provider.label)
                    .font(.system(size: 16, weight: .semibold))

                Spacer()

                switch state {
                case .comingSoon:
                    Text("Soon")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.mcTextSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.mcDivider.opacity(0.6))
                        .clipShape(Capsule())
                case .loading:
                    ProgressView()
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                case .enabled:
                    EmptyView()
                }
            }
            .foregroundStyle(Color.mcTextPrimary)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .padding(.horizontal, Spacing.lg)
            .background(Color.mcSurface)
            .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .strokeBorder(Color.mcDivider.opacity(0.8), lineWidth: 0.6)
            )
            .opacity(state == .comingSoon ? 0.7 : 1.0)
        }
        .pressAnimation()
        .disabled(state != .enabled)
        .accessibilityLabel(provider.label + (state == .comingSoon ? ", coming soon" : ""))
    }

    @ViewBuilder
    private var providerMark: some View {
        switch provider {
        case .google:
            // Stylized "G" in Google blue. Not the official polychrome
            // mark — that needs Google's official brand asset, which
            // we'll swap in alongside the live OAuth integration.
            Text("G")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .foregroundStyle(Color(red: 0.26, green: 0.52, blue: 0.96))
                .frame(width: 22, height: 22)
        }
    }
}

// MARK: - AuthErrorBanner
//
// Inline error surface used by Sign In / Sign Up / Forgot / Reset to
// display the message that came back from the API verbatim. Sits
// above the primary CTA so the user reads the failure before taking
// any further action.

struct AuthErrorBanner: View {
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.sm) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.mcDestructive)

            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(Color.mcDestructive)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm + 2)
        .background(
            RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous)
                .fill(Color.mcDestructive.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.button, style: .continuous)
                .stroke(Color.mcDestructive.opacity(0.25), lineWidth: 0.6)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(message)")
    }
}

// MARK: - AuthLoadingButton
//
// Drop-in replacement for `MCPrimaryButton` that swaps the label for a
// `ProgressView` while `isLoading == true` and disables the tap. Lets
// every auth screen express "submit" in two lines without having to
// hand-build the loading state.

struct AuthLoadingButton: View {
    let title: String
    let isLoading: Bool
    var isEnabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button {
            guard !isLoading, isEnabled else { return }
            action()
        } label: {
            ZStack {
                // The label always lays out at full size so the button
                // doesn't visually shrink/grow when toggling — only its
                // opacity changes.
                Text(title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .opacity(isLoading ? 0 : 1)

                if isLoading {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .fill(Color.mcAccent)
            )
            .opacity(isEnabled ? 1.0 : 0.55)
        }
        .pressAnimation()
        .disabled(isLoading || !isEnabled)
        .animation(.smooth(duration: 0.2), value: isLoading)
        .animation(.smooth(duration: 0.2), value: isEnabled)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - OrDivider
// Horizontal rule with centered "or continue with" label. Used to
// visually separate the email/password form from the social options.

struct OrDivider: View {
    var label: String = "or continue with"

    var body: some View {
        HStack(spacing: Spacing.md) {
            line
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.mcTextSecondary)
                .textCase(.uppercase)
                .kerning(0.6)
                // Force the label to claim its natural width so the
                // surrounding HStack divides the *remaining* space
                // between the two lines instead of wrapping the text.
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            line
        }
    }

    private var line: some View {
        Rectangle()
            .fill(Color.mcDivider)
            .frame(height: 0.6)
            .frame(maxWidth: .infinity)
    }
}

// MARK: - AuthFooterLink
// Small label + button pair shown at the bottom of Sign In / Sign Up to
// hop to the opposite screen ("Don't have an account? Sign up").

struct AuthFooterLink: View {
    let prompt: String
    let actionTitle: String
    let action: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            Text(prompt)
                .font(.system(size: 14))
                .foregroundStyle(Color.mcTextSecondary)

            Button(action: {
                HapticManager.shared.light()
                action()
            }) {
                Text(actionTitle)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.mcAccent)
            }
            .buttonStyle(.plain)
        }
        .accessibilityElement(children: .combine)
    }
}

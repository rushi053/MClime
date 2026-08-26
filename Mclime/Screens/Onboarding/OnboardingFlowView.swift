import SwiftUI

// MARK: - OnboardingFlowView
//
// Four-screen welcome carousel shown on first launch (and after the
// dev-only "reset onboarding" affordance). Carries the M'Clime brand
// voice straight from the deck: "One Place. One Flow." / "Ask. Get
// the answer. See the source." / "Built to cite. Built to not invent."
//
//   Page 1 — Hero        Logo + tagline + supporting line.
//   Page 2 — What it is  Three pillars: private, plain language, with proof.
//   Page 3 — How it works Three steps: Upload → Ask → Verify.
//   Page 4 — The promise Citation guarantee + privacy note + CTA copy.
//
// We deliberately don't ask for any permissions here; that priming
// happens just-in-time at each feature's first use (camera at the
// upload sheet, microphone at the search bar). Cramming permission
// asks into onboarding is a known anti-pattern that hurts opt-in.
//
// Skip / Get Started both call `appState.markOnboardingComplete()`,
// which flips a `UserDefaults` flag and animates `RootView` over to
// whichever surface comes next (auth flow for new users, main shell
// for already-signed-in upgraders).

struct OnboardingFlowView: View {
    @EnvironmentObject private var appState: AppState
    @State private var currentPage: Int = 0

    private static let pageCount = 4
    private static let lastPageIndex = pageCount - 1

    var body: some View {
        ZStack {
            // Soft brand halo behind everything. The radial gradient
            // anchors at the top so it feels like a "rising sun" of
            // brand colour without competing with content below.
            backgroundHalo

            VStack(spacing: 0) {
                topBar

                TabView(selection: $currentPage) {
                    HeroOnboardingPage()
                        .tag(0)
                    PillarsOnboardingPage()
                        .tag(1)
                    StepsOnboardingPage()
                        .tag(2)
                    PromiseOnboardingPage()
                        .tag(3)
                }
                // Hide the system page-control dots; we render our own
                // (accent-tinted, capsule shape) below.
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(.smooth(duration: 0.3), value: currentPage)

                pageIndicators
                    .padding(.bottom, Spacing.lg)

                bottomCTA
                    .padding(.horizontal, Spacing.lg)
                    .padding(.bottom, Spacing.xxl)
            }
        }
    }

    // MARK: - Top bar

    /// Tiny "M'Clime" wordmark on the left so the brand identity is
    /// reinforced on every page (not just the hero), plus the Skip
    /// button on the right. Visible from page 0 so users who've
    /// already used the app on another device can bail in one tap.
    private var topBar: some View {
        HStack {
            Image("mcLogo")
                .resizable()
                .scaledToFit()
                .frame(height: 22)
                .accessibilityLabel("M'Clime")

            Spacer()

            Button("Skip") {
                HapticManager.shared.light()
                appState.markOnboardingComplete()
            }
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Color.mcTextSecondary)
            .accessibilityHint("Skip the welcome tour")
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.top, Spacing.sm)
    }

    // MARK: - Page indicators

    /// Custom dot row. The active dot stretches into a capsule using
    /// the accent colour; inactive dots stay as small grey circles.
    private var pageIndicators: some View {
        HStack(spacing: 8) {
            ForEach(0..<Self.pageCount, id: \.self) { index in
                Capsule()
                    .fill(index == currentPage ? Color.mcAccent : Color.mcDivider)
                    .frame(
                        width: index == currentPage ? 24 : 8,
                        height: 8
                    )
                    .animation(.smooth(duration: 0.3), value: currentPage)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(currentPage + 1) of \(Self.pageCount)")
    }

    // MARK: - CTA

    /// Bottom CTA whose label flips on the last page so the user gets
    /// a clear "ok, I'm done with the tour" moment.
    private var bottomCTA: some View {
        VStack(spacing: Spacing.sm) {
            // `MCPrimaryButton` fires its own light haptic internally,
            // so don't double-tap the haptic here.
            MCPrimaryButton(
                title: currentPage == Self.lastPageIndex ? "Get Started" : "Continue",
                icon: currentPage == Self.lastPageIndex ? "arrow.right" : nil
            ) {
                if currentPage == Self.lastPageIndex {
                    appState.markOnboardingComplete()
                } else {
                    withAnimation(.smooth(duration: 0.35)) {
                        currentPage += 1
                    }
                }
            }
        }
    }

    // MARK: - Background halo

    /// Two stacked radial gradients that sit behind every page —
    /// gives the carousel a "premium" feel without dominating the
    /// content. Both halos use the brand blue (`mcAccent`) so the
    /// whole flow reads as a single colour family; the second halo
    /// is lower-opacity and further away so it just lifts the
    /// bottom-right corner instead of repeating the first.
    private var backgroundHalo: some View {
        ZStack {
            Color.mcBackground
                .ignoresSafeArea()

            RadialGradient(
                colors: [Color.mcAccent.opacity(0.18), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 320
            )
            .ignoresSafeArea()
            .blendMode(.plusLighter)

            RadialGradient(
                colors: [Color.mcAccent.opacity(0.08), .clear],
                center: .bottomTrailing,
                startRadius: 0,
                endRadius: 280
            )
            .ignoresSafeArea()
            .blendMode(.plusLighter)
        }
    }
}

// MARK: - Page 1 · Hero

private struct HeroOnboardingPage: View {
    var body: some View {
        VStack(spacing: Spacing.xxl) {
            Spacer(minLength: Spacing.xl)

            // Centred logo on a soft blurred halo. We dropped the
            // outline ring that used to sit behind it — the wordmark
            // is wider than tall so any tight circular frame ends up
            // grazing the glyphs. The diffuse halo gives the same
            // "premium" lift without fighting the logo for space.
            ZStack {
                Circle()
                    .fill(Color.mcAccent.opacity(0.14))
                    .frame(width: 280, height: 280)
                    .blur(radius: 36)

                Image("mcLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 220, maxHeight: 96)
            }
            .accessibilityHidden(true)

            VStack(spacing: Spacing.md) {
                Text("Welcome to M'Clime")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.mcAccent)
                    .textCase(.uppercase)
                    .kerning(1.5)

                Text("One Place.\nOne Flow.")
                    .font(.system(size: 36, weight: .bold))
                    .foregroundStyle(Color.mcTextPrimary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                Text("Transforming how we interact with documents.")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.mcTextSecondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, Spacing.lg)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Spacing.lg)

            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Page 2 · What it is (three pillars)

private struct PillarsOnboardingPage: View {
    private static let pillars: [PillarRow.Model] = [
        PillarRow.Model(
            icon: "lock.shield.fill",
            tint: .mcAccent,
            title: "Private by design",
            detail: "Works on your documents. Not the open web. Not someone else's data."
        ),
        PillarRow.Model(
            icon: "text.bubble.fill",
            tint: .mcAccent,
            title: "In your language",
            detail: "Plain questions, plain answers. No folders, no syntax, no fuss."
        ),
        PillarRow.Model(
            icon: "doc.text.magnifyingglass",
            tint: .mcAccent,
            title: "With proof",
            detail: "Every answer is linked to the page it came from. Nothing invented, nothing hidden."
        )
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                OnboardingHeader(
                    eyebrow: "What it does",
                    title: "Ask. Get the answer.\nSee the source.",
                    subtitle: "A private search engine for the documents you already have."
                )

                VStack(spacing: Spacing.md) {
                    ForEach(Self.pillars, id: \.title) { pillar in
                        PillarRow(model: pillar)
                    }
                }
                .padding(.horizontal, Spacing.lg)
            }
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.xl)
        }
        .scrollIndicators(.hidden)
    }
}

private struct PillarRow: View {
    struct Model {
        let icon: String
        let tint: Color
        let title: String
        let detail: String
    }

    let model: Model

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.base) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(model.tint.opacity(0.14))
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(model.tint.opacity(0.22), lineWidth: 0.8)
                Image(systemName: model.icon)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(model.tint)
                    .symbolRenderingMode(.hierarchical)
            }
            .frame(width: 48, height: 48)

            VStack(alignment: .leading, spacing: 4) {
                Text(model.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.mcTextPrimary)

                Text(model.detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.mcTextSecondary)
                    .lineSpacing(2)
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
                .stroke(Color.mcDivider.opacity(0.5), lineWidth: 0.6)
        )
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Page 3 · How it works (three steps)

private struct StepsOnboardingPage: View {
    private static let steps: [StepRow.Model] = [
        StepRow.Model(
            number: 1,
            icon: "arrow.up.doc.fill",
            tint: .mcAccent,
            title: "Upload",
            detail: "Digital PDFs, scanned files, multi-page filings, Excel — bring whatever you've got."
        ),
        StepRow.Model(
            number: 2,
            icon: "questionmark.bubble.fill",
            tint: .mcAccent,
            title: "Ask",
            detail: "In plain language. One question or many. As specific as you need."
        ),
        StepRow.Model(
            number: 3,
            icon: "checkmark.seal.fill",
            tint: .mcAccent,
            title: "Verify",
            detail: "Source linked. Always. Every answer traces to the exact page in the original document."
        )
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                OnboardingHeader(
                    eyebrow: "How it works",
                    title: "Three steps.\nNothing else to learn.",
                    subtitle: "Designed so anyone — credit officer, compliance reviewer, ground team — can use it on day one."
                )

                VStack(spacing: 0) {
                    ForEach(Array(Self.steps.enumerated()), id: \.element.number) { index, step in
                        StepRow(model: step)

                        if index < Self.steps.count - 1 {
                            // Vertical connector line so the three rows
                            // read as a flow rather than a flat list.
                            Rectangle()
                                .fill(Color.mcDivider)
                                .frame(width: 1, height: 14)
                                .padding(.leading, 23)  // aligns with badge centre
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, Spacing.lg)
                        }
                    }
                }
                .padding(.horizontal, Spacing.lg)
            }
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.xl)
        }
        .scrollIndicators(.hidden)
    }
}

private struct StepRow: View {
    struct Model {
        let number: Int
        let icon: String
        let tint: Color
        let title: String
        let detail: String
    }

    let model: Model

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.base) {
            ZStack {
                Circle()
                    .fill(model.tint)
                Text("\(model.number)")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(spacing: 6) {
                    Image(systemName: model.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(model.tint)
                    Text(model.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Color.mcTextPrimary)
                }

                Text(model.detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Color.mcTextSecondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, Spacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(model.number): \(model.title). \(model.detail)")
    }
}

// MARK: - Page 4 · The promise (built to cite)

private struct PromiseOnboardingPage: View {
    /// Real example responses pulled straight from the M'Clime deck.
    /// Surfaces the citation pattern at a glance so the user knows
    /// what answers will look like before they ever ask a question.
    private static let exampleResponses: [String] = [
        "Disclosed in Note 9(b), page 13.",
        "Not stated in this filing.",
        "Inferable from the balance sheet but not explicitly disclosed."
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.xxl) {
                heroBadge

                OnboardingHeader(
                    eyebrow: "What makes it different",
                    title: "Built to cite.\nBuilt to not invent.",
                    subtitle: "Most AI tools generate when they don't know. M'Clime tells you the truth."
                )

                exampleCard
                    .padding(.horizontal, Spacing.lg)

                privacyPill
                    .padding(.horizontal, Spacing.lg)
            }
            .padding(.top, Spacing.lg)
            .padding(.bottom, Spacing.xl)
        }
        .scrollIndicators(.hidden)
    }

    /// Hero shield icon — visual shorthand for "trust" before the
    /// user reads the title. Hierarchical rendering picks up the
    /// accent colour subtly across the symbol layers.
    private var heroBadge: some View {
        ZStack {
            Circle()
                .fill(Color.mcAccent.opacity(0.10))
                .frame(width: 112, height: 112)
            Circle()
                .strokeBorder(Color.mcAccent.opacity(0.22), lineWidth: 1.5)
                .frame(width: 112, height: 112)
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
                .symbolRenderingMode(.hierarchical)
        }
        .accessibilityHidden(true)
    }

    /// Sample-answer card. Three monospace-ish lines that mirror what
    /// the app actually surfaces inside the search detail screen, so
    /// users recognise the format the moment they ask their first
    /// question.
    private var exampleCard: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            HStack(spacing: 6) {
                Image(systemName: "quote.opening")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.mcAccent)
                Text("What M'Clime actually says")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.mcTextSecondary)
                    .textCase(.uppercase)
                    .kerning(0.8)
            }

            VStack(alignment: .leading, spacing: Spacing.xs + 2) {
                ForEach(Self.exampleResponses, id: \.self) { line in
                    HStack(alignment: .top, spacing: Spacing.sm) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Color.mcAccent)
                            .padding(.top, 3)

                        Text(line)
                            .font(.system(size: 14, design: .serif))
                            .italic()
                            .foregroundStyle(Color.mcTextPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                .stroke(Color.mcAccent.opacity(0.15), lineWidth: 0.8)
        )
    }

    /// Single-line privacy reassurance. Kept compact because the
    /// example card above already does the visual heavy lifting and
    /// we don't want page 4 to feel busier than the rest of the
    /// carousel.
    private var privacyPill: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "lock.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.mcAccent)

            Text("Your data stays in M'Clime's secure cloud and is never used to train any model.")
                .font(.system(size: 13))
                .foregroundStyle(Color.mcTextSecondary)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.base)
        .padding(.vertical, Spacing.sm + 2)
        .background(Color.mcAccent.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Shared header

/// Three-line page heading used by pages 2, 3, 4. Eyebrow is small
/// uppercase brand copy ("What it does", "How it works"), title is
/// the big bold pull-quote, subtitle is the supporting line.
private struct OnboardingHeader: View {
    let eyebrow: String
    let title: String
    let subtitle: String

    var body: some View {
        VStack(spacing: Spacing.sm) {
            Text(eyebrow)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.mcAccent)
                .textCase(.uppercase)
                .kerning(1.5)

            Text(title)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Color.mcTextPrimary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)

            Text(subtitle)
                .font(.system(size: 15))
                .foregroundStyle(Color.mcTextSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Spacing.lg)
    }
}

#Preview {
    OnboardingFlowView()
        .environmentObject(AppState())
}

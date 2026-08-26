import SwiftUI

// MARK: - StorageView
//
// Renders the tenant's plan + usage in detail with a server-side
// recompute action. Pulls from `AppState.storageUsage`, which is
// hydrated by `Drive` and Settings on appear; the "Recompute" button
// hits `POST /api/users/me/plan/refresh-storage` to force a fresh
// number after a destructive action.

struct StorageView: View {
    @EnvironmentObject private var appState: AppState

    @State private var isRefreshing = false
    @State private var isRecomputing = false
    @State private var errorMessage: String?

    var body: some View {
        DetailScreen("Storage") {
            ScrollView {
                VStack(spacing: Spacing.lg) {
                    usageCard
                    metaCard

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

                    recomputeButton
                        .padding(.top, Spacing.sm)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, 100)
            }
            .refreshable { await reload() }
        }
        .task {
            if !isRefreshing { await reload() }
        }
    }

    // MARK: Usage card

    private var usageCard: some View {
        let usage = appState.storageUsage

        return VStack(alignment: .leading, spacing: Spacing.md) {
            HStack(spacing: Spacing.sm) {
                Image(systemName: "internaldrive.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.mcAccent)
                Text(usage.plan.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .kerning(0.6)
                    .foregroundStyle(Color.mcAccent)
                    .padding(.horizontal, Spacing.sm)
                    .padding(.vertical, 4)
                    .background(Color.mcAccent.opacity(0.12))
                    .clipShape(Capsule())
                Spacer()
            }

            Text(usage.isPlaceholder ? "Loading usage…" : "\(usage.usedFormatted) of \(usage.quotaFormatted) used")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(usage.isPlaceholder ? Color.mcTextSecondary : Color.mcTextPrimary)

            ProgressView(value: usage.progress)
                .tint(Color.mcAccent)
                .scaleEffect(y: 1.4)

            HStack {
                Text(usage.isPlaceholder ? "—" : "\(Int(usage.percentUsed.rounded()))% used")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.mcTextSecondary)
                Spacer()
                Text(usage.tenantName)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color.mcTextSecondary)
            }
        }
        .padding(Spacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
    }

    // MARK: Metadata card

    private var metaCard: some View {
        VStack(alignment: .leading, spacing: Spacing.sm) {
            let usage = appState.storageUsage
            row(label: "Plan", value: usage.plan)
            MCDivider()
            row(label: "Quota", value: usage.isPlaceholder ? "—" : usage.quotaFormatted)
            MCDivider()
            row(label: "Used", value: usage.isPlaceholder ? "—" : usage.usedFormatted)
            if let updated = appState.storageUsage.usageUpdatedAt {
                MCDivider()
                row(label: "Last computed", value: updated.relativeString())
            }
        }
        .padding(Spacing.lg)
        .background(Color.mcSurface)
        .clipShape(RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous))
        .cardShadow()
    }

    private func row(label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.system(size: 13))
                .foregroundStyle(Color.mcTextSecondary)
            Spacer()
            Text(value)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Color.mcTextPrimary)
                .multilineTextAlignment(.trailing)
        }
    }

    private var recomputeButton: some View {
        Button(action: recompute) {
            HStack(spacing: Spacing.sm) {
                if isRecomputing {
                    ProgressView().tint(.white)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 14, weight: .semibold))
                }
                Text(isRecomputing ? "Recomputing…" : "Recompute Usage")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(
                RoundedRectangle(cornerRadius: CornerRadius.card, style: .continuous)
                    .fill(isRecomputing ? Color.mcAccent.opacity(0.6) : Color.mcAccent)
            )
        }
        .disabled(isRecomputing)
        .pressAnimation()
        .accessibilityLabel("Recompute storage usage")
    }

    // MARK: Actions

    private func reload() async {
        isRefreshing = true
        await appState.refreshPlan()
        isRefreshing = false
    }

    private func recompute() {
        guard !isRecomputing else { return }
        HapticManager.shared.medium()
        errorMessage = nil
        isRecomputing = true
        Task {
            do {
                try await appState.refreshStorageOnServer()
                HapticManager.shared.success()
            } catch {
                #if DEBUG
                print("[Storage] recompute failed — \(error.localizedDescription)")
                #endif
                errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
                HapticManager.shared.error()
            }
            isRecomputing = false
        }
    }
}

#Preview {
    NavigationStack {
        StorageView()
            .environmentObject(AppState())
    }
}

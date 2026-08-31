#if canImport(SwiftUI)
import SwiftUI

// MARK: - WalletImportInboxView
//
// Review inbox for transactions imported from Apple Wallet (FinanceKit).
// Nothing counts toward budgets until the user approves it. Each row offers:
//   - category chip (Menu) to fix the suggestion before approving
//   - Approve (writes through the host's standard entry-submission path)
//   - Dismiss (never shows the transaction again)

public struct WalletImportInboxView: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable private var viewModel: WalletImportViewModel
    private let userId: String
    private let categories: [SpendCategory]?
    /// Host-provided write path. Returns true on success; the inbox then
    /// marks the candidate handled.
    private let onApprove: (ExpenseDraft) async -> Bool
    @State private var autoFileEnabled = false

    @State private var categoryOverrides: [String: String] = [:]
    @State private var approvingId: String?

    public init(
        viewModel: WalletImportViewModel,
        userId: String,
        categories: [SpendCategory]? = nil,
        onApprove: @escaping (ExpenseDraft) async -> Bool
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.categories = categories
        self.onApprove = onApprove
    }

    /// The opt-in: confident matches skip the inbox entirely.
    private var autoFileToggle: some View {
        Toggle(isOn: Binding(
            get: { autoFileEnabled },
            set: { enabled in
                autoFileEnabled = enabled
                WalletImportViewModel.setAutoFileEnabled(enabled, userId: userId)
                HapticFeedback.selection()
            }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Auto-add confident matches")
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text("Purchases from merchants you've logged before go straight to your ledger.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(SpendWiseColors.buttonBlue)
        .padding(SpendWiseSpacing.lg)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        .onAppear { autoFileEnabled = WalletImportViewModel.autoFileEnabled(userId: userId) }
    }

    public var body: some View {
        NavigationStack {
            Group {
                switch viewModel.status {
                case .unavailable:
                    unavailableState
                case .needsAuthorization:
                    connectState
                case .denied:
                    deniedState
                case .ready:
                    readyContent
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .spendWiseScreenBackground()
            .navigationTitle("Wallet Import")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
            .task {
                await viewModel.refresh(userId: userId)
            }
        }
    }

    // MARK: - States

    private var unavailableState: some View {
        EmptyStateView(
            icon: "wallet.bifold",
            title: "Apple Wallet data isn't available",
            message: "Importing requires an Apple Card or Apple Cash account in Wallet, which isn't available on this device or in your region."
        )
        .padding(SpendWiseSpacing.xl)
    }

    private var connectState: some View {
        VStack(spacing: SpendWiseSpacing.xl) {
            EmptyStateView(
                icon: "wallet.bifold",
                iconTint: SpendWiseColors.accentBlue,
                title: "Connect Apple Wallet",
                message: "SpendWise can suggest expenses from your Apple Card and Apple Cash activity. Transactions stay on this device and nothing is logged without your approval."
            )
            PrimaryButton("Connect Apple Wallet", icon: "link") {
                Task { await viewModel.connect(userId: userId) }
            }
            .padding(.horizontal, SpendWiseSpacing.xxl)
        }
        .padding(SpendWiseSpacing.xl)
    }

    private var deniedState: some View {
        EmptyStateView(
            icon: "lock.shield",
            title: "Wallet access is off",
            message: "Allow SpendWise to read Wallet activity in Settings → Privacy & Security → Wallet."
        )
        .padding(SpendWiseSpacing.xl)
    }

    @ViewBuilder
    private var readyContent: some View {
        if viewModel.candidates.isEmpty && !viewModel.isSyncing {
            EmptyStateView(
                icon: "checkmark.seal",
                iconTint: SpendWiseColors.accentGreen,
                title: "All caught up",
                message: "New Apple Card and Apple Cash transactions will appear here to review."
            )
            .padding(SpendWiseSpacing.xl)
        } else {
            candidateList
        }
    }

    // MARK: - Candidate list

    private var candidateList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                autoFileToggle
                if viewModel.isSyncing {
                    ScreenStatusBanner("Checking Apple Wallet", style: .info, isLoading: true)
                }
                if let error = viewModel.errorMessage {
                    ScreenErrorBanner(error)
                }

                HStack {
                    Text("\(viewModel.pendingCount) to review")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                    Spacer()
                    SecondaryButton("Dismiss All", size: .compact) {
                        viewModel.dismissAll(userId: userId)
                    }
                }

                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: 2) {
                        ForEach(Array(viewModel.candidates.enumerated()), id: \.element.id) { index, candidate in
                            if index > 0 {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                            candidateRow(candidate)
                        }
                    }
                }

                Text("Approved transactions are added to Activity and count toward your budget. Dismissed ones never reappear.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.vertical, SpendWiseSpacing.lg)
        }
        .refreshable {
            await viewModel.refresh(userId: userId)
        }
    }

    private func candidateRow(_ candidate: WalletImportCandidate) -> some View {
        let category = categoryOverrides[candidate.id] ?? candidate.suggestedCategory
        let isApproving = approvingId == candidate.id

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            HStack(spacing: SpendWiseSpacing.md) {
                MerchantLogoView(merchant: candidate.transaction.merchant, category: category, size: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(candidate.transaction.merchant)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(1)
                    Text(candidate.transaction.date.formatted(date: .abbreviated, time: .omitted))
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }

                Spacer()

                Text(CurrencyFormatter.format(candidate.transaction.amount, currencyCode: candidate.transaction.currencyCode))
                    .font(SpendWiseFont.amount)
                    .foregroundStyle(candidate.suggestedType == .income ? SpendWiseColors.accentGreen : SpendWiseColors.textPrimary)
            }

            HStack(spacing: SpendWiseSpacing.sm) {
                categoryMenu(for: candidate, current: category)

                Spacer()

                Button {
                    HapticFeedback.light()
                    viewModel.dismiss(candidate, userId: userId)
                } label: {
                    Text("Dismiss")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .padding(.horizontal, SpendWiseSpacing.md)
                        .padding(.vertical, 6)
                        .background(SpendWiseColors.surface)
                        .clipShape(Capsule())
                }
                .buttonStyle(.spendWiseTappable)
                .disabled(isApproving)
                .accessibilityLabel("Dismiss \(candidate.transaction.merchant)")

                SecondaryButton(isApproving ? "Adding…" : "Approve", icon: "checkmark", size: .compact) {
                    approve(candidate, category: category)
                }
                .disabled(isApproving)
                .accessibilityLabel("Approve \(candidate.transaction.merchant)")
            }
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        .opacity(isApproving ? 0.6 : 1)
    }

    private func categoryMenu(for candidate: WalletImportCandidate, current: String) -> some View {
        Menu {
            ForEach(categoryChoices(for: candidate), id: \.self) { key in
                Button {
                    categoryOverrides[candidate.id] = key
                } label: {
                    Label(CategoryIcon.info(for: key).label, systemImage: CategoryIcon.info(for: key).symbol)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(CategoryIcon.info(for: current).label)
                    .font(SpendWiseFont.caption)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(SpendWiseColors.accentBlue)
            .padding(.horizontal, SpendWiseSpacing.md)
            .padding(.vertical, 6)
            .background(SpendWiseColors.blueSelectedSurface)
            .clipShape(Capsule())
        }
        .accessibilityLabel("Category: \(CategoryIcon.info(for: current).label). Tap to change.")
    }

    private func categoryChoices(for candidate: WalletImportCandidate) -> [String] {
        if let categories {
            let type: CategoryType = candidate.suggestedType == .income ? .income : .expense
            let names = categories.filter { $0.type == type }.map(\.name)
            if !names.isEmpty { return names }
        }
        return candidate.suggestedType == .income
            ? ["salary", "freelance", "investment", "gift", "refund", "rental", "other"]
            : ["food", "transport", "rent", "entertainment", "education", "shopping", "health", "subscription", "other"]
    }

    private func approve(_ candidate: WalletImportCandidate, category: String) {
        guard approvingId == nil else { return }
        approvingId = candidate.id
        HapticFeedback.medium()
        Task {
            let success = await onApprove(candidate.draft(categoryOverride: category))
            if success {
                HapticFeedback.success()
                viewModel.markHandled(candidate, userId: userId)
            } else {
                HapticFeedback.error()
            }
            approvingId = nil
        }
    }
}
#endif

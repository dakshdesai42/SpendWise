#if canImport(SwiftUI)
import SwiftUI

// MARK: - SettleUpSheet

struct SettleUpSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: SplitViewModel
    let userId: String
    let balance: FriendBalance
    let currencyCode: String
    /// When set, the payment is recorded inside this group's ledger
    /// (the balance shown is already group-scoped). When nil, the payment
    /// is allocated across all ledgers shared with the friend.
    var groupId: String? = nil
    var onSettled: () -> Void = {}

    @State private var engine = AmountKeypadEngine()
    @State private var showKeypad = false
    @State private var isSubmitting = false
    @State private var settlementReceipt: SettlementReceiptPresentation?
    /// A payment larger than the outstanding balance, waiting for the user to
    /// confirm. Overpaying is real ("no change, take 500") — but a mistyped
    /// 999 against a 20 debt used to record 999 silently and leave the other
    /// person owing 979, so it now has to be said out loud.
    @State private var pendingOverpayment: (amount: Decimal, owed: Decimal)?

    private var youOwe: Bool { balance.netBalance < 0 }
    private var owedAmount: Decimal {
        let value = balance.netBalance
        return value < 0 ? -value : value
    }
    /// Settle in the balance's own currency (each currency clears separately),
    /// falling back to the screen currency for legacy balances.
    private var balanceCode: String {
        balance.currency.isEmpty ? currencyCode : balance.currency
    }

    /// The freshest net for this exact ledger slice. The `balance` prop is a
    /// snapshot from when the sheet opened — the ledger may have moved since
    /// (another device, another member). Writes must follow the live number.
    private var liveNet: Decimal {
        // PER-CURRENCY, both paths: this sheet settles ONE (friend, currency)
        // balance. Matching by friend alone could hand back another
        // currency's net — recording ฿ against a $ debt. If the exact
        // currency row is gone, the answer is "settled" (0), not "some
        // other row"; legacy rows with no stored currency keep the loose
        // match so old data can still settle.
        // EXACT (friend, currency) row or nothing. The old `rows.first`
        // fallback for legacy no-currency balances could hand back a
        // DIFFERENT currency's net — recording ฿ against a $ debt. A legacy
        // balance only ever matches another legacy (empty-currency) row.
        if let groupId {
            guard let group = viewModel.groups.first(where: { $0.id == groupId }) else {
                return balance.netBalance
            }
            let rows = viewModel.groupBalances(group, currentUid: userId)
                .filter { $0.friendUid == balance.friendUid }
            return rows.first { $0.currency == balance.currency }?.netBalance ?? 0
        }
        let rows = viewModel.friendBalances.filter { $0.friendUid == balance.friendUid }
        return rows.first { $0.currency == balance.currency }?.netBalance ?? 0
    }

    /// What's actually being recorded — refreshed live as the amount changes.
    /// Empty keypad = settle in full. Overpaying is allowed: real life has
    /// no exact change, and the surplus flips who owes whom.
    private var enteredAmount: Decimal {
        engine.amount ?? owedAmount
    }

    private var isOverpaying: Bool {
        enteredAmount > owedAmount
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    // 1. Hero — who this is about, and where you stand.
                    SheetPersonHero(
                        name: balance.displayName,
                        photoURL: viewModel.photoURL(for: balance.friendUid),
                        title: "Settle up with \(balance.displayName)",
                        subtitle: youOwe
                            ? "you owe \(CurrencyFormatter.format(owedAmount, currencyCode: balanceCode))"
                            : "owes you \(CurrencyFormatter.format(owedAmount, currencyCode: balanceCode))",
                        subtitleTint: youOwe ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen
                    )

                    // 2. Input — the keypad hero; empty means the full balance.
                    VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                        KeypadHeroAmount(
                            engine: engine,
                            currencyCode: balanceCode,
                            accent: settleTint,
                            placeholder: engine.isEmpty
                                ? AmountKeypadEngine(amount: owedAmount).displayText
                                : "0",
                            keypadVisible: showKeypad
                        ) {
                            withAnimation(SpendWiseAnimation.standard) { showKeypad.toggle() }
                        }
                        Text(showKeypad
                             ? (isOverpaying
                                ? "Paying above the balance — the extra flips who owes whom."
                                : "Partial amounts are fine. Pay above the balance if there's no change.")
                             : "Settling in full. Tap the amount to adjust it.")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .frame(maxWidth: .infinity)
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)
                    }

                    // 3. Summary — exactly what gets recorded.
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        HStack(spacing: SpendWiseSpacing.md) {
                            Image(systemName: "arrow.right.circle.fill")
                                .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                                .foregroundStyle(youOwe ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen)
                            Text(youOwe
                                 ? "You pay \(balance.displayName)"
                                 : "\(balance.displayName) pays you")
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                            Spacer()
                            Text(CurrencyFormatter.format(enteredAmount, currencyCode: balanceCode))
                                .font(SpendWiseFont.amount)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                                .contentTransition(.numericText())
                        }
                    }

                    if let error = viewModel.errorMessage {
                        ScreenErrorBanner(error)
                    }
                }
                .padding(SpendWiseSpacing.xl)
                }

                if let settlementReceipt {
                    SettlementReceiptOverlay(receipt: settlementReceipt)
                        .zIndex(20)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MoneySheetDock(
                    accent: settleTint,
                    keypadVisible: showKeypad && settlementReceipt == nil,
                    onKey: { key in
                        HapticFeedback.light()
                        if engine.handle(key) {
                            withAnimation(SpendWiseAnimation.standard) { showKeypad = false }
                        }
                    }
                ) {
                    PrimaryButton(
                        youOwe ? "Record Payment to \(balance.displayName)" : "Record Payment Received",
                        isLoading: isSubmitting
                    ) {
                        submit()
                    }
                }
            }
            .spendWiseScreenBackground()
            .navigationTitle("Settle Up")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .disabled(settlementReceipt != nil)
                }
            }
            .confirmationDialog(
                overpaymentTitle,
                isPresented: Binding(
                    get: { pendingOverpayment != nil },
                    set: { if !$0 { pendingOverpayment = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Record the full amount") {
                    if let pending = pendingOverpayment {
                        pendingOverpayment = nil
                        submit(amount: pending.amount, allowingOverpayment: true)
                    }
                }
                Button("Cancel", role: .cancel) { pendingOverpayment = nil }
            } message: {
                Text(overpaymentMessage)
            }
        }
    }

    private var overpaymentTitle: String {
        pendingOverpayment == nil ? "" : "That's more than is owed"
    }

    private var overpaymentMessage: String {
        guard let pending = pendingOverpayment else { return "" }
        let owedText = CurrencyFormatter.format(pending.owed, currencyCode: balanceCode)
        let amountText = CurrencyFormatter.format(pending.amount, currencyCode: balanceCode)
        let surplusText = CurrencyFormatter.format(pending.amount - pending.owed, currencyCode: balanceCode)
        return youOwe
            ? "You owe \(owedText). Recording \(amountText) will leave \(balance.displayName) owing you \(surplusText)."
            : "\(balance.displayName) owes \(owedText). Recording \(amountText) will leave you owing them \(surplusText)."
    }

    private func submit() {
        engine.collapse()
        guard !isSubmitting else { return }

        // Settle against the LIVE ledger, not the snapshot this sheet opened
        // with. A vanished or flipped balance stops with words — recording a
        // stale amount is exactly the kind of thing that breaks trust.
        let net = liveNet
        let liveOwed = net < 0 ? -net : net
        let penny = Decimal(string: "0.01")!
        guard liveOwed >= penny else {
            viewModel.presentGuardMessage("Already settled — there's nothing left to record here.")
            return
        }
        guard (net < 0) == youOwe else {
            viewModel.presentGuardMessage("This balance changed direction since you opened the sheet — take a fresh look.")
            return
        }
        // Empty keypad = settle in full, meaning the live full amount.
        let amount = engine.isEmpty ? liveOwed : enteredAmount

        // ASK BEFORE FLIPPING THE DEBT. The view model clamps to what is
        // owed unless overpayment is explicitly allowed, so without this the
        // surplus would simply be dropped. Confirming here keeps "no change,
        // take 500" possible while making a mistyped amount impossible to
        // record by accident.
        if amount > liveOwed + penny {
            pendingOverpayment = (amount: amount, owed: liveOwed)
            return
        }

        submit(amount: amount, allowingOverpayment: false)
    }

    private func submit(amount: Decimal, allowingOverpayment: Bool) {
        let net = liveNet
        let effectiveOwed = net < 0 ? -net : net
        isSubmitting = true
        Task {
            let success: Bool
            if let groupId {
                // Group-scoped: the shown balance is this group's ledger, so
                // the payment is recorded straight into it.
                success = await viewModel.recordSettlement(
                    userId: userId,
                    fromUid: youOwe ? userId : balance.friendUid,
                    toUid: youOwe ? balance.friendUid : userId,
                    amount: amount,
                    currency: balanceCode,
                    groupId: groupId
                )
            } else {
                // Friend-level: allocated across the group and non-group
                // ledgers this debt actually lives in.
                success = await viewModel.settleWithFriend(
                    userId: userId,
                    friendUid: balance.friendUid,
                    amount: amount,
                    currency: balanceCode,
                    allowingOverpayment: allowingOverpayment
                )
            }
            isSubmitting = false
            if success {
                HapticFeedback.success()
                // Outcome: remainder, exact clear, or an overpay that flips
                // the direction of the debt.
                let remaining = effectiveOwed - amount
                let partial = remaining >= Decimal(string: "0.01")!
                let flipped = remaining <= Decimal(string: "-0.01")!
                let outcome: String
                if partial {
                    let remainingText = CurrencyFormatter.format(remaining, currencyCode: balanceCode)
                    outcome = youOwe ? "You still owe \(remainingText)" : "\(remainingText) still owed to you"
                } else if flipped {
                    let surplusText = CurrencyFormatter.format(-remaining, currencyCode: balanceCode)
                    outcome = youOwe
                        ? "\(balance.displayName) now owes you \(surplusText)"
                        : "You now owe \(balance.displayName) \(surplusText)"
                } else {
                    outcome = "You're now settled up"
                }
                let receipt = SettlementReceiptPresentation(
                    fromName: youOwe ? "You" : balance.displayName,
                    toName: youOwe ? balance.displayName : "you",
                    fromPhotoURL: viewModel.photoURL(for: youOwe ? userId : balance.friendUid),
                    toPhotoURL: viewModel.photoURL(for: youOwe ? balance.friendUid : userId),
                    amount: amount,
                    currencyCode: balanceCode,
                    date: Date(),
                    context: viewModel.settlements.first.map { viewModel.isPendingSync($0.id) } == true
                        ? "Saved on this device — will sync"
                        : receiptContext,
                    outcome: outcome,
                    isPartial: partial
                )
                withAnimation(SpendWiseAnimation.spring) {
                    settlementReceipt = receipt
                }
                try? await Task.sleep(nanoseconds: 1_350_000_000)
                onSettled()
                dismiss()
            }
        }
    }

    /// Money-direction tint: orange when paying out, green when receiving.
    private var settleTint: Color {
        youOwe ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen
    }

    private var receiptContext: String {
        if let groupId, let groupName = viewModel.groupName(for: groupId) {
            return "Cleared in \(groupName)"
        }
        return "Saved between friends"
    }
}
#endif

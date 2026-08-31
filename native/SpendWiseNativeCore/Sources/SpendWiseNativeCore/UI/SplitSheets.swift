#if canImport(SwiftUI)
import SwiftUI

// MARK: - AddSplitExpenseSheet
//
// The split composer, redesigned around one idea: THE PARTICIPANT LIST IS
// THE SPLIT. Three zones, top to bottom:
//
//   1. Money    — currency, amount, description (the hero).
//   2. People   — avatar strip; tap toggles who's in.
//   3. The deal — one card: who paid, how it divides, and each person's
//                 live share. Non-equal methods edit shares in place, so
//                 there is no separate "preview" — what you see is what
//                 saves. A consequence line below the card restates the
//                 outcome in plain words ("2 people will owe you ₹1,333").
//
// Non-equal methods resolve to explicit per-person `splitAmounts` before
// save (see SplitAllocationCalculator) — the schema doesn't change.

/// Prefill for the personal↔Split bridge ("Split this" on a personal
/// expense row): the money part of the composer arrives already filled.
public struct SplitPrefill: Equatable, Sendable {
    public let description: String
    public let amount: Decimal
    public let currency: String

    public init(description: String, amount: Decimal, currency: String) {
        self.description = description
        self.amount = amount
        self.currency = currency
    }
}

/// Public entry point for the personal↔Split bridge: the split composer,
/// pre-filled from a personal expense, reporting (your share, split id)
/// back on save so the host can link them onto the source expense.
public struct SplitBridgeComposerSheet: View {
    private let viewModel: SplitViewModel
    private let userId: String
    private let currencyCode: String
    private let prefill: SplitPrefill
    private let onAdded: () -> Void
    private let onSplitCreated: (Decimal, String) -> Void

    public init(
        viewModel: SplitViewModel,
        userId: String,
        currencyCode: String,
        prefill: SplitPrefill,
        onAdded: @escaping () -> Void = {},
        onSplitCreated: @escaping (Decimal, String) -> Void
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.prefill = prefill
        self.onAdded = onAdded
        self.onSplitCreated = onSplitCreated
    }

    public var body: some View {
        AddSplitExpenseSheet(
            viewModel: viewModel,
            userId: userId,
            currencyCode: currencyCode,
            prefill: prefill,
            onAdded: onAdded,
            onSplitCreated: onSplitCreated
        )
    }
}

/// Public face of the composer for hosts outside the package: a new expense
/// scoped to a group. Trip Mode's quick add rides this.
public struct GroupExpenseComposerSheet: View {
    private let viewModel: SplitViewModel
    private let userId: String
    private let currencyCode: String
    private let group: SplitGroup
    private let onAdded: () -> Void

    public init(
        viewModel: SplitViewModel,
        userId: String,
        currencyCode: String,
        group: SplitGroup,
        onAdded: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.group = group
        self.onAdded = onAdded
    }

    public var body: some View {
        AddSplitExpenseSheet(
            viewModel: viewModel,
            userId: userId,
            currencyCode: currencyCode,
            group: group,
            onAdded: onAdded
        )
    }
}

struct AddSplitExpenseSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: SplitViewModel
    let userId: String
    let currencyCode: String
    /// When set, the expense is scoped to this group: members come from the
    /// group roster (preselected) and the expense carries the groupId.
    var group: SplitGroup? = nil
    /// When set, the sheet edits this expense in place instead of creating a
    /// new one — fields are pre-populated from it and submit calls
    /// `viewModel.updateExpense` instead of `addExpense`.
    var editingExpense: SplitExpense? = nil
    /// The personal↔Split bridge: opens the composer pre-filled from a
    /// personal expense ("Split this" on an Activity row).
    var prefill: SplitPrefill? = nil
    var onAdded: () -> Void = {}
    /// Bridge callback, fired after a NEW split saves: (your share, the
    /// created split expense id) — the host links these back onto the
    /// personal expense so budgets count the share.
    var onSplitCreated: ((Decimal, String) -> Void)? = nil

    private var isEditing: Bool { editingExpense != nil }

    // MARK: Form state

    @State private var descriptionText = ""
    @State private var amountText = ""
    @State private var paidBy: String = ""
    @State private var showPayerPicker = false
    @State private var selectedFriends: Set<String> = []
    @State private var didSeedGroupMembers = false
    @State private var isSubmitting = false
    @State private var expenseMoment: SplitExpenseMomentPresentation?
    /// Expense currency (defaults to the group's, else the screen currency).
    @State private var selectedCurrency = ""
    /// Frozen rate text, shown only when the expense currency differs from the
    /// ledger's settlement currency.
    @State private var rateText = ""
    /// How the amount divides between participants.
    @State private var splitMethod: SplitMethod = .equally
    /// Per-person raw text for the exact-amounts method, keyed by uid.
    @State private var exactTexts: [String: String] = [:]
    /// Per-person raw text for the percentages method, keyed by uid.
    @State private var percentTexts: [String: String] = [:]
    /// Per-person share counts ("2x") for the shares method, keyed by uid.
    /// Missing entries default to 1 so new participants join at one share.
    @State private var shareCounts: [String: Int] = [:]

    @FocusState private var amountFocused: Bool

    private var amount: Decimal? {
        Decimal(moneyInput: amountText)
    }

    // MARK: Currency

    /// The currency this expense is entered in.
    private var effectiveCurrency: String {
        selectedCurrency.isEmpty ? (group?.currency ?? currencyCode) : selectedCurrency
    }

    /// The ledger settles in the group's currency; ad-hoc splits settle in the
    /// expense's own currency (no forced conversion).
    private var settlementCurrency: String {
        if let group, let groupCurrency = group.currency, !groupCurrency.isEmpty {
            return groupCurrency
        }
        return effectiveCurrency
    }

    /// A rate is needed only when the entered currency differs from the
    /// settlement currency (a group whose currency differs from this expense).
    private var needsRate: Bool {
        settlementCurrency.caseInsensitiveCompare(effectiveCurrency) != .orderedSame
    }

    private var enteredRate: Decimal? {
        Decimal(moneyInput: rateText)
    }

    /// Full currency catalog, with the active/group/app currency guaranteed
    /// present even if it's an uncatalogued code.
    private var currencyItems: [CurrencyItem] {
        var items = SupportedCurrencies.all
        for code in [effectiveCurrency, group?.currency ?? "", currencyCode] where !code.isEmpty {
            if !items.contains(where: { $0.code.caseInsensitiveCompare(code) == .orderedSame }) {
                items.insert(CurrencyItem(code: code, name: code, flag: "💱"), at: 0)
            }
        }
        return items
    }

    /// Flag + code for the compact picker label.
    private var currencyLabelText: String {
        if let item = SupportedCurrencies.item(for: effectiveCurrency) {
            return "\(item.flag) \(item.code)"
        }
        return effectiveCurrency
    }

    // MARK: People

    /// Pickable people: group roster (minus you) when group-scoped, else friends.
    private var pickableMembers: [SplitFriend] {
        if let group {
            return group.memberUids
                .filter { $0 != userId }
                .map { uid in
                    SplitFriend(
                        friendUid: uid,
                        displayName: groupMemberName(uid),
                        email: ""
                    )
                }
        }
        return viewModel.acceptedFriends
    }

    private var participants: [String] {
        [userId] + pickableMembers.map(\.friendUid).filter { selectedFriends.contains($0) }
    }

    private var canSubmit: Bool {
        !descriptionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (amount ?? 0) > 0
            && !selectedFriends.isEmpty
            && isSplitConfigurationValid
    }

    // MARK: Split resolution

    /// Parsed exact amounts for current participants (unentered → 0).
    private var exactAssignments: [String: Decimal] {
        participants.reduce(into: [:]) { result, uid in
            result[uid] = Decimal(moneyInput: (exactTexts[uid] ?? "")) ?? 0
        }
    }

    /// Parsed percentages for current participants (unentered → 0).
    private var percentAssignments: [String: Decimal] {
        participants.reduce(into: [:]) { result, uid in
            result[uid] = Decimal(moneyInput: (percentTexts[uid] ?? "")) ?? 0
        }
    }

    /// Share counts for current participants (unentered → 1).
    private var shareAssignments: [String: Int] {
        participants.reduce(into: [:]) { result, uid in
            result[uid] = shareCounts[uid] ?? 1
        }
    }

    /// The per-person amounts the current method produces, or nil while the
    /// inputs don't resolve (percentages ≠ 100, amounts ≠ total, …).
    /// `.equally` returns nil on purpose — the view model computes equal
    /// splits itself when given an empty dictionary.
    private var customSplits: [String: Decimal]? {
        guard splitMethod != .equally, let amount, amount > 0, participants.count >= 2 else { return nil }
        switch splitMethod {
        case .equally:
            return nil
        case .amounts:
            // Absorb sub-cent entry noise into the payer so the saved shares
            // sum EXACTLY to the total. The rule lives in
            // `SplitAllocationCalculator.settled` so every caller gets it —
            // it used to be written out here and nowhere else, which meant
            // the calculator's own API happily accepted a penny-short
            // assignment that no test covered.
            return SplitAllocationCalculator.settled(
                total: amount, assigned: exactAssignments, payer: paidBy,
                currencyCode: effectiveCurrency
            )
        case .percentages:
            return SplitAllocationCalculator.fromPercentages(
                amount: amount, percentages: percentAssignments, payer: paidBy,
                currencyCode: effectiveCurrency
            )
        case .shares:
            return SplitAllocationCalculator.fromShares(
                amount: amount, shares: shareAssignments, payer: paidBy,
                currencyCode: effectiveCurrency
            )
        }
    }

    private var isSplitConfigurationValid: Bool {
        splitMethod == .equally || customSplits != nil
    }

    /// What each row's trailing amount displays. Equal mode always resolves;
    /// custom modes resolve only while their inputs balance.
    private var displaySplits: [String: Decimal]? {
        if splitMethod == .equally {
            guard let amount, amount > 0, participants.count >= 2 else { return nil }
            return SplitExpense.equalSplit(
                amount: amount, participants: participants, payer: paidBy,
                currencyCode: effectiveCurrency
            )
        }
        return customSplits
    }

    /// Live progress line under the split rows: what's assigned, what's
    /// left, whether it balances.
    private var splitStatus: (text: String, isValid: Bool)? {
        guard splitMethod != .equally, let amount, amount > 0 else { return nil }
        switch splitMethod {
        case .equally:
            return nil
        case .amounts:
            let remaining = SplitAllocationCalculator.remainingAmount(total: amount, assigned: exactAssignments)
            if abs(remaining) <= SplitAllocationCalculator.tolerance(for: effectiveCurrency) {
                return ("All assigned", true)
            }
            if remaining > 0 {
                return ("\(CurrencyFormatter.format(remaining, currencyCode: effectiveCurrency)) left to assign", false)
            }
            return ("\(CurrencyFormatter.format(-remaining, currencyCode: effectiveCurrency)) over the total", false)
        case .percentages:
            let total = percentAssignments.values.reduce(Decimal(0), +)
            if abs(total - 100) <= SplitAllocationCalculator.percentageTolerance {
                return ("100% assigned", true)
            }
            let formatted = NSDecimalNumber(decimal: total).stringValue
            return ("\(formatted)% of 100% assigned", false)
        case .shares:
            let totalShares = shareAssignments.values.reduce(0, +)
            guard totalShares > 0 else { return ("Give at least one share", false) }
            var perShare = amount / Decimal(totalShares)
            var rounded = Decimal()
            NSDecimalRound(&rounded, &perShare, 2, .plain)
            let sharesLabel = totalShares == 1 ? "1 share" : "\(totalShares) shares"
            return ("\(sharesLabel) · \(CurrencyFormatter.format(rounded, currencyCode: effectiveCurrency)) per share", true)
        }
    }

    /// The outcome in one human sentence — the line people actually care
    /// about. Green when money flows to you, orange when it flows away.
    private var consequence: (text: String, tint: Color)? {
        guard let amount, amount > 0, participants.count >= 2,
              let splits = displaySplits else { return nil }
        if paidBy == userId {
            let owers = participants.filter { $0 != userId && (splits[$0] ?? 0) > 0 }
            guard !owers.isEmpty else { return nil }
            if owers.count == 1, let other = owers.first {
                let share = CurrencyFormatter.format(splits[other] ?? 0, currencyCode: effectiveCurrency)
                return ("\(firstName(groupMemberName(other))) will owe you \(share)", SpendWiseColors.accentGreen)
            }
            let total = owers.reduce(Decimal(0)) { $0 + (splits[$1] ?? 0) }
            return ("\(owers.count) people will owe you \(CurrencyFormatter.format(total, currencyCode: effectiveCurrency))", SpendWiseColors.accentGreen)
        }
        let myShare = splits[userId] ?? 0
        let payerName = firstName(groupMemberName(paidBy))
        guard myShare > 0 else {
            return ("\(payerName) covered you — you owe nothing", SpendWiseColors.textTertiary)
        }
        return ("You'll owe \(payerName) \(CurrencyFormatter.format(myShare, currencyCode: effectiveCurrency))", SpendWiseColors.accentOrange)
    }

    // MARK: - Body

    var body: some View {
        NavigationStack {
            ZStack {
                ScrollView {
                    VStack(spacing: SpendWiseSpacing.xl) {
                        // Money first, words second — a composer, not a form.
                        amountHero

                        withSection

                        if participants.count >= 2 {
                            splitCard

                            if let consequence {
                                Text(consequence.text)
                                    .font(SpendWiseFont.caption.weight(.semibold))
                                    .foregroundStyle(consequence.tint)
                                    .frame(maxWidth: .infinity)
                                    .contentTransition(.numericText())
                                    .transition(.opacity.combined(with: .move(edge: .top)))
                            }
                        } else if !pickableMembers.isEmpty {
                            Text("Tap the people this was shared with.")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                                .frame(maxWidth: .infinity)
                        }

                        if needsRate {
                            rateSection
                        }

                        if let error = viewModel.errorMessage {
                            ScreenErrorBanner(error)
                        }

                        PrimaryButton(submitLabel, isLoading: isSubmitting, isEnabled: canSubmit) {
                            submit()
                        }
                    }
                    .padding(SpendWiseSpacing.xl)
                    .animation(SpendWiseAnimation.standard, value: splitMethod)
                    .animation(SpendWiseAnimation.standard, value: selectedFriends)
                }
                .scrollDismissesKeyboard(.interactively)

                if let expenseMoment {
                    SplitExpenseMomentOverlay(moment: expenseMoment)
                        .zIndex(20)
                }
            }
            .spendWiseScreenBackground()
            .navigationTitle(isEditing ? "Edit Expense" : (group.map { "Split in \($0.name)" } ?? "Split Expense"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .disabled(expenseMoment != nil)
                }
            }
            .onAppear(perform: seedInitialState)
        }
    }

    private func seedInitialState() {
        if let editingExpense, !didSeedGroupMembers {
            // Editing: hydrate every field from the existing expense
            // instead of the create-mode defaults below.
            didSeedGroupMembers = true
            descriptionText = editingExpense.description
            amountText = NSDecimalNumber(decimal: editingExpense.amount).stringValue
            paidBy = editingExpense.paidBy
            selectedFriends = Set(editingExpense.participants.filter { $0 != userId })
            selectedCurrency = editingExpense.currency
            if let rate = editingExpense.fxRateToSettlement, rate > 0, rate != 1 {
                rateText = NSDecimalNumber(decimal: rate).stringValue
            }
            // Detect a custom split: if the saved shares differ from a
            // straight equal split, open in Amounts mode with each
            // person's exact share pre-filled for editing.
            let equal = SplitExpense.equalSplit(
                amount: editingExpense.amount,
                participants: editingExpense.participants,
                payer: editingExpense.paidBy,
                // The expense's OWN currency, not the sheet's: this compares
                // against shares that were computed when the bill was created.
                currencyCode: editingExpense.currency
            )
            if editingExpense.splitAmounts != equal {
                splitMethod = .amounts
                exactTexts = editingExpense.splitAmounts.mapValues {
                    NSDecimalNumber(decimal: $0).stringValue
                }
            }
            return
        }
        if paidBy.isEmpty { paidBy = userId }
        if selectedCurrency.isEmpty { selectedCurrency = group?.currency ?? currencyCode }
        // Group expenses default to "everyone's in".
        if let group, !didSeedGroupMembers {
            didSeedGroupMembers = true
            selectedFriends = Set(group.memberUids.filter { $0 != userId })
        }
        // Bridge prefill: the money part is already known from the personal
        // expense — the user only picks WHO.
        if let prefill, amountText.isEmpty, descriptionText.isEmpty {
            descriptionText = prefill.description
            amountText = NSDecimalNumber(decimal: prefill.amount).stringValue
            if !prefill.currency.isEmpty { selectedCurrency = prefill.currency }
            // Focus the people step, not the amount — it's filled.
            amountFocused = false
            return
        }
        amountFocused = true
    }

    /// "Split $48.00 · 3 people" — the button restates the deal.
    private var submitLabel: String {
        if isEditing { return "Save Changes" }
        guard let amount, amount > 0, participants.count >= 2 else { return "Split Expense" }
        return "Split \(CurrencyFormatter.format(amount, currencyCode: effectiveCurrency)) · \(participants.count) people"
    }

    // MARK: - Zone 1: Money

    /// Bridge mode locks the currency: the share written back onto the
    /// personal expense must be in THAT expense's currency, or budget math
    /// would silently mix currencies (₹2,000 dinner split as $25 → "₹8").
    private var isCurrencyLocked: Bool {
        prefill != nil && !isEditing
    }

    private var amountHero: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            // Currency picker — multicurrency happens at the expense level, so
            // each expense can be entered in its own currency.
            if isCurrencyLocked {
                Text(currencyLabelText)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .accessibilityLabel("Currency, \(effectiveCurrency), fixed by the expense being split")
            } else {
                Menu {
                    ForEach(currencyItems) { item in
                        Button {
                            selectedCurrency = item.code
                        } label: {
                            if item.code == effectiveCurrency {
                                Label("\(item.flag) \(item.code) — \(item.name)", systemImage: "checkmark")
                            } else {
                                Text("\(item.flag) \(item.code) — \(item.name)")
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(currencyLabelText)
                        Image(systemName: "chevron.down")
                            .font(SpendWiseFont.scaled(size: 9, weight: .bold))
                    }
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.accentBlue)
                }
                .accessibilityLabel("Currency, \(effectiveCurrency)")
            }

            TextField("0.00", text: $amountText)
                .focused($amountFocused)
                .font(SpendWiseFont.largeTitle)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .tint(SpendWiseColors.accentBlue)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.7)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .accessibilityLabel("Amount in \(effectiveCurrency)")

            TextField("What was it for?", text: $descriptionText)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .tint(SpendWiseColors.accentBlue)
                .multilineTextAlignment(.center)
        }
        .padding(.vertical, SpendWiseSpacing.lg)
    }

    // MARK: - Zone 2: People

    private var withSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            SheetSectionLabel("With")

            if pickableMembers.isEmpty {
                Text("Add friends first — they'll appear here.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SpendWiseSpacing.md) {
                        // You're always in.
                        memberChip(uid: userId, label: "You", isOn: true) {}
                        ForEach(pickableMembers) { member in
                            memberChip(
                                uid: member.friendUid,
                                label: firstName(member.displayName),
                                isOn: selectedFriends.contains(member.friendUid)
                            ) {
                                if selectedFriends.contains(member.friendUid) {
                                    selectedFriends.remove(member.friendUid)
                                    if paidBy == member.friendUid { paidBy = userId }
                                } else {
                                    selectedFriends.insert(member.friendUid)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
    }

    /// Face-first person chip: avatar with a selection ring and checkmark.
    private func memberChip(
        uid: String,
        label: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.spring) { action() }
        } label: {
            VStack(spacing: 5) {
                ZStack(alignment: .bottomTrailing) {
                    SplitAvatarView(name: chipName(uid), photoURL: viewModel.photoURL(for: uid), size: 48)
                        .overlay(
                            Circle().strokeBorder(
                                isOn ? SpendWiseColors.accentBlue : Color.clear,
                                lineWidth: 2
                            )
                        )
                        .opacity(isOn ? 1 : 0.45)

                    if isOn {
                        Image(systemName: "checkmark.circle.fill")
                            .font(SpendWiseFont.scaled(size: 14, weight: .bold))
                            .foregroundStyle(SpendWiseColors.accentBlue)
                            .padding(1)
                            .background(Circle().fill(SpendWiseColors.background))
                    }
                }

                Text(label)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(isOn ? SpendWiseColors.textPrimary : SpendWiseColors.textTertiary)
                    .lineLimit(1)
            }
            .frame(minWidth: 56)
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("\(label)\(isOn ? ", included" : ", not included")")
        .accessibilityHint(uid == userId ? "You're always included" : "Toggles whether \(label) is part of this split")
    }

    // MARK: - Zone 3: The deal

    /// Who paid, how it divides, and each person's live share — one card,
    /// no separate preview.
    private var splitCard: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            SheetSectionLabel("The Split")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.md) {
                    HStack {
                        Text("Paid by")
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                        Spacer(minLength: 0)
                        payerControl
                    }

                    if showPayerPicker {
                        payerChipRow
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    SegmentedControl(
                        selection: $splitMethod,
                        segments: SplitMethod.allCases.map { .init(id: $0, label: $0.label) }
                    )

                    Divider().overlay(SpendWiseColors.separator)

                    VStack(spacing: SpendWiseSpacing.sm) {
                        ForEach(participants, id: \.self) { uid in
                            participantRow(uid)
                        }
                    }

                    if let status = splitStatus {
                        Divider().overlay(SpendWiseColors.separator)
                        HStack(spacing: 6) {
                            Image(systemName: status.isValid ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                                .foregroundStyle(status.isValid ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)
                            Text(status.text)
                                .font(SpendWiseFont.caption.weight(.semibold))
                                .foregroundStyle(status.isValid ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)
                                .contentTransition(.numericText())
                            Spacer(minLength: 0)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    /// Payer switcher. A plain SwiftUI toggle + inline chip row instead of
    /// a `Menu`: the UIKit menu bridge inside this scroll view (which also
    /// dismisses the keyboard interactively) swallowed and delayed taps —
    /// the classic Menu-in-ScrollView glitch. Chips are deterministic,
    /// animate with the app's grammar, and never fight the scroll gesture.
    private var payerControl: some View {
        Button {
            HapticFeedback.light()
            withAnimation(SpendWiseAnimation.snappy) {
                showPayerPicker.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                SplitAvatarView(name: chipName(paidBy.isEmpty ? userId : paidBy), photoURL: viewModel.photoURL(for: paidBy), size: 20)
                Text(paidBy == userId || paidBy.isEmpty ? "You" : firstName(groupMemberName(paidBy)))
                    .font(SpendWiseFont.callout.weight(.semibold))
                    .contentTransition(.opacity)
                Image(systemName: "chevron.down")
                    .font(SpendWiseFont.scaled(size: 9, weight: .bold))
                    .rotationEffect(.degrees(showPayerPicker ? 180 : 0))
            }
            .foregroundStyle(SpendWiseColors.accentBlue)
            .contentShape(Rectangle())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("Paid by \(paidBy == userId ? "you" : groupMemberName(paidBy))")
        .accessibilityHint(showPayerPicker ? "Hides the payer choices" : "Choose who paid this bill")
    }

    private var payerChipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SpendWiseSpacing.sm) {
                ForEach(participants, id: \.self) { uid in
                    payerChip(uid)
                }
            }
        }
    }

    private func payerChip(_ uid: String) -> some View {
        let isSelected = uid == paidBy

        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.snappy) {
                paidBy = uid
                showPayerPicker = false
            }
        } label: {
            HStack(spacing: 6) {
                SplitAvatarView(name: chipName(uid), photoURL: viewModel.photoURL(for: uid), size: 22)
                Text(uid == userId ? "You" : firstName(groupMemberName(uid)))
                    .font(SpendWiseFont.scaled(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? SpendWiseColors.accentBlue : SpendWiseColors.textSecondary)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(SpendWiseFont.scaled(size: 10, weight: .bold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(isSelected ? SpendWiseColors.accentBlue.opacity(0.12) : SpendWiseColors.surface)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? SpendWiseColors.accentBlue.opacity(0.4) : SpendWiseColors.surfaceBorder,
                    lineWidth: isSelected ? 1.2 : 0.5
                )
            )
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("\(uid == userId ? "You" : groupMemberName(uid))\(isSelected ? ", paid" : "")")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// One person, one row: identity on the left, their live share (or its
    /// editor) on the right.
    private func participantRow(_ uid: String) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            SplitAvatarView(name: chipName(uid), photoURL: viewModel.photoURL(for: uid), size: 28)

            Text(uid == userId ? "You" : firstName(groupMemberName(uid)))
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)

            if uid == paidBy {
                Text("paid")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.accentGreen)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(SpendWiseColors.accentGreen.opacity(0.12))
                    .clipShape(Capsule())
            }

            Spacer(minLength: SpendWiseSpacing.md)

            switch splitMethod {
            case .equally:
                Text(rowShareText(uid))
                    .font(SpendWiseFont.callout.monospacedDigit().weight(.semibold))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
            case .amounts:
                splitValueField(
                    text: exactBinding(uid),
                    placeholder: "0.00",
                    prefix: CurrencyFormatter.symbol(for: effectiveCurrency),
                    accessibilityLabel: "Amount for \(chipName(uid))"
                )
            case .percentages:
                VStack(alignment: .trailing, spacing: 3) {
                    splitValueField(
                        text: percentBinding(uid),
                        placeholder: "0",
                        suffix: "%",
                        accessibilityLabel: "Percentage for \(chipName(uid))"
                    )
                    Text(rowShareText(uid))
                        .font(SpendWiseFont.label.monospacedDigit())
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .contentTransition(.numericText())
                }
            case .shares:
                VStack(alignment: .trailing, spacing: 3) {
                    shareStepper(uid)
                    Text(rowShareText(uid))
                        .font(SpendWiseFont.label.monospacedDigit())
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .contentTransition(.numericText())
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// A row's live share, or an em dash while the inputs don't resolve.
    private func rowShareText(_ uid: String) -> String {
        guard let splits = displaySplits, let share = splits[uid] else { return "—" }
        return CurrencyFormatter.format(share, currencyCode: effectiveCurrency)
    }

    /// Small right-aligned numeric field with an optional currency/percent
    /// affix, shared by the amounts and percentages editors.
    private func splitValueField(
        text: Binding<String>,
        placeholder: String,
        prefix: String? = nil,
        suffix: String? = nil,
        accessibilityLabel: String
    ) -> some View {
        HStack(spacing: 4) {
            if let prefix {
                Text(prefix)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            TextField(placeholder, text: text)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .font(SpendWiseFont.callout.monospacedDigit())
                .foregroundStyle(SpendWiseColors.textPrimary)
                .tint(SpendWiseColors.accentBlue)
                .multilineTextAlignment(.trailing)
                .frame(width: 76)
                .accessibilityLabel(accessibilityLabel)
            if let suffix {
                Text(suffix)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(SpendWiseColors.surfaceActive)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    /// −/+ stepper for share counts. 0 shares keeps someone on the expense
    /// (they were there) while owing nothing.
    private func shareStepper(_ uid: String) -> some View {
        let count = shareCounts[uid] ?? 1
        return HStack(spacing: SpendWiseSpacing.sm) {
            Button {
                HapticFeedback.selection()
                shareCounts[uid] = max(0, count - 1)
            } label: {
                Image(systemName: "minus.circle.fill")
                    .font(SpendWiseFont.scaled(size: 22))
                    .foregroundStyle(count > 0 ? SpendWiseColors.textSecondary : SpendWiseColors.textTertiary.opacity(0.4))
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(count == 0)
            .accessibilityLabel("Fewer shares for \(chipName(uid))")

            Text("\(count)×")
                .font(SpendWiseFont.callout.monospacedDigit().weight(.semibold))
                .foregroundStyle(count == 0 ? SpendWiseColors.textTertiary : SpendWiseColors.textPrimary)
                .frame(minWidth: 30)
                .contentTransition(.numericText())

            Button {
                HapticFeedback.selection()
                shareCounts[uid] = count + 1
            } label: {
                Image(systemName: "plus.circle.fill")
                    .font(SpendWiseFont.scaled(size: 22))
                    .foregroundStyle(SpendWiseColors.accentBlue)
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("More shares for \(chipName(uid))")
        }
        .accessibilityElement(children: .contain)
        .accessibilityValue("\(count) shares")
    }

    private func exactBinding(_ uid: String) -> Binding<String> {
        Binding(
            get: { exactTexts[uid] ?? "" },
            set: { exactTexts[uid] = $0 }
        )
    }

    private func percentBinding(_ uid: String) -> Binding<String> {
        Binding(
            get: { percentTexts[uid] ?? "" },
            set: { percentTexts[uid] = $0 }
        )
    }

    // MARK: - Rate

    /// Frozen exchange rate, shown only when the expense currency differs from
    /// the group's settlement currency. The original amount is always kept;
    /// this rate just converts shares for the group's balance math.
    private var rateSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            SheetSectionLabel("Exchange Rate")
            HStack(spacing: SpendWiseSpacing.sm) {
                Text("1 \(effectiveCurrency) =")
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                TextField("rate", text: $rateText)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(SpendWiseColors.accentBlue)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 120)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
                    .background(SpendWiseColors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                Text(settlementCurrency)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
            Text("Frozen with this expense — \(settlementCurrency) balances use it. The original \(effectiveCurrency) amount is kept either way.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Helpers

    private func chipName(_ uid: String) -> String {
        groupMemberName(uid)
    }

    private func groupMemberName(_ uid: String) -> String {
        viewModel.displayName(for: uid, currentUserId: userId)
    }

    private func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    // MARK: - Submit

    private func submit() {
        guard let amount, !isSubmitting else { return }
        // Empty dictionary = "split equally" to the view model; non-equal
        // methods must have resolved to explicit per-person amounts by now.
        let splits = customSplits ?? [:]
        guard splitMethod == .equally || !splits.isEmpty else { return }
        isSubmitting = true
        Task {
            let success: Bool
            if let editingExpense {
                success = await viewModel.updateExpense(
                    userId: userId,
                    expenseId: editingExpense.id,
                    description: descriptionText,
                    amount: amount,
                    currency: effectiveCurrency,
                    paidBy: paidBy,
                    participants: participants,
                    splits: splits,
                    groupId: group?.id,
                    exchangeRate: needsRate ? enteredRate : nil
                )
            } else {
                success = await viewModel.addExpense(
                    userId: userId,
                    description: descriptionText,
                    amount: amount,
                    currency: effectiveCurrency,
                    paidBy: paidBy,
                    participants: participants,
                    splits: splits,
                    groupId: group?.id,
                    exchangeRate: needsRate ? enteredRate : nil
                )
            }
            isSubmitting = false
            if success {
                HapticFeedback.success()
                // Edits skip the celebratory moment overlay — it's an
                // update, not a new "saved!" milestone — and dismiss right away.
                if isEditing {
                    onAdded()
                    dismiss()
                    return
                }
                // Bridge: report your share + the created record's id so the
                // host can link the source personal expense. `addExpense`
                // inserts the new record at index 0.
                if let onSplitCreated, let created = viewModel.expenses.first {
                    let myShare = displaySplits?[userId] ?? 0
                    onSplitCreated(myShare, created.id)
                }
                // The printed receipt: itemized share lines (payer first),
                // and your side of the bill — built here so the ticket has
                // real content, not just a total.
                let resolved = displaySplits ?? [:]
                let ordered = participants.sorted { lhs, rhs in
                    if (lhs == paidBy) != (rhs == paidBy) { return lhs == paidBy }
                    return (resolved[lhs] ?? 0) > (resolved[rhs] ?? 0)
                }
                let lines = ordered.map { uid in
                    SplitExpenseMomentPresentation.ShareLine(
                        id: uid,
                        name: uid == userId ? "You" : firstName(groupMemberName(uid)),
                        amount: resolved[uid] ?? 0,
                        isPayer: uid == paidBy,
                        isYou: uid == userId
                    )
                }
                var sideText: String?
                var sideTone = SplitExpenseMomentTone.neutral
                if paidBy == userId {
                    let othersOwe = amount - (resolved[userId] ?? 0)
                    if othersOwe > 0 {
                        sideText = "You get back \(CurrencyFormatter.format(othersOwe, currencyCode: effectiveCurrency))"
                        sideTone = .positive
                    }
                } else if participants.contains(userId), let myShare = resolved[userId], myShare > 0 {
                    sideText = "You owe \(firstName(groupMemberName(paidBy))) \(CurrencyFormatter.format(myShare, currencyCode: effectiveCurrency))"
                    sideTone = .warning
                }
                // Offline: the receipt still prints — the bill is REAL. The
                // context line carries the promise instead of an apology.
                let queuedOffline = viewModel.expenses.first.map { viewModel.isPendingSync($0.id) } ?? false
                let momentContext = queuedOffline
                    ? "Saved on this device — will sync"
                    : (group.map { "Added to \($0.name)" } ?? "Saved between friends")
                let moment = SplitExpenseMomentPresentation(
                    title: descriptionText.trimmingCharacters(in: .whitespacesAndNewlines),
                    paidByName: paidBy == userId ? "You" : firstName(groupMemberName(paidBy)),
                    amount: amount,
                    currencyCode: effectiveCurrency,
                    participantCount: participants.count,
                    date: Date(),
                    context: momentContext,
                    detail: sideText,
                    detailTone: sideTone,
                    shareLines: lines
                )
                withAnimation(SpendWiseAnimation.spring) {
                    expenseMoment = moment
                }
                // An itemized receipt earns a longer read than a bare total.
                try? await Task.sleep(nanoseconds: 1_900_000_000)
                onAdded()
                dismiss()
            }
        }
    }
}

// MARK: - AddFriendSheet
//
// Search-first: type a name or email, results appear live, one tap adds.

struct AddFriendSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: SplitViewModel
    let userId: String

    @State private var query = ""
    @State private var searchTask: Task<Void, Never>?
    @State private var addingUid: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    SheetHero(
                        icon: "person.badge.plus",
                        tint: SpendWiseColors.accentBlue,
                        title: "Add Friend",
                        subtitle: "Search by name or email, then send a request. You'll become friends once they accept."
                    )

                    HStack(spacing: SpendWiseSpacing.md) {
                        Image(systemName: "magnifyingglass")
                            .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                            .foregroundStyle(SpendWiseColors.textTertiary)

                        TextField("Name or email", text: $query)
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .tint(SpendWiseColors.accentBlue)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .onChange(of: query) { _, newValue in
                                searchTask?.cancel()
                                searchTask = Task {
                                    try? await Task.sleep(nanoseconds: 300_000_000)
                                    guard !Task.isCancelled else { return }
                                    await viewModel.searchUsers(userId: userId, query: newValue)
                                }
                            }

                        if viewModel.isSearching {
                            ProgressView()
                                .controlSize(.small)
                                .tint(SpendWiseColors.textTertiary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(SpendWiseColors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                            .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                    )

                    if let error = viewModel.errorMessage {
                        ScreenErrorBanner(error)
                    }

                    if !viewModel.searchResults.isEmpty {
                        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                            VStack(spacing: 2) {
                                ForEach(Array(viewModel.searchResults.enumerated()), id: \.element.id) { index, user in
                                    if index > 0 {
                                        Divider().overlay(SpendWiseColors.separator)
                                    }
                                    resultRow(user)
                                }
                            }
                        }
                    } else if query.trimmingCharacters(in: .whitespacesAndNewlines).count >= 2,
                              !viewModel.isSearching {
                        Text("No one found. Check the spelling, or ask them to sign up for SpendWise first.")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: SpendWiseSpacing.xxl)
                }
                .padding(SpendWiseSpacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .spendWiseScreenBackground()
            .navigationTitle("Add Friend")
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
            .onDisappear {
                viewModel.clearSearch()
            }
        }
    }

    private func resultRow(_ user: SplitFriend) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            SplitAvatarView(name: user.displayName, photoURL: user.photoURL, size: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(user.displayName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                // Email is no longer carried on public profiles; only render
                // it when present (e.g. legacy edges) so the row doesn't leave
                // an empty gap.
                if !user.email.isEmpty {
                    Text(user.email)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .lineLimit(1)
                }
            }

            Spacer()

            SecondaryButton(addingUid == user.friendUid ? "Sending…" : "Request", size: .compact) {
                guard addingUid == nil else { return }
                addingUid = user.friendUid
                Task {
                    let success = await viewModel.sendFriendRequest(userId: userId, friend: user)
                    addingUid = nil
                    if success {
                        HapticFeedback.success()
                    }
                }
            }
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }
}

#endif

#if canImport(SwiftUI)
import SwiftUI

// MARK: - FriendDetailView
//
// One person, one page: where you stand with them, the two actions that
// matter (Remind / Settle), and your shared history as a conversation.
//
//   Alex
//   Owes you $18.50
//   [Remind] [Settle]
//   History together → chat bubbles

struct FriendDetailView: View {

    @Bindable var viewModel: SplitViewModel
    let friend: SplitFriend
    let userId: String
    let currencyCode: String
    var toastManager: ToastManager? = nil

    @State private var settleTarget: FriendBalance?
    @State private var explanationTarget: BalanceExplanationPresentation?
    /// Set to open the split composer in edit mode for this expense.
    @State private var editingSplitExpense: SplitExpense? = nil

    /// Largest-magnitude balance with this friend (a friend may owe across
    /// several currencies; the hero/settle action use this one and the
    /// breakdown below lists the rest).
    private var balance: FriendBalance? {
        balances.first
    }

    private var balances: [FriendBalance] {
        viewModel.currencyBalances(with: friend.friendUid)
    }

    private var balanceSlices: [SplitViewModel.BalanceSlice] {
        viewModel.balanceBreakdown(with: friend.friendUid, currentUid: userId)
    }

    private var theyOwe: Bool { (balance?.netBalance ?? 0) > 0 }
    private var owedAmount: Decimal { abs(balance?.netBalance ?? 0) }
    /// Currency of the primary balance, falling back to the screen currency.
    private var balanceCode: String {
        let code = balance?.currency ?? ""
        return code.isEmpty ? currencyCode : code
    }

    var body: some View {
        // Pushed onto the tab's stack — back swipes home.
        Group {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    hero
                    actions
                    storyStrip
                    balanceBreakdownCard

                    let history = viewModel.friendActivity(friend.friendUid)
                    if !history.isEmpty {
                        historySection(history)
                    } else {
                        EmptyStateView(
                            icon: "person.2",
                            iconTint: SpendWiseColors.accentBlue,
                            title: "Nothing shared yet",
                            message: "Split your first expense with \(firstName) and it shows up here."
                        )
                        .padding(.top, SpendWiseSpacing.lg)
                    }

                    Spacer(minLength: SpendWiseSpacing.xxl)
                }
                .padding(.horizontal, SpendWiseLayout.screenMargin)
                .padding(.top, SpendWiseSpacing.lg)
            }
            .spendWiseScreenBackground()
            .navigationTitle(friend.displayName)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            #endif
            .sheet(item: $settleTarget) { target in
                SettleUpSheet(
                    viewModel: viewModel,
                    userId: userId,
                    balance: target,
                    currencyCode: currencyCode
                ) {
                    toastManager?.show("Settlement recorded", style: .success)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
            .sheet(item: $explanationTarget) { presentation in
                BalanceExplanationSheet(presentation: presentation)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
            }
            .sheet(item: $editingSplitExpense) { expense in
                AddSplitExpenseSheet(
                    viewModel: viewModel,
                    userId: userId,
                    currencyCode: currencyCode,
                    editingExpense: expense
                ) {
                    toastManager?.show("Expense updated", style: .success)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
        }
    }

    private var firstName: String {
        friend.displayName.split(separator: " ").first.map(String.init) ?? friend.displayName
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            SplitAvatarView(name: friend.displayName, photoURL: friend.photoURL, size: 64)

            Text(friend.displayName)
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            let balances = viewModel.currencyBalances(with: friend.friendUid)
            if balances.isEmpty {
                Text("All settled up")
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            } else {
                // Each currency you owe / are owed, shown with equal weight and
                // a separator — balances are never blended across currencies.
                VStack(spacing: SpendWiseSpacing.sm) {
                    ForEach(balances.indices, id: \.self) { index in
                        if index > 0 {
                            Divider().overlay(SpendWiseColors.separator)
                                .background(SpendWiseColors.separator)
                                .padding(.horizontal, SpendWiseSpacing.xxl)
                        }
                        let currencyBalance = balances[index]
                        let owed = currencyBalance.netBalance > 0
                        let code = currencyBalance.currency.isEmpty ? currencyCode : currencyBalance.currency
                        Text("\(owed ? "Owes you" : "You owe") \(CurrencyFormatter.format(abs(currencyBalance.netBalance), currencyCode: code))")
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(owed ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Your story

    /// The friendship as numbers with warmth: how much life you've split,
    /// across how many moments and rooms, since when. This is what makes
    /// the page about a PERSON instead of a balance.
    @ViewBuilder
    private var storyStrip: some View {
        let story = FriendshipStoryCalculator.story(
            userId: userId,
            friendUid: friend.friendUid,
            expenses: viewModel.expenses,
            settlements: viewModel.settlements,
            groups: viewModel.groups,
            fallbackCurrency: currencyCode
        )

        if !story.isEmpty {
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                HStack(spacing: 0) {
                    if let dominant = story.dominantTotal, dominant.total > 0 {
                        storyColumn(
                            value: CurrencyFormatter.format(dominant.total, currencyCode: dominant.currency),
                            label: "split together"
                        )
                        storyDivider
                    }

                    storyColumn(
                        value: "\(story.sharedExpenseCount + story.settlementCount)",
                        label: story.sharedExpenseCount + story.settlementCount == 1 ? "moment" : "moments"
                    )

                    if story.sharedGroupCount > 0 {
                        storyDivider
                        storyColumn(
                            value: "\(story.sharedGroupCount)",
                            label: story.sharedGroupCount == 1 ? "group" : "groups"
                        )
                    }

                    if let since = story.firstSharedDate {
                        storyDivider
                        storyColumn(
                            value: since.formatted(.dateTime.month(.abbreviated).year()),
                            label: "since"
                        )
                    }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(storyAccessibilityLabel(story))
        }
    }

    private func storyColumn(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(SpendWiseFont.callout.monospacedDigit().weight(.bold))
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var storyDivider: some View {
        Rectangle()
            .fill(SpendWiseColors.separator)
            .frame(width: 1, height: 28)
    }

    private func storyAccessibilityLabel(_ story: FriendshipStory) -> String {
        var parts: [String] = []
        if let dominant = story.dominantTotal, dominant.total > 0 {
            parts.append("\(CurrencyFormatter.format(dominant.total, currencyCode: dominant.currency)) split together")
        }
        parts.append("\(story.sharedExpenseCount + story.settlementCount) shared moments")
        if story.sharedGroupCount > 0 {
            parts.append("\(story.sharedGroupCount) shared groups")
        }
        if let since = story.firstSharedDate {
            parts.append("splitting since \(since.formatted(.dateTime.month(.wide).year()))")
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Actions

    @ViewBuilder
    private var actions: some View {
        if balance != nil {
            HStack(spacing: SpendWiseLayout.buttonGap) {
                // Remind only makes sense when THEY owe — a gentle nudge,
                // sent through whatever app they talk on.
                if theyOwe {
                    ShareLink(item: remindMessage) {
                        HStack(spacing: 6) {
                            Image(systemName: "bell")
                                .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                            Text("Remind")
                                .font(SpendWiseFont.callout)
                        }
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(SpendWiseColors.surface)
                        .clipShape(Capsule())
                        .overlay(Capsule().strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5))
                    }
                    .simultaneousGesture(TapGesture().onEnded { HapticFeedback.light() })
                }

                PrimaryButton(theyOwe ? "Settle" : "Settle Up") {
                    settleTarget = balance
                }
            }
        }
    }

    @ViewBuilder
    private var balanceBreakdownCard: some View {
        if !balanceSlices.isEmpty {
            GlassCard(cornerRadius: SpendWiseRadius.xl, padding: SpendWiseSpacing.lg, elevation: .raised) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                    balanceBreakdownHeader

                    // Flat rows inside the one card — border diet: the card
                    // is the box; rows separate with hairlines, not boxes.
                    VStack(spacing: 0) {
                        ForEach(Array(balanceSlices.enumerated()), id: \.element.id) { index, slice in
                            if index > 0 {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                            balanceSliceRow(slice)
                        }
                    }

                    if !balances.isEmpty {
                        settleCurrencyRail
                    }
                }
            }
        }
    }

    private var balanceBreakdownHeader: some View {
        HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
            VStack(alignment: .leading, spacing: 5) {
                Label("Money relationship", systemImage: "chart.pie.fill")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .textCase(.uppercase)
                    .tracking(0.8)

                Text(balanceHeadline)
                    .font(SpendWiseFont.headline)
                    .foregroundStyle(SpendWiseColors.textPrimary)

                Text(balanceSubtitle)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer(minLength: 0)

            if let balance {
                // THE AMOUNT IS THE CONTROL — tap it for the story behind
                // the number. No separate "Why?" chip competing with it.
                Button {
                    HapticFeedback.light()
                    presentExplanation(for: balance)
                } label: {
                    Text(CurrencyFormatter.format(abs(balance.netBalance), currencyCode: displayCurrencyCode(balance.currency)))
                        .font(SpendWiseFont.sectionAmount)
                        .foregroundStyle(balance.netBalance > 0 ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .contentTransition(.numericText())
                        .minTouchTarget()
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Explain why \(balanceHeadline)")
                .accessibilityHint("Shows how this balance adds up")
            }
        }
    }

    private var settleCurrencyRail: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("Settle by currency")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .textCase(.uppercase)
                .tracking(0.8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SpendWiseSpacing.sm) {
                    ForEach(balances) { balance in
                        Button {
                            HapticFeedback.light()
                            settleTarget = balance
                        } label: {
                            HStack(spacing: 6) {
                                Text(CurrencyFormatter.symbol(for: displayCurrencyCode(balance.currency)))
                                    .font(SpendWiseFont.scaled(size: 13, weight: .black, design: .rounded))
                                Text("Settle \(displayCurrencyCode(balance.currency))")
                                    .font(SpendWiseFont.caption.weight(.semibold))
                            }
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .padding(.horizontal, SpendWiseSpacing.md)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(settleChipFill(for: balance))
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(settleChipStroke(for: balance), lineWidth: 0.7)
                            )
                        }
                        .buttonStyle(.spendWiseTappable)
                    }
                }
                .padding(.vertical, 1)
            }
        }
    }

    private func balanceSliceRow(_ slice: SplitViewModel.BalanceSlice) -> some View {
        let code = displayCurrencyCode(slice.currency)
        let positive = slice.net > 0
        let title = slice.groupName ?? "Personal"
        let icon = slice.groupId == nil ? "person.crop.circle.fill" : "person.3.fill"
        let tint = positive ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange

        return HStack(spacing: SpendWiseSpacing.md) {
            ZStack {
                Circle()
                    .fill(tint.opacity(0.14))
                Image(systemName: icon)
                    .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text(positive ? "\(firstName) owes you" : "You owe \(firstName)")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer(minLength: 0)

            Text(CurrencyFormatter.format(abs(slice.net), currencyCode: code))
                .font(SpendWiseFont.amount)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .padding(.vertical, 10)
    }

    private var balanceHeadline: String {
        guard let balance else { return "All settled up" }
        return balance.netBalance > 0 ? "\(firstName) owes you" : "You owe \(firstName)"
    }

    private var balanceSubtitle: String {
        let ledgerCount = balanceSlices.count
        let currencyCount = Set(balances.map { displayCurrencyCode($0.currency) }).count
        let ledgerWord = ledgerCount == 1 ? "ledger" : "ledgers"
        let currencyWord = currencyCount == 1 ? "currency" : "currencies"
        return "\(ledgerCount) open \(ledgerWord) across \(currencyCount) \(currencyWord)"
    }

    private func displayCurrencyCode(_ code: String) -> String {
        code.isEmpty ? currencyCode : code
    }

    private func presentExplanation(for balance: FriendBalance) {
        let code = displayCurrencyCode(balance.currency)
        let amount = CurrencyFormatter.format(abs(balance.netBalance), currencyCode: code)
        let friendName = firstName
        let question = balance.netBalance > 0
            ? "Why does \(friendName) owe you \(amount)?"
            : "Why do you owe \(friendName) \(amount)?"
        let subtitle = balance.netBalance > 0
            ? "\(friendName) owes you"
            : "You owe \(friendName)"

        explanationTarget = BalanceExplanationPresentation(
            friendName: friendName,
            question: question,
            subtitle: subtitle,
            total: balance.netBalance,
            currencyCode: code,
            lines: viewModel.balanceExplanation(
                with: friend.friendUid,
                currentUid: userId,
                currency: code
            )
        )
    }

    private func settleChipFill(for balance: FriendBalance) -> Color {
        (balance.netBalance > 0 ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange).opacity(0.12)
    }

    private func settleChipStroke(for balance: FriendBalance) -> Color {
        (balance.netBalance > 0 ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange).opacity(0.28)
    }

    private var remindMessage: String {
        "Hey \(firstName) — friendly nudge from SpendWise: you owe me \(CurrencyFormatter.format(owedAmount, currencyCode: balanceCode)). Settle up when you get a sec 🙂"
    }

    // MARK: - History

    private func historySection(_ items: [SplitViewModel.GroupActivityItem]) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader("History together", trailing: .count(items.count))

            VStack(spacing: SpendWiseSpacing.md) {
                ForEach(SplitActivityRow.groupByDay(Array(items.prefix(40)))) { day in
                    SplitActivityDaySeparator(label: day.label)
                    ForEach(day.items) { item in
                        SplitActivityRow(
                            item: item,
                            userId: userId,
                            viewModel: viewModel,
                            showGroupContext: true,
                            onDeleteExpense: { expense in
                                Task {
                                    _ = await viewModel.deleteExpense(userId: userId, expenseId: expense.id)
                                }
                            },
                            onEditExpense: { expense in
                                editingSplitExpense = expense
                            }
                        )
                    }
                }
            }
        }
    }
}
#endif

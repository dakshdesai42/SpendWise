#if canImport(SwiftUI)
import SwiftUI

/// One message in the Split money chat.
/// Expenses read as ticket cards; settlements read as receipt cards. The
/// sender alignment still follows chat convention so activity feels social,
/// but the content itself feels financial and trustworthy.
struct SplitActivityRow: View {
    let item: SplitViewModel.GroupActivityItem
    let userId: String
    let viewModel: SplitViewModel
    /// Tag bubbles with their group name (main screen); off inside a group.
    var showGroupContext = false
    /// Offered only for expenses the user created.
    var onDeleteExpense: ((SplitExpense) -> Void)? = nil
    /// Offered only for expenses the user created — opens the split composer
    /// pre-filled for in-place editing (amount, description, payer, split).
    var onEditExpense: ((SplitExpense) -> Void)? = nil
    /// A newly-created activity moment briefly lands with a soft scale/glow
    /// after its overlay confirmation dismisses.
    var isLanding = false
    /// Feed containers own the receipt push (a navigationDestination must
    /// live OUTSIDE lazy stacks); rows just report the tap.
    var onOpenReceipt: ((SplitExpense) -> Void)? = nil
    /// Offered only for payments the user recorded — the undo for a
    /// mistaken settle or mark-paid.
    var onDeletePayment: ((SplitSettlement) -> Void)? = nil

    private var actorUid: String {
        switch item {
        case .expense(let expense): return expense.paidBy
        case .payment(let payment): return payment.fromUid
        case .change(let event): return event.actorUid
        }
    }

    private var isMine: Bool { actorUid == userId }

    var body: some View {
        if case .change(let event) = item {
            amendmentSlip(event)
        } else {
            bubbleRow
        }
    }

    /// Chat alignment only: mine trail, theirs lead. The cards are now
    /// self-contained — the payer's face and name live ON the card — so the
    /// old outer avatar + name label became a duplicate saying the same
    /// thing twice, and the feed reads cleaner without the scaffolding.
    private var bubbleRow: some View {
        HStack(alignment: .bottom, spacing: SpendWiseSpacing.sm) {
            if isMine {
                Spacer(minLength: 40)
                bubble
            } else {
                bubble
                Spacer(minLength: 40)
            }
        }
        .scaleEffect(isLanding ? 1.018 : 1)
        .shadow(color: isLanding ? SpendWiseColors.accentBlue.opacity(0.22) : .clear, radius: 18, y: 8)
        .animation(SpendWiseAnimation.spring, value: isLanding)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var bubble: some View {
        switch item {
        case .expense(let expense): expenseBubble(expense)
        case .payment(let payment): paymentBubble(payment)
        case .change(let event): amendmentSlip(event)
        }
    }

    // MARK: - Amendment slip
    //
    // The change receipt: a slim, centered strip — an annotation stapled to
    // the ledger, not a bill. Server-authored, so it can be trusted.
    private func amendmentSlip(_ event: SplitChangeEvent) -> some View {
        let actorName = event.actorUid == userId ? "You" : firstName(displayName(for: event.actorUid))
        let viewerDelta = event.shareDeltas[userId]

        return VStack(spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: slipIcon(event.kind))
                    .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                    .foregroundStyle(slipTint(event.kind))

                Text(slipHeadline(event, actorName: actorName))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }

            if let line = slipDetail(event, viewerDelta: viewerDelta) {
                Text(line.text)
                    .font(SpendWiseFont.moneyCaption)
                    .foregroundStyle(line.tint)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.lg)
        .padding(.vertical, SpendWiseSpacing.sm)
        .frame(maxWidth: .infinity)
        .background(SpendWiseColors.surface.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
        .padding(.horizontal, SpendWiseSpacing.xl)
        .accessibilityElement(children: .combine)
    }

    private func slipIcon(_ kind: SplitChangeEvent.Kind) -> String {
        switch kind {
        case .expenseEdited: return "pencil"
        case .expenseDeleted: return "trash"
        case .groupClosed: return "flag.checkered"
        case .groupReopened: return "arrow.uturn.backward"
        }
    }

    private func slipTint(_ kind: SplitChangeEvent.Kind) -> Color {
        switch kind {
        case .expenseEdited: return SpendWiseColors.accentBlue
        case .expenseDeleted: return SpendWiseColors.accentOrange
        case .groupClosed, .groupReopened: return SpendWiseColors.accentCyan
        }
    }

    private func slipHeadline(_ event: SplitChangeEvent, actorName: String) -> String {
        switch event.kind {
        case .expenseEdited:
            if let before = event.beforeAmount, let after = event.afterAmount,
               abs(NSDecimalNumber(decimal: after - before).doubleValue) >= 0.005 {
                return "\(actorName) changed \(event.title) · \(CurrencyFormatter.format(before, currencyCode: event.currency)) → \(CurrencyFormatter.format(after, currencyCode: event.currency))"
            }
            if let previous = event.previousTitle {
                return "\(actorName) renamed \(previous) to \(event.title)"
            }
            return "\(actorName) changed \(event.title)"
        case .expenseDeleted:
            let amount = event.beforeAmount.map { " (\(CurrencyFormatter.format($0, currencyCode: event.currency)))" } ?? ""
            return "\(actorName) removed \(event.title)\(amount)"
        case .groupClosed:
            return "\(actorName) closed the trip 🏁"
        case .groupReopened:
            return "\(actorName) reopened the trip"
        }
    }

    private func slipDetail(_ event: SplitChangeEvent, viewerDelta: Decimal?) -> (text: String, tint: Color)? {
        guard let delta = viewerDelta, delta != 0 else { return nil }
        let formatted = CurrencyFormatter.format(abs(delta), currencyCode: event.currency)
        if delta > 0 {
            return ("your share +\(formatted)", SpendWiseColors.accentOrange)
        }
        return ("your share −\(formatted)", SpendWiseColors.accentGreen)
    }

    /// The offline promise, worn on the card: this bill is real and safe
    /// on-device, and will sync itself. Calm, not alarming.
    @ViewBuilder
    private func pendingSyncBadge(_ id: String) -> some View {
        if viewModel.isPendingSync(id) {
            HStack(spacing: 3) {
                Image(systemName: "icloud.and.arrow.up")
                    .font(SpendWiseFont.scaled(size: 8, weight: .semibold))
                Text("Will sync")
                    .font(SpendWiseFont.scaled(size: 9, weight: .semibold))
            }
            .foregroundStyle(SpendWiseColors.accentBlue)
            .padding(.horizontal, 6)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(SpendWiseColors.accentBlue.opacity(0.12)))
            .overlay(Capsule().strokeBorder(SpendWiseColors.accentBlue.opacity(0.3), lineWidth: 0.5))
            .padding(6)
            .transition(.opacity.combined(with: .scale(scale: 0.9)))
            .accessibilityLabel("Saved on this device, will sync")
        }
    }

    // MARK: - Expense bubble

    private func expenseBubble(_ expense: SplitExpense) -> some View {
        let moment = moment(for: expense)

        return SplitExpenseMomentCard(moment: moment, style: .feed)
        .overlay(alignment: .topTrailing) { pendingSyncBadge(expense.id) }
        .onTapGesture {
            // FUSION: tap = hold the receipt. Everyone can look; editing
            // stays with the creator (dock inside, context menu here).
            HapticFeedback.light()
            onOpenReceipt?(expense)
        }
        .contextMenu {
            if expense.createdBy == userId, let onEditExpense {
                Button {
                    onEditExpense(expense)
                } label: {
                    Label("Edit", systemImage: "pencil")
                }
            }
            if expense.createdBy == userId, let onDeleteExpense {
                Button(role: .destructive) {
                    onDeleteExpense(expense)
                } label: {
                    Label("Delete", systemImage: "trash")
                }
            }
        }
    }

    /// The receipt page for an expense — feed containers present this via
    /// their own navigationDestination, safely outside any lazy stack.
    static func receiptDestination(
        for expense: SplitExpense,
        userId: String,
        viewModel: SplitViewModel,
        onEditExpense: ((SplitExpense) -> Void)? = nil,
        onDeleteExpense: ((SplitExpense) -> Void)? = nil
    ) -> some View {
        let builder = SplitActivityRow(item: .expense(expense), userId: userId, viewModel: viewModel)
        return SplitExpenseReceiptSheet(
            moment: builder.moment(for: expense),
            context: viewModel.groupName(for: expense.groupId).map { "Saved in \($0)" },
            canEdit: expense.createdBy == userId && (onEditExpense != nil || onDeleteExpense != nil),
            onEdit: { onEditExpense?(expense) },
            onDelete: { onDeleteExpense?(expense) }
        )
    }

    private func moment(for expense: SplitExpense) -> SplitExpenseMomentPresentation {
        let delta = expenseDelta(expense)
        let status = compactStatus(for: expense)
        return SplitExpenseMomentPresentation(
            title: expense.description,
            paidByName: expense.paidBy == userId ? "You" : firstName(displayName(for: expense.paidBy)),
            paidByPhotoURL: viewModel.photoURL(for: expense.paidBy),
            amount: expense.amount,
            currencyCode: expense.currency,
            participantCount: expense.participants.count,
            date: expense.createdAt,
            context: expenseContext(expense),
            detail: delta?.text,
            detailTone: expenseMomentTone(for: expense, hasDelta: delta != nil),
            shareLines: shareLines(for: expense),
            statusLabel: status.label,
            statusAmount: status.amount
        )
    }

    /// Splitwise's right-column grammar: a tiny direction word + the amount
    /// that matters to YOU.
    private func compactStatus(for expense: SplitExpense) -> (label: String, amount: Decimal?) {
        if expense.paidBy == userId {
            let othersOwe = expense.amount - (expense.splitAmounts[userId] ?? 0)
            return othersOwe > 0 ? ("you get back", othersOwe) : ("you paid", nil)
        }
        if expense.participants.contains(userId) {
            let myShare = expense.splitAmounts[userId] ?? 0
            return myShare > 0 ? ("you owe", myShare) : ("covered", nil)
        }
        return ("not involved", nil)
    }

    /// The bill's line items: payer first, then everyone else by share size.
    /// Uncapped — they render on the receipt page, which has room.
    private func shareLines(for expense: SplitExpense) -> [SplitExpenseMomentPresentation.ShareLine] {
        let ordered = expense.participants.sorted { lhs, rhs in
            if (lhs == expense.paidBy) != (rhs == expense.paidBy) {
                return lhs == expense.paidBy
            }
            let lhsShare = expense.splitAmounts[lhs] ?? 0
            let rhsShare = expense.splitAmounts[rhs] ?? 0
            return lhsShare > rhsShare
        }

        return ordered.map { uid in
            SplitExpenseMomentPresentation.ShareLine(
                id: uid,
                name: firstName(displayName(for: uid)),
                amount: expense.splitAmounts[uid] ?? 0,
                isPayer: uid == expense.paidBy,
                isYou: uid == userId
            )
        }
    }

    private func expenseDelta(_ expense: SplitExpense) -> (text: String, tint: Color)? {
        Self.delta(for: expense, userId: userId, viewModel: viewModel)
    }

    private func expenseContext(_ expense: SplitExpense) -> String {
        if showGroupContext, let groupName = viewModel.groupName(for: expense.groupId) {
            return "Added to \(groupName)"
        }
        return "Split \(expense.participants.count) ways"
    }

    private func expenseMomentTone(for expense: SplitExpense, hasDelta: Bool) -> SplitExpenseMomentTone {
        guard hasDelta else { return .neutral }
        if expense.paidBy == userId { return .positive }
        if expense.participants.contains(userId) { return .warning }
        return .neutral
    }

    /// How this expense moved YOUR balances — the line that makes the feed
    /// social instead of a ledger. Static so compact timeline rows (Overview
    /// preview) can reuse the exact same phrasing.
    static func delta(
        for expense: SplitExpense,
        userId: String,
        viewModel: SplitViewModel
    ) -> (text: String, tint: Color)? {
        func first(_ name: String) -> String {
            name.split(separator: " ").first.map(String.init) ?? name
        }
        if expense.paidBy == userId {
            let others = expense.participants.filter { $0 != userId }
            guard !others.isEmpty else { return nil }
            if others.count == 1, let other = others.first {
                let share = expense.splitAmounts[other] ?? 0
                guard share > 0 else { return nil }
                return ("\(first(viewModel.displayName(for: other, currentUserId: userId))) owes you \(CurrencyFormatter.format(share, currencyCode: expense.currency))",
                        SpendWiseColors.accentGreen)
            }
            let othersOwe = expense.amount - (expense.splitAmounts[userId] ?? 0)
            guard othersOwe > 0 else { return nil }
            return ("\(others.count) people owe you \(CurrencyFormatter.format(othersOwe, currencyCode: expense.currency))",
                    SpendWiseColors.accentGreen)
        }
        if expense.participants.contains(userId) {
            let myShare = expense.splitAmounts[userId] ?? 0
            guard myShare > 0 else { return nil }
            return ("you owe \(first(viewModel.displayName(for: expense.paidBy, currentUserId: userId))) \(CurrencyFormatter.format(myShare, currencyCode: expense.currency))",
                    SpendWiseColors.accentOrange)
        }
        return ("split \(expense.participants.count) ways", SpendWiseColors.textTertiary)
    }

    // MARK: - Payment bubble

    private func paymentBubble(_ payment: SplitSettlement) -> some View {
        let fromName = payment.fromUid == userId ? "You" : firstName(displayName(for: payment.fromUid))
        let toName = payment.toUid == userId ? "you" : firstName(displayName(for: payment.toUid))
        // Group context only when the feed mixes groups (main screen); inside
        // a group the bubble's own "Settled" status says everything.
        let context = showGroupContext
            ? viewModel.groupName(for: payment.groupId).map { "Cleared in \($0)" }
            : nil

        return SettlementReceiptCard(
            fromName: fromName,
            toName: toName,
            fromPhotoURL: viewModel.photoURL(for: payment.fromUid),
            toPhotoURL: viewModel.photoURL(for: payment.toUid),
            amount: payment.amount,
            currencyCode: payment.currency,
            date: payment.createdAt,
            context: context,
            isMine: isMine,
            style: .feed
        )
        .overlay(alignment: .topLeading) { pendingSyncBadge(payment.id) }
        .contextMenu {
            if payment.createdBy == userId, let onDeletePayment {
                Button(role: .destructive) {
                    onDeletePayment(payment)
                } label: {
                    Label("Delete payment", systemImage: "trash")
                }
            }
        }
    }

    private func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    private func displayName(for uid: String) -> String {
        viewModel.displayName(for: uid, currentUserId: userId)
    }
}

/// Centered date chip between days of bubbles — the chat convention that
/// keeps a long feed scannable.
struct SplitActivityDaySeparator: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(SpendWiseColors.textTertiary)
            .textCase(.uppercase)
            .tracking(0.75)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(SpendWiseColors.surface)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .accessibilityLabel(label)
    }
}

// MARK: - Day grouping

extension SplitActivityRow {
    /// One day's worth of feed items, for chat-style date separators.
    struct DayGroup: Identifiable {
        let id: String
        let label: String
        let items: [SplitViewModel.GroupActivityItem]
    }

    /// Chunks a newest-first feed into days with chat-style labels
    /// ("Today", "Yesterday", "Mon, Jun 3") so long feeds don't become
    /// one unbroken blob of bubbles.
    static func groupByDay(
        _ items: [SplitViewModel.GroupActivityItem],
        calendar: Calendar = .current
    ) -> [DayGroup] {
        var groups: [DayGroup] = []
        var currentDay: Date?
        var bucket: [SplitViewModel.GroupActivityItem] = []

        func flush() {
            guard let day = currentDay, !bucket.isEmpty else { return }
            groups.append(DayGroup(id: "\(day.timeIntervalSince1970)", label: dayLabel(day, calendar: calendar), items: bucket))
            bucket = []
        }

        for item in items {
            let day = calendar.startOfDay(for: item.date)
            if day != currentDay {
                flush()
                currentDay = day
            }
            bucket.append(item)
        }
        flush()
        return groups
    }

    private static func dayLabel(_ day: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "2h ago", "Yesterday", "Mon", "Jun 3" — chat-style timestamps.
    // Shared formatters — these rows render dozens at a time in scrolling
    // feeds; a fresh formatter per row is a real allocation cost.
    nonisolated(unsafe) private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()
    nonisolated(unsafe) private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "EEE"; return f
    }()

    static func relativeDate(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return relativeFormatter.localizedString(for: date, relativeTo: Date())
        }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let days = calendar.dateComponents(
            [.day],
            from: calendar.startOfDay(for: date),
            to: calendar.startOfDay(for: Date())
        ).day ?? 99
        if days < 7 {
            return weekdayFormatter.string(from: date)
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
#endif

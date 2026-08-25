#if canImport(SwiftUI)
import SwiftUI

// MARK: - NativePlanView
//
// The Plan tab is a hub, not a mini-app: three cards — Budget, Bills,
// Goals — each showing live status and the next action. Tapping a card
// drills into the full section; a back row returns to the hub. Deep links
// (push notifications, Dashboard "See All") still work by setting the
// selection externally.

public struct NativePlanView: View {
    public enum Segment: String, CaseIterable {
        case budget = "Budget"
        case bills = "Bills"
        case goals = "Goals"
    }

    @Binding private var selectedSegment: Segment?
    @State private var showCashflowEditor = false

    /// Live status for the hub cards. The Dashboard view model already
    /// carries budget, bills, and goals state — no extra loading here.
    private let status: DashboardViewModel?
    private let currencyCode: String

    private let budgetContent: AnyView
    private let goalsContent: AnyView
    private let billsContent: AnyView

    public init<B: View, G: View, L: View>(
        selectedSegment: Binding<Segment?>,
        status: DashboardViewModel? = nil,
        currencyCode: String = "USD",
        @ViewBuilder budget: () -> B,
        @ViewBuilder goals: () -> G,
        @ViewBuilder bills: () -> L
    ) {
        _selectedSegment = selectedSegment
        self.status = status
        self.currencyCode = currencyCode
        self.budgetContent = AnyView(budget())
        self.goalsContent = AnyView(goals())
        self.billsContent = AnyView(bills())
    }

    public var body: some View {
        NavigationStack {
            hub
                .spendWiseScreenBackground()
                .spendWiseLargeNavigationTitle("Plan")
                // PERSISTENT OBJECT → PUSH: an engine is a place. The system
                // back chevron reads "< Plan" and edge-swipe works for free.
                .navigationDestination(item: $selectedSegment) { segment in
                    sectionView(segment)
                        .spendWiseScreenBackground()
                        .spendWiseLargeNavigationTitle(segment.rawValue)
                }
        }
    }

    // MARK: - Drilled-in section

    private func sectionView(_ segment: Segment) -> some View {
        VStack(spacing: 0) {
            switch segment {
            case .budget: budgetContent
            case .goals: goalsContent
            case .bills: billsContent
            }
        }
        .transition(.opacity)
    }

    // MARK: - Hub

    private var hub: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                planVerdict

                // THE THREE ENGINES AS ROWS — one grouped surface, one
                // vital number each. The screens behind them hold the rest.
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: 0) {
                        budgetCard
                        Divider().overlay(SpendWiseColors.separator)
                        billsCard
                        Divider().overlay(SpendWiseColors.separator)
                        goalsCard
                    }
                }

                Spacer(minLength: 100)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.top, SpendWiseSpacing.lg)
        }
        .transition(.opacity)
        .sheet(isPresented: $showCashflowEditor) {
            // When income isn't set up yet, the tap is really the "add income
            // for a sharper answer" nudge — open straight into the income form.
            CashflowEditorSheet(
                currencyCode: currencyCode,
                startAddingIncome: !CashflowMemoryStore.shared.profile.isConfigured
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.hidden)
        }
    }

    // MARK: - The Plan verdict
    //
    // ONE sentence that answers "am I okay this month?" before any card is
    // tapped — powered by the personal cashflow memory (payday, expected
    // items) + bills + goals. Tapping it opens the cashflow editor.

    @ViewBuilder
    private var planVerdict: some View {
        Button {
            HapticFeedback.light()
            showCashflowEditor = true
        } label: {
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg, elevation: .raised) {
                if let verdict = status?.cashflowVerdict {
                    verdictHero(verdict)
                } else {
                    verdictEmpty
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("This month: \(verdictSentence)")
        .accessibilityHint("Opens payday and expected-payment settings")
    }

    /// THE ANSWER as a hero card: eyebrow + tune affordance, one big tinted
    /// number, then the breakdown as calm stat chips instead of a run-on line.
    private func verdictHero(_ verdict: CashflowVerdict) -> some View {
        let isSafe = verdict.safeTotal > 0
        let tint = isSafe ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack(alignment: .center, spacing: 8) {
                Text(verdictHeadline(verdict))
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                Spacer(minLength: 0)
                Image(systemName: "slider.horizontal.3")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .frame(width: 30, height: 30)
                    .background(SpendWiseColors.surfaceActive, in: Circle())
            }

            Text(CurrencyFormatter.format(abs(verdict.safeTotal), currencyCode: currencyCode))
                .font(SpendWiseFont.heroAmountCompact)
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.6)

            let chips = verdictChips(verdict)
            if !chips.isEmpty {
                HStack(spacing: 6) {
                    ForEach(chips) { chip in
                        verdictStatChip(chip)
                    }
                }
            }

            if !CashflowMemoryStore.shared.profile.isConfigured {
                Divider().overlay(SpendWiseColors.separator)
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                    Text("Add your income for a sharper answer")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
        }
    }

    private var verdictEmpty: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(verdictSentence)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "slider.horizontal.3")
                .font(.caption.weight(.semibold))
                .foregroundStyle(SpendWiseColors.textSecondary)
                .frame(width: 30, height: 30)
                .background(SpendWiseColors.surfaceActive, in: Circle())
        }
    }

    private struct VerdictChip: Identifiable {
        let id = UUID()
        let icon: String
        let text: String
        let tint: Color
    }

    private func verdictChips(_ verdict: CashflowVerdict) -> [VerdictChip] {
        var chips: [VerdictChip] = []
        if verdict.safeTotal > 0 {
            chips.append(VerdictChip(
                icon: "calendar",
                text: "\(CurrencyFormatter.format(verdict.safePerDay, currencyCode: currencyCode))/day",
                tint: SpendWiseColors.accentGreen
            ))
        }
        if verdict.billsDue > 0 {
            chips.append(VerdictChip(
                icon: "arrow.down.circle",
                text: "\(CurrencyFormatter.format(verdict.billsDue, currencyCode: currencyCode)) bills",
                tint: SpendWiseColors.accentOrange
            ))
        }
        if verdict.goalReserve > 0 {
            chips.append(VerdictChip(
                icon: "flag.checkered",
                text: "\(CurrencyFormatter.format(verdict.goalReserve, currencyCode: currencyCode)) goals",
                tint: SpendWiseColors.accentBlue
            ))
        }
        return chips
    }

    private func verdictStatChip(_ chip: VerdictChip) -> some View {
        HStack(spacing: 5) {
            Image(systemName: chip.icon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(chip.tint)
            Text(chip.text)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(SpendWiseColors.surfaceActive)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    private func verdictHeadline(_ verdict: CashflowVerdict) -> String {
        let day = verdict.horizonDate.formatted(.dateTime.month(.abbreviated).day())
        let horizon: String
        if let label = verdict.horizonLabel {
            // MULTIPLE STREAMS: the verdict names WHO pays next.
            horizon = "until \(label) · \(day)"
        } else if verdict.horizonIsPayday {
            horizon = "until payday · \(day)"
        } else {
            horizon = "until month end"
        }
        return verdict.safeTotal > 0 ? "safe to spend \(horizon)" : "short \(horizon)"
    }

    private var verdictSentence: String {
        guard let status else { return "Set a budget to unlock your plan." }
        guard let verdict = status.cashflowVerdict else {
            return "Set a budget to unlock your safe-to-spend."
        }

        let horizon = verdict.horizonIsPayday
            ? "until payday (\(verdict.horizonDate.formatted(.dateTime.month(.abbreviated).day())))"
            : "until month end"

        if verdict.safeTotal > 0 {
            return "After known bills and goals, you can safely spend \(CurrencyFormatter.format(verdict.safeTotal, currencyCode: currencyCode)) \(horizon)."
        }
        return "Known bills and goals exceed what's left — \(CurrencyFormatter.format(-verdict.safeTotal, currencyCode: currencyCode)) short \(horizon)."
    }

    // MARK: Cards

    private var budgetCard: some View {
        let budget = status?.monthlyBudget
        let progress = status?.budgetProgress ?? 0
        let spent = status?.budgetSpent ?? 0
        let remaining = (budget ?? 0) - spent

        return hubRow(
            segment: .budget,
            icon: "chart.pie.fill",
            tint: budget != nil ? SpendWiseColors.budgetColor(progress: progress) : SpendWiseColors.accentBlue,
            caption: {
                guard budget != nil else { return "Set a monthly limit to unlock pacing." }
                return "\(CurrencyFormatter.format(spent, currencyCode: currencyCode)) spent so far"
            }(),
            vitalLabel: budget == nil ? "not set" : (remaining >= .zero ? "left" : "over"),
            vitalAmount: budget == nil ? nil : abs(remaining),
            vitalTint: budget == nil
                ? SpendWiseColors.textTertiary
                : (remaining >= .zero ? SpendWiseColors.accentGreen : SpendWiseColors.accentRed),
            progress: budget != nil ? progress : nil
        )
    }

    private var billsCard: some View {
        let bills = status?.upcomingBills ?? []
        let total = status?.upcomingBillsTotal ?? 0
        let next = bills.first

        return hubRow(
            segment: .bills,
            icon: "calendar.badge.clock",
            tint: SpendWiseColors.accentCyan,
            caption: {
                guard let next else { return "Track rent, subscriptions, and EMIs." }
                let when = Calendar.current.isDateInToday(next.dueDate)
                    ? "today"
                    : (Calendar.current.isDateInTomorrow(next.dueDate)
                        ? "tomorrow"
                        : next.dueDate.formatted(.dateTime.month(.abbreviated).day()))
                return "Next: \(next.cleanedMerchantName) \(when) · \(bills.count) bill\(bills.count == 1 ? "" : "s")"
            }(),
            vitalLabel: bills.isEmpty ? "none due" : "due · 30 days",
            vitalAmount: bills.isEmpty ? nil : total,
            vitalTint: SpendWiseColors.textPrimary,
            progress: nil
        )
    }

    private var goalsCard: some View {
        let goals = status?.activeGoals ?? []
        let top = goals.first

        return hubRow(
            segment: .goals,
            icon: "flag.fill",
            tint: SpendWiseColors.accentGreen,
            caption: {
                guard let top else { return "Put a number on the next big thing." }
                let others = goals.count - 1
                return others > 0 ? "\(top.name) · \(others) more goal\(others == 1 ? "" : "s")" : top.name
            }(),
            vitalLabel: top == nil ? "no goals" : "saved",
            vitalAmount: top?.currentSaved,
            vitalTint: SpendWiseColors.accentGreen,
            progress: top?.progress
        )
    }

    /// One engine as one ROW — the same anatomy as every list in the app:
    /// icon · name + caption · one vital number right · chevron. A thin
    /// 3pt bar underlines rows that have a natural fraction.
    private func hubRow(
        segment: Segment,
        icon: String,
        tint: Color,
        caption: String,
        vitalLabel: String,
        vitalAmount: Decimal?,
        vitalTint: Color,
        progress: Double?
    ) -> some View {
        Button {
            HapticFeedback.light()
            withAnimation(SpendWiseAnimation.standard) {
                selectedSegment = segment
            }
        } label: {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                HStack(spacing: SpendWiseSpacing.md) {
                    Image(systemName: icon)
                        .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                        .foregroundStyle(tint)
                        .frame(width: 32, height: 32)
                        .background(tint.opacity(0.14))
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        Text(segment.rawValue)
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text(caption)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }

                    Spacer(minLength: SpendWiseSpacing.md)

                    MoneyStatusColumn(
                        label: vitalLabel,
                        amount: vitalAmount,
                        currencyCode: currencyCode,
                        tint: vitalTint
                    )

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }

                if let progress {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(SpendWiseColors.progressTrack)
                            Capsule()
                                .fill(tint.opacity(0.85))
                                .frame(width: max(3, proxy.size.width * progress.sanitizedFraction))
                        }
                    }
                    .frame(height: 3)
                    .padding(.leading, 32 + SpendWiseSpacing.md)
                    .accessibilityHidden(true)
                }
            }
            .padding(.vertical, SpendWiseSpacing.md)
            .contentShape(Rectangle())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("\(segment.rawValue): \(caption)")
        .accessibilityHint("Opens \(segment.rawValue)")
    }
}
#endif

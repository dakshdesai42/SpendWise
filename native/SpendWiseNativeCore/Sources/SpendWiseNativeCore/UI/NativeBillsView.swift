#if canImport(SwiftUI)
import SwiftUI

public struct NativeBillsView: View {
    private let viewModel: RecurringCenterViewModel
    private let userId: String
    private let currencyCode: String
    private let categories: [SpendCategory]
    private let addBillPresentationToken: Int

    @State private var showAddSheet = false
    @State private var editingRule: RecurringRule?
    @State private var deleteConfirmRuleId: String?
    @State private var payingBill: UpcomingBill?

    private static let billDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d"
        return f
    }()

    private static let frequencyLabels: [RecurringFrequency: String] = [
        .daily: "Daily",
        .weekly: "Weekly",
        .monthly: "Monthly",
        .yearly: "Yearly"
    ]

    public init(
        viewModel: RecurringCenterViewModel,
        userId: String,
        currencyCode: String = "USD",
        categories: [SpendCategory] = [],
        addBillPresentationToken: Int = 0
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.categories = categories
        self.addBillPresentationToken = addBillPresentationToken
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                if viewModel.isLoading && !hasBillContent {
                    loadingState
                } else if let error = viewModel.errorMessage, !hasBillContent {
                    errorState(error)
                } else {
                    if let error = viewModel.errorMessage {
                        errorBanner(error)
                    }
                    summaryRow
                    upcomingSection
                    activeRulesSection
                    if !viewModel.pausedRules.isEmpty {
                        pausedRulesSection
                    }
                }
                if (viewModel.isLoading || viewModel.isMutating) && hasBillContent {
                    loadingFooter
                }
                Spacer(minLength: 100)
            }
            .padding(SpendWiseSpacing.xl)
        }
        .spendWiseScreenBackground()
        .refreshable {
            HapticFeedback.light()
            await viewModel.load(userId: userId)
        }
        .task {
            await viewModel.ensureLoaded(userId: userId)
        }
        .onChange(of: addBillPresentationToken) { _, nextToken in
            guard nextToken > 0 else { return }
            HapticFeedback.medium()
            showAddSheet = true
        }
        .sheet(isPresented: $showAddSheet) {
            BillEditSheet(
                currencyCode: currencyCode,
                categories: expenseCategories
            ) { draft in
                await viewModel.createRule(userId: userId, draft: draft)
            }
        }
        .sheet(item: $payingBill) { bill in
            BillPaySheet(
                bill: bill,
                currencyCode: bill.currency
            ) { customAmount in
                await viewModel.markBillPaid(bill: bill, customAmount: customAmount)
            }
        }
        .sheet(item: $editingRule) { rule in
            BillEditSheet(
                currencyCode: currencyCode,
                categories: expenseCategories,
                editingRule: rule
            ) { draft in
                await viewModel.updateRule(userId: userId, ruleId: rule.id, draft: draft)
            }
        }
        .alert("Delete Bill?", isPresented: .init(
            get: { deleteConfirmRuleId != nil },
            set: { if !$0 { deleteConfirmRuleId = nil } }
        )) {
            Button("Delete", role: .destructive) {
                if let id = deleteConfirmRuleId {
                    HapticFeedback.warning()
                    Task { _ = await viewModel.deleteRule(userId: userId, ruleId: id) }
                }
                deleteConfirmRuleId = nil
            }
            Button("Cancel", role: .cancel) {
                deleteConfirmRuleId = nil
            }
        } message: {
            Text("This will delete the recurring bill and all future occurrences. This cannot be undone.")
        }
    }

    private var expenseCategories: [SpendCategory] {
        categories.filter { $0.type == .expense && !$0.isArchived }
    }

    private var hasBillContent: Bool {
        !viewModel.recurringRules.isEmpty || !viewModel.upcomingBills.isEmpty
    }

    // MARK: - Summary Hero
    //
    // Unified hero band matching Dashboard / Expenses / Heatmap. The primary
    // metric is "Due this week" (the number the user came to Bills to check);
    // the monthly total and active count sit as secondary metrics.

    private var summaryRow: some View {
        SummaryBand(
            primary: .init(
                label: "Due this week",
                value: viewModel.dueThisWeekTotal > 0
                    ? CurrencyFormatter.format(viewModel.dueThisWeekTotal, currencyCode: currencyCode)
                    : "Nothing due",
                tint: viewModel.dueThisWeekTotal > 0
                    ? SpendWiseColors.accentOrange
                    : SpendWiseColors.textSecondary
            ),
            secondary: [
                .init(
                    label: "Monthly total",
                    value: CurrencyFormatter.format(viewModel.monthlyRecurringTotal, currencyCode: currencyCode)
                ),
                .init(
                    label: "Active",
                    value: "\(viewModel.activeBillsCount)",
                    tint: SpendWiseColors.accentGreen
                )
            ],
            accentTint: SpendWiseColors.accentOrange
        )
    }

    // MARK: - Upcoming Section

    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader(
                "Upcoming",
                trailing: viewModel.upcomingBills.isEmpty ? .none : .count(viewModel.upcomingBills.count)
            )

            if viewModel.upcomingBills.isEmpty {
                EmptyStateView(
                    icon: "checkmark.circle",
                    iconTint: SpendWiseColors.accentGreen,
                    title: "You're all caught up",
                    message: "No bills coming due in the next 30 days."
                )
            } else {
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: 2) {
                        ForEach(Array(viewModel.upcomingBills.prefix(10).enumerated()), id: \.element.id) { index, bill in
                            if index > 0 {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                            billRow(bill)
                        }
                    }
                }
            }
        }
    }

    private func billRow(_ bill: UpcomingBill) -> some View {
        let isDueSoon = Calendar.current.dateComponents([.day], from: Date(), to: bill.dueDate).day ?? 99 < 7

        return HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(merchant: bill.cleanedMerchantName, category: bill.category, size: 34)

            Text(bill.cleanedMerchantName)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)

            Spacer(minLength: SpendWiseSpacing.md)

            MoneyStatusColumn(
                label: "due \(Self.billDateFormatter.string(from: bill.dueDate))",
                amount: bill.amount,
                currencyCode: bill.currency,
                tint: isDueSoon ? SpendWiseColors.accentOrange : SpendWiseColors.textPrimary
            )

            Button {
                HapticFeedback.light()
                payingBill = bill
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(SpendWiseFont.scaled(size: 11, weight: .bold))
                    Text("Paid")
                        .font(SpendWiseFont.caption.weight(.semibold))
                }
                .foregroundStyle(SpendWiseColors.accentGreen)
                .padding(.horizontal, SpendWiseSpacing.md)
                .padding(.vertical, 6)
                .background(SpendWiseColors.accentGreen.opacity(0.12))
                .clipShape(Capsule())
                .minTouchTarget()
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(viewModel.isMutating)
            .opacity(viewModel.isMutating ? 0.4 : 1)
            .accessibilityLabel("Mark \(bill.cleanedMerchantName) as paid")
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        .contentShape(Rectangle())
        // Skip is a considered action — long-press, out of the fast path.
        .contextMenu {
            Button {
                Task { await viewModel.skipBill(bill: bill) }
            } label: {
                Label("Skip this occurrence", systemImage: "forward.circle")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(bill.cleanedMerchantName), \(CurrencyFormatter.format(bill.amount, currencyCode: bill.currency)), due \(Self.billDateFormatter.string(from: bill.dueDate))\(isDueSoon ? ", due soon" : ""). Long press to skip.")
    }

    // MARK: - Active Rules Section

    private var activeRulesSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack(spacing: SpendWiseSpacing.sm) {
                SectionHeader(
                    "Active Bills",
                    trailing: viewModel.activeRules.isEmpty ? .none : .count(viewModel.activeRules.count)
                )
                addBillButton
            }

            if viewModel.activeRules.isEmpty {
                EmptyStateView(
                    icon: "repeat",
                    title: "No recurring bills",
                    message: "Add a bill to track recurring expenses automatically.",
                    action: .init(title: "Add Bill", icon: "plus") {
                        HapticFeedback.medium()
                        showAddSheet = true
                    }
                )
            } else {
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: 0) {
                        ForEach(Array(viewModel.activeRules.enumerated()), id: \.element.id) { index, rule in
                            if index > 0 {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                            ruleRow(rule, dimmed: false)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Paused Rules Section

    private var pausedRulesSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader(
                "Paused",
                trailing: viewModel.pausedRules.isEmpty ? .none : .count(viewModel.pausedRules.count)
            )

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 0) {
                    ForEach(Array(viewModel.pausedRules.enumerated()), id: \.element.id) { index, rule in
                        if index > 0 {
                            Divider().overlay(SpendWiseColors.separator)
                        }
                        ruleRow(rule, dimmed: true)
                    }
                }
            }
        }
    }

    private func ruleRow(_ rule: RecurringRule, dimmed: Bool) -> some View {
        let info = CategoryIcon.info(for: rule.categoryId ?? rule.category)

        return HStack(spacing: SpendWiseSpacing.md) {
            ZStack {
                Circle()
                    .fill(info.color.opacity(0.15))
                    .frame(width: 40, height: 40)
                Image(systemName: info.symbol)
                    .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                    .foregroundStyle(info.color)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(rule.note.isEmpty ? info.label : rule.note)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text(Self.frequencyLabels[rule.frequency] ?? "Monthly")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer()

            Text(CurrencyFormatter.format(rule.amount, currencyCode: rule.currency))
                .font(SpendWiseFont.amount)
                .foregroundStyle(SpendWiseColors.textPrimary)

            // Inline action menu — discoverable alternative to context menu
            ruleActionMenu(rule)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        .opacity(dimmed ? 0.5 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(rule.note.isEmpty ? info.label : rule.note), \(CurrencyFormatter.format(rule.amount, currencyCode: rule.currency)), \(Self.frequencyLabels[rule.frequency] ?? "Monthly")\(dimmed ? ", paused" : "")")
        .contextMenu {
            Button { editingRule = rule } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button {
                Task { _ = await viewModel.toggleRuleActive(userId: userId, ruleId: rule.id) }
            } label: {
                Label(rule.isActive ? "Pause" : "Resume", systemImage: rule.isActive ? "pause.circle" : "play.circle")
            }
            Button(role: .destructive) {
                deleteConfirmRuleId = rule.id
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func ruleActionMenu(_ rule: RecurringRule) -> some View {
        Menu {
            Button { editingRule = rule } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button {
                Task { _ = await viewModel.toggleRuleActive(userId: userId, ruleId: rule.id) }
            } label: {
                Label(rule.isActive ? "Pause" : "Resume", systemImage: rule.isActive ? "pause.circle" : "play.circle")
            }
            Button(role: .destructive) {
                deleteConfirmRuleId = rule.id
            } label: {
                Label("Delete", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textTertiary)
                .minTouchTarget()
        }
        .buttonStyle(.spendWiseTappable)
        .disabled(viewModel.isMutating)
        .accessibilityLabel("Actions for \(rule.note.isEmpty ? CategoryIcon.info(for: rule.categoryId ?? rule.category).label : rule.note)")
    }

    // MARK: - Add Bill Button (replaces FAB)

    private var addBillButton: some View {
        Button {
            HapticFeedback.medium()
            showAddSheet = true
        } label: {
            Image(systemName: "plus")
                .font(SpendWiseFont.scaled(size: 14, weight: .bold))
                .foregroundStyle(SpendWiseColors.accentBlue)
                .frame(width: 28, height: 28)
                .background(SpendWiseColors.blueSelectedSurface)
                .clipShape(Circle())
                .minTouchTarget()
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("Add new bill")
        .accessibilityHint("Opens a sheet to create a recurring bill")
    }

    // MARK: - Helpers

    private var loadingState: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            // Summary row skeleton (3 stat cards)
            HStack(spacing: SpendWiseSpacing.md) {
                SkeletonView.StatCard()
                SkeletonView.StatCard()
                SkeletonView.StatCard()
            }

            // Upcoming bills section skeleton
            SkeletonView.SectionHeader()
            ForEach(0..<3, id: \.self) { _ in
                SkeletonView.BillRow()
            }

            // Active rules section skeleton
            SkeletonView.SectionHeader()
            ForEach(0..<2, id: \.self) { _ in
                SkeletonView.BillRow()
            }
        }
    }

    private var loadingFooter: some View {
        ScreenStatusBanner(
            viewModel.isMutating ? "Updating Bills" : "Refreshing Bills",
            style: .info,
            isLoading: true
        )
    }

    private func errorBanner(_ message: String) -> some View {
        ScreenErrorBanner(message)
    }

    private func errorState(_ message: String) -> some View {
        ScreenErrorState(message: message) {
            HapticFeedback.light()
            await viewModel.load(userId: userId)
        }
    }

    // Section headers use the shared `SectionHeader` component.
    // Empty states use the shared `EmptyStateView` component.
}

#endif

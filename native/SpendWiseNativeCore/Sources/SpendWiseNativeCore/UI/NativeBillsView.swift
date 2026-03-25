#if canImport(SwiftUI)
import SwiftUI

public struct NativeBillsView: View {
    private let viewModel: RecurringCenterViewModel
    private let userId: String
    private let currencyCode: String
    private let categories: [SpendCategory]

    @State private var showAddSheet = false
    @State private var editingRule: RecurringRule?
    @State private var deleteConfirmRuleId: String?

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
        categories: [SpendCategory] = []
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.categories = categories
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.xxl) {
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
        .background(SpendWiseColors.background.ignoresSafeArea())
        .refreshable {
            HapticFeedback.light()
            await viewModel.load(userId: userId)
        }
        .task {
            await viewModel.ensureLoaded(userId: userId)
        }
        .sheet(isPresented: $showAddSheet) {
            BillEditSheet(
                currencyCode: currencyCode,
                categories: expenseCategories
            ) { draft in
                await viewModel.createRule(userId: userId, draft: draft)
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

    // MARK: - Summary Row

    private var summaryRow: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            summaryCard(
                label: "Due This Week",
                value: CurrencyFormatter.format(viewModel.dueThisWeekTotal, currencyCode: currencyCode),
                color: SpendWiseColors.accentOrange
            )
            summaryCard(
                label: "Monthly Total",
                value: CurrencyFormatter.format(viewModel.monthlyRecurringTotal, currencyCode: currencyCode),
                color: SpendWiseColors.accentBlue
            )
            summaryCard(
                label: "Active Bills",
                value: "\(viewModel.activeBillsCount)",
                color: SpendWiseColors.accentGreen
            )
        }
    }

    private func summaryCard(label: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(SpendWiseColors.textTertiary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.md)
        .padding(.horizontal, SpendWiseSpacing.sm)
        .background(color.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(color.opacity(0.15), lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }

    // MARK: - Upcoming Section

    private var upcomingSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeaderRow(
                title: "Upcoming",
                count: viewModel.upcomingBills.count,
                countColor: SpendWiseColors.accentOrange
            )

            if viewModel.upcomingBills.isEmpty {
                emptyState("No upcoming bills", icon: "checkmark.circle")
            } else {
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: 2) {
                        ForEach(Array(viewModel.upcomingBills.prefix(10).enumerated()), id: \.element.id) { index, bill in
                            if index > 0 {
                                Divider().background(Color.white.opacity(0.06))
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
            CategoryIconView(category: bill.category, size: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(bill.cleanedMerchantName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                HStack(spacing: 4) {
                    Text(Self.billDateFormatter.string(from: bill.dueDate))
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(isDueSoon ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                    if isDueSoon {
                        Text("Soon")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(SpendWiseColors.accentOrange)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(SpendWiseColors.accentOrange.opacity(0.15))
                            .clipShape(Capsule())
                    }
                }
            }

            Spacer()

            Text(CurrencyFormatter.format(bill.amount, currencyCode: bill.currency))
                .font(SpendWiseFont.amount)
                .foregroundStyle(SpendWiseColors.textPrimary)

            HStack(spacing: 6) {
                Button {
                    HapticFeedback.light()
                    Task { await viewModel.markBillPaid(bill: bill) }
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(SpendWiseColors.accentGreen)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isMutating)
                .accessibilityLabel("Mark \(bill.cleanedMerchantName) as paid")

                Button {
                    HapticFeedback.light()
                    Task { await viewModel.skipBill(bill: bill) }
                } label: {
                    Image(systemName: "forward.circle.fill")
                        .font(.system(size: 24, weight: .medium))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                        .frame(width: 32, height: 32)
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isMutating)
                .accessibilityLabel("Skip \(bill.cleanedMerchantName)")
            }
            .opacity(viewModel.isMutating ? 0.4 : 1)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(bill.cleanedMerchantName), \(CurrencyFormatter.format(bill.amount, currencyCode: bill.currency)), due \(Self.billDateFormatter.string(from: bill.dueDate))\(isDueSoon ? ", due soon" : "")")
    }

    // MARK: - Active Rules Section

    private var activeRulesSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeaderRow(
                title: "Active Bills",
                count: viewModel.activeRules.count,
                countColor: SpendWiseColors.accentGreen,
                trailingButton: AnyView(addBillButton)
            )

            if viewModel.activeRules.isEmpty {
                emptyState("No active bills yet", icon: "repeat")
            } else {
                ForEach(viewModel.activeRules) { rule in
                    ruleRow(rule, dimmed: false)
                }
            }
        }
    }

    // MARK: - Paused Rules Section

    private var pausedRulesSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            sectionHeaderRow(
                title: "Paused",
                count: viewModel.pausedRules.count,
                countColor: SpendWiseColors.textTertiary
            )

            ForEach(viewModel.pausedRules) { rule in
                ruleRow(rule, dimmed: true)
            }
        }
    }

    private func ruleRow(_ rule: RecurringRule, dimmed: Bool) -> some View {
        let info = CategoryIcon.info(for: rule.categoryId ?? rule.category)

        return GlassCard(cornerRadius: SpendWiseRadius.md, padding: SpendWiseSpacing.lg) {
            HStack(spacing: SpendWiseSpacing.md) {
                ZStack {
                    Circle()
                        .fill(info.color.opacity(0.15))
                        .frame(width: 40, height: 40)
                    Image(systemName: info.symbol)
                        .font(.system(size: 16, weight: .semibold))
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
        }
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
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textTertiary)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(SpendWiseColors.accentBlue)
                .frame(width: 28, height: 28)
                .background(SpendWiseColors.accentBlue.opacity(0.12))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add new bill")
        .accessibilityHint("Opens a sheet to create a recurring bill")
    }

    // MARK: - Helpers

    private var loadingState: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            ForEach(0..<3, id: \.self) { _ in
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .fill(SpendWiseColors.surface)
                    .frame(height: 72)
            }
        }
    }

    private var loadingFooter: some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            ProgressView()
                .controlSize(.small)
                .tint(SpendWiseColors.accentBlue)
            Text(viewModel.isMutating ? "Updating bills…" : "Refreshing bills…")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
        }
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(SpendWiseColors.accentOrange)
            Text(message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentOrange)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpendWiseColors.accentOrange.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(SpendWiseColors.accentOrange)
            Text("Couldn't load bills")
                .font(SpendWiseFont.headline)
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text(message)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
            Button("Try Again") {
                HapticFeedback.light()
                Task { await viewModel.load(userId: userId) }
            }
            .font(SpendWiseFont.callout)
            .foregroundStyle(.white)
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, SpendWiseSpacing.sm)
            .background(SpendWiseColors.accentBlue)
            .clipShape(Capsule())
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xxxl)
    }

    private func sectionHeaderRow(
        title: String,
        count: Int? = nil,
        countColor: Color = SpendWiseColors.textTertiary,
        trailingButton: AnyView? = nil
    ) -> some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            Text(title)
                .font(SpendWiseFont.subheadline)
                .foregroundStyle(SpendWiseColors.textPrimary)

            if let count, count > 0 {
                Text("\(count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(countColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(countColor.opacity(0.15))
                    .clipShape(Capsule())
            }

            Spacer()

            if let trailing = trailingButton {
                trailing
            }
        }
    }

    private func emptyState(_ text: String, icon: String) -> some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            Image(systemName: icon)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text(text)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.xxl)
    }
}

#endif

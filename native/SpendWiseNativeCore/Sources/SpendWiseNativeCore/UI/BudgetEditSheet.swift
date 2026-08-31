#if canImport(SwiftUI)
import SwiftUI

public struct BudgetEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Two ways to build the same budget:
    /// - `.splitTotal` — set one overall total, then distribute every unit of it
    ///   across categories (a live "remaining" readout keeps you honest; save is
    ///   blocked until the categories sum exactly to the total).
    /// - `.perCategory` — set each category directly; the total simply adds up.
    private enum BudgetMode: Hashable { case splitTotal, perCategory }

    /// The single keypad edits one target at a time — a category row, or the
    /// overall total (split-total mode only).
    private enum KeypadTarget: Equatable { case row(UUID), total }

    @State private var mode: BudgetMode
    @State private var categoryRows: [BudgetCategoryRow]
    /// User-entered overall total (split-total mode). Plain decimal string.
    @State private var totalText: String
    /// Auto-summed total shown in per-category mode.
    @State private var overallText: String = "0.00"
    @State private var isSaving = false
    @State private var errorMessage: String?
    @State private var keypadTarget: KeypadTarget?
    @State private var engine = AmountKeypadEngine()

    private let currencyCode: String
    private let availableCategories: [String]
    private let displayName: (String) -> String
    private let onSave: ([BudgetCategoryRow]) async -> Bool

    private static let decimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f
    }()

    public init(
        existingCategories: [BudgetCategoryRow],
        currencyCode: String,
        availableCategories: [String],
        displayName: @escaping (String) -> String,
        onSave: @escaping ([BudgetCategoryRow]) async -> Bool
    ) {
        self._categoryRows = State(initialValue: existingCategories)
        self.currencyCode = currencyCode
        self.availableCategories = availableCategories
        self.displayName = displayName
        self.onSave = onSave

        let initialSum = existingCategories
            .compactMap { Decimal(string: $0.amount) }
            .reduce(Decimal.zero, +)
        self._totalText = State(initialValue: initialSum > 0 ? NSDecimalNumber(decimal: initialSum).stringValue : "")
        // New budgets open in the headline "split a total" flow; editing an
        // existing budget opens in the familiar per-category view.
        self._mode = State(initialValue: existingCategories.isEmpty ? .splitTotal : .perCategory)
    }

    // Derived keypad state so the rest of the view reads naturally.
    private var selectedRowId: UUID? {
        if case .row(let id) = keypadTarget { return id }
        return nil
    }
    private var isEditingTotal: Bool { keypadTarget == .total }

    private var allocatedSum: Decimal {
        categoryRows.compactMap { Decimal(string: $0.amount) }.reduce(Decimal.zero, +)
    }
    private var enteredTotal: Decimal { Decimal(string: totalText) ?? 0 }
    private var remainingToAllocate: Decimal { enteredTotal - allocatedSum }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    SheetHero(
                        icon: "chart.pie.fill",
                        tint: SpendWiseColors.accentBlue,
                        title: "Monthly Budget",
                        subtitle: modeSubtitle
                    )
                    modePicker
                    totalCard
                    if let error = errorMessage {
                        errorBanner(error)
                    }
                    categoriesSection
                    addCategoryButton
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, 40)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MoneySheetDock(
                    accent: SpendWiseColors.accentBlue,
                    keypadVisible: keypadTarget != nil,
                    onKey: { key in handleKeypad(key) }
                ) {
                    saveButton
                }
            }
            .spendWiseScreenBackground()
            .navigationTitle("Edit Budget")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        HapticFeedback.light()
                        dismiss()
                    }
                    .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            #if os(iOS)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
        }
        .onAppear { recalculateOverall() }
    }

    private var modeSubtitle: String {
        mode == .splitTotal
            ? "Set a total, then split all of it across your categories."
            : "Set each category — the total adds up as you go."
    }

    // MARK: - Mode picker

    private var modePicker: some View {
        Picker("Budget mode", selection: $mode) {
            Text("Split a total").tag(BudgetMode.splitTotal)
            Text("Per category").tag(BudgetMode.perCategory)
        }
        .pickerStyle(.segmented)
        .onChange(of: mode) { _, newMode in
            commitKeypad()
            keypadTarget = nil
            // Switching into split-total with categories already entered: seed
            // the total from what's allocated so the user starts balanced.
            if newMode == .splitTotal, enteredTotal <= 0, allocatedSum > 0 {
                totalText = NSDecimalNumber(decimal: allocatedSum).stringValue
            }
            recalculateOverall()
        }
    }

    // MARK: - Total Card

    private var totalCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            if mode == .splitTotal {
                splitTotalCard
            } else {
                perCategoryTotalCard
            }
        }
    }

    private var perCategoryTotalCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            SheetSectionLabel("Total Budget")
            Text(overallText)
                .font(SpendWiseFont.heroAmountCompact)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .contentTransition(.numericText())
            Text("Auto-calculated from categories")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
    }

    private var splitTotalCard: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            SheetSectionLabel("Total Budget")

            Button {
                HapticFeedback.selection()
                withAnimation(SpendWiseAnimation.standard) { selectTotal() }
            } label: {
                Text(totalDisplayAmount)
                    .font(SpendWiseFont.heroAmountCompact)
                    .foregroundStyle(
                        (totalText.isEmpty && !isEditingTotal)
                            ? SpendWiseColors.textTertiary
                            : SpendWiseColors.textPrimary
                    )
                    .contentTransition(.numericText())
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SpendWiseSpacing.sm)
                    .padding(.vertical, 6)
                    .background(
                        isEditingTotal ? SpendWiseColors.accentBlue.opacity(0.1) : Color.clear
                    )
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                            .strokeBorder(
                                isEditingTotal
                                    ? SpendWiseColors.accentBlue.opacity(0.5)
                                    : SpendWiseColors.surfaceBorder,
                                lineWidth: isEditingTotal ? 1.2 : 0.5
                            )
                    )
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("Total budget: \(totalText.isEmpty ? "not set" : totalText). Tap to edit with keypad.")

            remainingLine
        }
    }

    @ViewBuilder
    private var remainingLine: some View {
        let total = enteredTotal
        let remaining = remainingToAllocate
        if total <= 0 {
            Label("Set a total to start splitting", systemImage: "arrow.down.circle")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
        } else if remaining > 0 {
            Label("\(CurrencyFormatter.format(remaining, currencyCode: currencyCode)) left to allocate", systemImage: "arrow.down.circle")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentBlue)
        } else if remaining == 0 {
            Label("All allocated", systemImage: "checkmark.circle.fill")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentGreen)
        } else {
            Label("\(CurrencyFormatter.format(-remaining, currencyCode: currencyCode)) over your total", systemImage: "exclamationmark.circle.fill")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentRed)
        }
    }

    private var totalDisplayAmount: String {
        if isEditingTotal, !engine.isEmpty {
            return engine.displayText
        }
        if let value = Decimal(string: totalText), value > 0 {
            return AmountKeypadEngine(amount: value).displayText
        }
        return "0"
    }

    // MARK: - Categories

    private var categoriesSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SheetSectionLabel("Categories")

            VStack(spacing: 0) {
                ForEach(Array(categoryRows.enumerated()), id: \.element.id) { index, row in
                    if index > 0 {
                        Divider().overlay(SpendWiseColors.separator)
                    }
                    editCategoryRow(row)
                }
            }

            if categoryRows.isEmpty {
                Text("Add categories to build your budget")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, SpendWiseSpacing.xl)
            }
        }
    }

    private func editCategoryRow(_ row: BudgetCategoryRow) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: row.name, size: 36)

            Menu {
                ForEach(availableCategories, id: \.self) { category in
                    Button {
                        setCategoryName(id: row.id, name: category)
                    } label: {
                        let catInfo = CategoryIcon.info(for: category)
                        Label(displayName(category), systemImage: catInfo.symbol)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(displayName(row.name))
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer()

            Button {
                HapticFeedback.selection()
                withAnimation(SpendWiseAnimation.standard) {
                    selectRow(row)
                }
            } label: {
                Text(rowDisplayAmount(row))
                    .font(SpendWiseFont.amount)
                    .foregroundStyle(
                        row.amount.isEmpty && selectedRowId != row.id
                            ? SpendWiseColors.textTertiary
                            : SpendWiseColors.textPrimary
                    )
                    .contentTransition(.numericText())
                    .frame(minWidth: 84, alignment: .trailing)
                    .padding(.horizontal, SpendWiseSpacing.sm)
                    .padding(.vertical, 6)
                    .background(
                        selectedRowId == row.id
                            ? SpendWiseColors.accentBlue.opacity(0.1)
                            : Color.clear
                    )
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                            .strokeBorder(
                                selectedRowId == row.id
                                    ? SpendWiseColors.accentBlue.opacity(0.5)
                                    : SpendWiseColors.surfaceBorder,
                                lineWidth: selectedRowId == row.id ? 1.2 : 0.5
                            )
                    )
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("\(displayName(row.name)) budget: \(row.amount.isEmpty ? "not set" : row.amount). Tap to edit with keypad.")

            Button {
                HapticFeedback.light()
                removeCategory(id: row.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(SpendWiseFont.scaled(size: 18))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .buttonStyle(.spendWiseTappable)
        }
        .padding(.vertical, SpendWiseSpacing.md)
    }

    // MARK: - Add Category

    private var addCategoryButton: some View {
        SecondaryButton("Add Category", icon: "plus") {
            let usedNames = Set(categoryRows.map { $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) })
            let nextAvailable = availableCategories.first { !usedNames.contains($0) } ?? ""
            categoryRows.append(BudgetCategoryRow(name: nextAvailable, amount: ""))
        }
        .disabled(categoryRows.count >= availableCategories.count)
    }

    // MARK: - Save

    private var saveButton: some View {
        PrimaryButton("Save Budget", isLoading: isSaving) {
            commitKeypad()
            keypadTarget = nil
            Task {
                isSaving = true
                defer { isSaving = false }
                errorMessage = nil

                if categoryRows.isEmpty {
                    errorMessage = "Add at least one category."
                    HapticFeedback.error()
                    return
                }
                for row in categoryRows {
                    if row.name.isEmpty || Decimal(string: row.amount) == nil {
                        errorMessage = "Enter valid amounts for all categories."
                        HapticFeedback.error()
                        return
                    }
                }

                // Split-total mode: the categories must account for the whole
                // total — no unallocated remainder, no overspill.
                if mode == .splitTotal {
                    guard enteredTotal > 0 else {
                        errorMessage = "Set a total budget first."
                        HapticFeedback.error()
                        return
                    }
                    let remaining = remainingToAllocate
                    if remaining > 0 {
                        errorMessage = "\(CurrencyFormatter.format(remaining, currencyCode: currencyCode)) of your total still needs a category."
                        HapticFeedback.error()
                        return
                    } else if remaining < 0 {
                        errorMessage = "Your categories add up to \(CurrencyFormatter.format(-remaining, currencyCode: currencyCode)) more than your total."
                        HapticFeedback.error()
                        return
                    }
                }

                let success = await onSave(categoryRows)
                if success {
                    HapticFeedback.success()
                    dismiss()
                } else {
                    HapticFeedback.error()
                    if errorMessage == nil {
                        errorMessage = Strings.Budget.failedToSaveBudget
                    }
                }
            }
        }
    }

    // MARK: - Error Banner

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(SpendWiseFont.scaled(size: 14))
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

    // MARK: - Keypad plumbing

    private func selectTotal() {
        if keypadTarget == .total {
            commitKeypad()
            keypadTarget = nil
            return
        }
        commitKeypad()
        keypadTarget = .total
        if let value = Decimal(string: totalText), value > 0 {
            engine = AmountKeypadEngine(amount: value)
        } else {
            engine = AmountKeypadEngine()
        }
    }

    private func selectRow(_ row: BudgetCategoryRow) {
        if selectedRowId == row.id {
            commitKeypad()
            keypadTarget = nil
            return
        }
        commitKeypad()
        keypadTarget = .row(row.id)
        if let value = Decimal(string: row.amount), value > 0 {
            engine = AmountKeypadEngine(amount: value)
        } else {
            engine = AmountKeypadEngine()
        }
    }

    private func handleKeypad(_ key: AmountKeypad.Key) {
        HapticFeedback.light()
        let finished = engine.handle(key)
        writeEngineToTarget()
        if finished {
            withAnimation(SpendWiseAnimation.standard) {
                keypadTarget = nil
            }
        }
    }

    /// Targets store plain decimal strings; quick-math expressions are written
    /// back already evaluated so validation and totals stay simple.
    private func writeEngineToTarget() {
        guard let target = keypadTarget else { return }
        let stored: String
        if engine.isCompound {
            stored = engine.amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        } else {
            stored = engine.expression
        }
        switch target {
        case .row(let id):
            setCategoryAmount(id: id, amount: stored)
        case .total:
            totalText = stored
        }
    }

    private func commitKeypad() {
        guard keypadTarget != nil else { return }
        engine.collapse()
        writeEngineToTarget()
    }

    /// Live keypad text for the row being edited; grouped value otherwise.
    private func rowDisplayAmount(_ row: BudgetCategoryRow) -> String {
        if selectedRowId == row.id, !engine.isEmpty {
            return engine.displayText
        }
        if let value = Decimal(string: row.amount), value > 0 {
            return AmountKeypadEngine(amount: value).displayText
        }
        return row.amount.isEmpty ? "0" : row.amount
    }

    // MARK: - State Mutations

    private func setCategoryAmount(id: UUID, amount: String) {
        guard let index = categoryRows.firstIndex(where: { $0.id == id }) else { return }
        categoryRows[index].amount = amount
        recalculateOverall()
    }

    private func setCategoryName(id: UUID, name: String) {
        guard let index = categoryRows.firstIndex(where: { $0.id == id }) else { return }
        categoryRows[index].name = name
    }

    private func removeCategory(id: UUID) {
        categoryRows.removeAll { $0.id == id }
        recalculateOverall()
    }

    private func recalculateOverall() {
        let sum = allocatedSum
        overallText = Self.decimalFormatter.string(from: NSDecimalNumber(decimal: sum)) ?? "0.00"
    }
}
#endif

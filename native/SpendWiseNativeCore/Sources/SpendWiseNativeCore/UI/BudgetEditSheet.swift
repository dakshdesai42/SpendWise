#if canImport(SwiftUI)
import SwiftUI

public struct BudgetEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var categoryRows: [BudgetCategoryRow]
    @State private var overallText: String = "0.00"
    @State private var isSaving = false
    @State private var errorMessage: String?
    /// Which row the keypad is editing. One keypad, many rows.
    @State private var selectedRowId: UUID?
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
    }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    SheetHero(
                        icon: "chart.pie.fill",
                        tint: SpendWiseColors.accentBlue,
                        title: "Monthly Budget",
                        subtitle: "One overall limit, split across the categories you care about."
                    )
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
                    keypadVisible: selectedRowId != nil,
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

    // MARK: - Total Card

    private var totalCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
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
            commitSelectedRow()
            selectedRowId = nil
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

    private func selectRow(_ row: BudgetCategoryRow) {
        if selectedRowId == row.id {
            commitSelectedRow()
            selectedRowId = nil
            return
        }
        selectedRowId = row.id
        if let value = Decimal(string: row.amount), value > 0 {
            engine = AmountKeypadEngine(amount: value)
        } else {
            engine = AmountKeypadEngine()
        }
    }

    private func handleKeypad(_ key: AmountKeypad.Key) {
        HapticFeedback.light()
        let finished = engine.handle(key)
        writeEngineToSelectedRow()
        if finished {
            withAnimation(SpendWiseAnimation.standard) {
                selectedRowId = nil
            }
        }
    }

    /// Rows store plain decimal strings; quick-math expressions are written
    /// back already evaluated so validation and totals stay simple.
    private func writeEngineToSelectedRow() {
        guard let selectedRowId else { return }
        let stored: String
        if engine.isCompound {
            stored = engine.amount.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
        } else {
            stored = engine.expression
        }
        setCategoryAmount(id: selectedRowId, amount: stored)
    }

    private func commitSelectedRow() {
        engine.collapse()
        writeEngineToSelectedRow()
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
        let sum = categoryRows.compactMap { Decimal(string: $0.amount) }.reduce(Decimal.zero, +)
        overallText = Self.decimalFormatter.string(from: NSDecimalNumber(decimal: sum)) ?? "0.00"
    }
}
#endif

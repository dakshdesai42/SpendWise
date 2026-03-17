#if canImport(SwiftUI)
import SwiftUI

public struct BudgetEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var categoryRows: [BudgetCategoryRow]
    @State private var overallText: String = "0.00"
    @State private var isSaving = false
    @State private var errorMessage: String?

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
                VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                    totalCard
                    if let error = errorMessage {
                        errorBanner(error)
                    }
                    categoriesSection
                    addCategoryButton
                    saveButton
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, 40)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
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
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
        }
        .onAppear { recalculateOverall() }
    }

    // MARK: - Total Card

    private var totalCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: 4) {
                Text("TOTAL BUDGET")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)
                Text(overallText)
                    .font(SpendWiseFont.largeTitle(34))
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
            Text("CATEGORIES")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            ForEach(categoryRows) { row in
                editCategoryRow(row)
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
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer()

            TextField("0.00", text: Binding(
                get: { row.amount },
                set: { setCategoryAmount(id: row.id, amount: $0) }
            ))
            .font(SpendWiseFont.amount)
            .foregroundStyle(SpendWiseColors.textPrimary)
            .multilineTextAlignment(.trailing)
            #if os(iOS)
            .keyboardType(.decimalPad)
            #endif
            .tint(SpendWiseColors.accentBlue)
            .frame(width: 100)

            Button {
                HapticFeedback.light()
                removeCategory(id: row.id)
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, SpendWiseSpacing.md)
        .padding(.horizontal, SpendWiseSpacing.lg)
        .glassEffect(.regular, in: .rect(cornerRadius: SpendWiseRadius.md))
    }

    // MARK: - Add Category

    private var addCategoryButton: some View {
        Button {
            HapticFeedback.light()
            let usedNames = Set(categoryRows.map { $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) })
            let nextAvailable = availableCategories.first { !usedNames.contains($0) } ?? ""
            categoryRows.append(BudgetCategoryRow(name: nextAvailable, amount: ""))
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                Text("Add Category")
                    .font(SpendWiseFont.callout)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .glassEffect(.regular.tint(.blue).interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.plain)
        .disabled(categoryRows.count >= availableCategories.count)
    }

    // MARK: - Save

    private var saveButton: some View {
        Button {
            HapticFeedback.medium()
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
                        errorMessage = "Failed to save budget."
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                if isSaving {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text("Save Budget")
                    .font(SpendWiseFont.subheadline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .glassEffect(.regular.tint(.blue).interactive(), in: .rect(cornerRadius: SpendWiseRadius.md))
        }
        .buttonStyle(.plain)
        .disabled(isSaving)
    }

    // MARK: - Error Banner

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

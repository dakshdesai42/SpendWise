#if canImport(SwiftUI)
import SwiftUI

public struct BillEditSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var billName: String
    @State private var amountText: String
    @State private var selectedCategoryId: String
    @State private var selectedCategoryName: String
    @State private var frequency: RecurringFrequency
    @State private var nextDueDate: Date
    @State private var isActive: Bool
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private let currencyCode: String
    private let categories: [SpendCategory]
    private let editingRule: RecurringRule?
    private let onSave: (RecurringRuleDraft) async -> Bool

    private static let fallbackCategories = [
        "rent", "subscription", "food", "transport",
        "entertainment", "health", "education", "other"
    ]

    public init(
        currencyCode: String = "USD",
        categories: [SpendCategory] = [],
        editingRule: RecurringRule? = nil,
        onSave: @escaping (RecurringRuleDraft) async -> Bool
    ) {
        self.currencyCode = currencyCode
        self.categories = categories
        self.editingRule = editingRule
        self.onSave = onSave

        if let rule = editingRule {
            _billName = State(initialValue: rule.note)
            _amountText = State(initialValue: "\(rule.amount)")
            _selectedCategoryId = State(initialValue: rule.categoryId ?? "")
            _selectedCategoryName = State(initialValue: rule.category)
            _frequency = State(initialValue: rule.frequency)
            _nextDueDate = State(initialValue: rule.startDate)
            _isActive = State(initialValue: rule.isActive)
        } else {
            _billName = State(initialValue: "")
            _amountText = State(initialValue: "")
            _selectedCategoryId = State(initialValue: categories.first?.id ?? "")
            _selectedCategoryName = State(initialValue: categories.first?.name ?? "subscription")
            _frequency = State(initialValue: .monthly)
            _nextDueDate = State(initialValue: Date())
            _isActive = State(initialValue: true)
        }
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: SpendWiseSpacing.xxl) {
                    billNameSection
                    amountSection
                    categorySection
                    frequencySection
                    dueDateSection
                    activeToggleSection
                    if let error = errorMessage {
                        errorView(error)
                    }
                    saveButton
                }
                .padding(SpendWiseSpacing.xl)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
            .navigationTitle(editingRule != nil ? "Edit Bill" : "New Bill")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            #if os(iOS)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
        }
    }

    // MARK: - Bill Name

    private var billNameSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("BILL NAME")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)
            TextField("e.g. Netflix, Rent, Gym", text: $billName)
                .font(SpendWiseFont.body)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .tint(SpendWiseColors.accentBlue)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                        .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                )
        }
    }

    // MARK: - Amount

    private var amountSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("AMOUNT")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)
                Spacer()
                Text(currencyCode)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            TextField("0.00", text: $amountText)
                .font(SpendWiseFont.sectionAmount)
                .foregroundStyle(SpendWiseColors.accentBlue)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .tint(SpendWiseColors.accentBlue)
                .accessibilityLabel("Bill amount in \(currencyCode)")
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                        .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                )
        }
    }

    // MARK: - Category

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("CATEGORY")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 3),
                spacing: SpendWiseSpacing.sm
            ) {
                if !categories.isEmpty {
                    ForEach(categories.filter { !$0.isArchived }) { cat in
                        categoryButtonEntity(cat)
                    }
                } else {
                    ForEach(Self.fallbackCategories, id: \.self) { category in
                        categoryButtonLegacy(category)
                    }
                }
            }
        }
    }

    private func categoryButtonEntity(_ cat: SpendCategory) -> some View {
        let info = CategoryIcon.info(for: cat)
        let isSelected = selectedCategoryId == cat.id

        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.springTight) {
                selectedCategoryId = cat.id
                selectedCategoryName = cat.name
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(info.color.opacity(isSelected ? 0.25 : 0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: info.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(info.color)
                }
                Text(info.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isSelected ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.sm)
            .background(isSelected ? info.color.opacity(0.08) : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .strokeBorder(isSelected ? info.color.opacity(0.4) : SpendWiseColors.surfaceBorder, lineWidth: isSelected ? 1.5 : 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func categoryButtonLegacy(_ category: String) -> some View {
        let info = CategoryIcon.info(for: category)
        let isSelected = selectedCategoryName == category && selectedCategoryId.isEmpty

        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.springTight) {
                selectedCategoryId = ""
                selectedCategoryName = category
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(info.color.opacity(isSelected ? 0.25 : 0.12))
                        .frame(width: 40, height: 40)
                    Image(systemName: info.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(info.color)
                }
                Text(info.label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(isSelected ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.sm)
            .background(isSelected ? info.color.opacity(0.08) : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .strokeBorder(isSelected ? info.color.opacity(0.4) : SpendWiseColors.surfaceBorder, lineWidth: isSelected ? 1.5 : 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Frequency

    private var frequencySection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("FREQUENCY")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            HStack(spacing: 0) {
                ForEach(RecurringFrequency.allCases, id: \.self) { freq in
                    Button {
                        HapticFeedback.selection()
                        withAnimation(SpendWiseAnimation.springTight) {
                            frequency = freq
                        }
                    } label: {
                        Text(freq.displayLabel)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(frequency == freq ? .white : SpendWiseColors.textSecondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                frequency == freq
                                    ? SpendWiseColors.accentBlue.opacity(0.25)
                                    : Color.clear
                            )
                            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
            )
        }
    }

    // MARK: - Due Date

    private var dueDateSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NEXT DUE DATE")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)
            DatePicker("", selection: $nextDueDate, displayedComponents: .date)
                .datePickerStyle(.compact)
                .labelsHidden()
                .tint(SpendWiseColors.accentBlue)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .colorScheme(.dark)
        }
    }

    // MARK: - Active Toggle

    private var activeToggleSection: some View {
        HStack {
            Text("Active")
                .font(SpendWiseFont.body)
                .foregroundStyle(SpendWiseColors.textPrimary)
            Spacer()
            Toggle("", isOn: $isActive)
                .labelsHidden()
                .tint(SpendWiseColors.accentBlue)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
        )
    }

    // MARK: - Error

    private func errorView(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(SpendWiseColors.accentRed)
            Text(message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentRed)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpendWiseColors.accentRed.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    // MARK: - Save

    private var saveButton: some View {
        Button {
            Task { await save() }
        } label: {
            HStack(spacing: 8) {
                if isSubmitting {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text(editingRule != nil ? "Save Changes" : "Save Bill")
                    .font(SpendWiseFont.subheadline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(SpendWiseColors.accentBlue)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
        .padding(.top, SpendWiseSpacing.sm)
    }

    private func save() async {
        errorMessage = nil

        let trimmedName = billName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            errorMessage = "Bill name is required."
            return
        }

        guard let amount = Decimal(string: amountText.replacingOccurrences(of: ",", with: "")), amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }

        let draft = RecurringRuleDraft(
            note: trimmedName,
            amount: amount,
            category: selectedCategoryName,
            categoryId: selectedCategoryId.isEmpty ? nil : selectedCategoryId,
            currency: currencyCode,
            frequency: frequency,
            startDate: nextDueDate,
            isActive: isActive
        )

        isSubmitting = true
        defer { isSubmitting = false }

        let success = await onSave(draft)
        if success {
            HapticFeedback.success()
            dismiss()
        } else {
            HapticFeedback.error()
            if errorMessage == nil {
                errorMessage = "Failed to save. Please try again."
            }
        }
    }
}

// MARK: - RecurringFrequency Helpers

extension RecurringFrequency: CaseIterable {
    public static var allCases: [RecurringFrequency] {
        [.daily, .weekly, .monthly, .yearly]
    }

    public var displayLabel: String {
        switch self {
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        }
    }
}
#endif

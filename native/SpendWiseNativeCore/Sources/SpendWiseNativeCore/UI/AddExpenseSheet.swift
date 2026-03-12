#if canImport(SwiftUI)
import SwiftUI

public struct AddExpenseSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var amountText: String = ""
    @State private var selectedCategory: String = "food"
    @State private var note: String = ""
    @State private var date: Date = Date()
    @State private var isRecurring = false
    @State private var recurringFrequency: RecurringFrequency = .monthly
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private let currencyCode: String
    private let editingExpense: Expense?
    private let onSubmit: (ExpenseDraft) async -> Bool

    private let categories = [
        "food", "transport", "rent", "entertainment",
        "education", "shopping", "health", "subscription", "other"
    ]

    public init(
        currencyCode: String = "USD",
        editingExpense: Expense? = nil,
        onSubmit: @escaping (ExpenseDraft) async -> Bool
    ) {
        if let expense = editingExpense {
            _amountText = State(initialValue: "\(expense.amount)")
            _selectedCategory = State(initialValue: expense.category)
            _note = State(initialValue: expense.note)
            _date = State(initialValue: expense.date)
        }
        self.currencyCode = currencyCode
        self.editingExpense = editingExpense
        self.onSubmit = onSubmit
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: SpendWiseSpacing.xxl) {
                    amountSection
                    categoryGrid
                    formFields
                    if editingExpense == nil {
                        recurringSection
                    }
                    if let error = errorMessage {
                        errorView(error)
                    }
                    submitButton
                }
                .padding(SpendWiseSpacing.xl)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
            .navigationTitle(editingExpense != nil ? "Edit Expense" : "New Expense")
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

    // MARK: - Amount

    private var amountSection: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            Text(currencyCode)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)

            TextField("0.00", text: $amountText)
                .font(.system(size: 52, weight: .bold, design: .rounded))
                .foregroundStyle(SpendWiseColors.textPrimary)
                .multilineTextAlignment(.center)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .tint(SpendWiseColors.accentBlue)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.lg)
    }

    // MARK: - Category Grid

    private var categoryGrid: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("CATEGORY")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 3), spacing: SpendWiseSpacing.sm) {
                ForEach(categories, id: \.self) { category in
                    categoryButton(category)
                }
            }
        }
    }

    private func categoryButton(_ category: String) -> some View {
        let info = CategoryIcon.info(for: category)
        let isSelected = selectedCategory == category

        return Button {
            HapticFeedback.selection()
            withAnimation(.spring(response: 0.25)) { selectedCategory = category }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(info.color.opacity(isSelected ? 0.25 : 0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: info.symbol)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(info.color)
                }
                Text(info.label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isSelected ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.md)
            .background(isSelected ? info.color.opacity(0.08) : Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .strokeBorder(isSelected ? info.color.opacity(0.4) : SpendWiseColors.surfaceBorder, lineWidth: isSelected ? 1.5 : 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Form Fields

    private var formFields: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            VStack(alignment: .leading, spacing: 6) {
                Text("NOTE")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)
                TextField("What was this for?", text: $note)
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

            VStack(alignment: .leading, spacing: 6) {
                Text("DATE")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)
                DatePicker("", selection: $date, displayedComponents: .date)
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
    }

    // MARK: - Recurring

    private var recurringSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack {
                Image(systemName: "repeat")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentPurple)
                Text("Recurring Expense")
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Spacer()
                Toggle("", isOn: $isRecurring)
                    .labelsHidden()
                    .tint(SpendWiseColors.accentPurple)
                    .onChange(of: isRecurring) { _, newValue in
                        if newValue { HapticFeedback.selection() }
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

            if isRecurring {
                VStack(alignment: .leading, spacing: 6) {
                    Text("FREQUENCY")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .tracking(1)

                    HStack(spacing: SpendWiseSpacing.sm) {
                        frequencyPill("Daily", frequency: .daily)
                        frequencyPill("Weekly", frequency: .weekly)
                        frequencyPill("Monthly", frequency: .monthly)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: isRecurring)
    }

    private func frequencyPill(_ title: String, frequency: RecurringFrequency) -> some View {
        let isActive = recurringFrequency == frequency
        return Button {
            HapticFeedback.selection()
            recurringFrequency = frequency
        } label: {
            Text(title)
                .font(SpendWiseFont.callout)
                .foregroundStyle(isActive ? .white : SpendWiseColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(isActive ? SpendWiseColors.accentPurple : SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                        .strokeBorder(isActive ? Color.clear : SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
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

    // MARK: - Submit

    private var submitButton: some View {
        Button {
            Task { await submit() }
        } label: {
            HStack(spacing: 8) {
                if isSubmitting {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text(editingExpense != nil ? "Save Changes" : "Add Expense")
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

    private func submit() async {
        errorMessage = nil

        guard let amount = Decimal(string: amountText), amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

        let draft = ExpenseDraft(
            amount: amount,
            category: selectedCategory,
            note: note,
            date: date,
            currency: currencyCode,
            type: .expense,
            isRecurring: isRecurring,
            recurringFrequency: isRecurring ? recurringFrequency : nil
        )

        let success = await onSubmit(draft)
        if success {
            HapticFeedback.success()
            dismiss()
        } else {
            HapticFeedback.error()
            errorMessage = "Failed to save. Please try again."
        }
    }
}
#endif

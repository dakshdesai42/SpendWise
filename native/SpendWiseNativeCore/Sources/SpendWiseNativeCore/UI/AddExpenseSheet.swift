#if canImport(SwiftUI)
import SwiftUI

public struct AddExpenseSheet: View {
    @Environment(\.dismiss) private var dismiss

    @State private var amountText: String = ""
    @State private var selectedCategoryId: String = ""
    @State private var selectedCategoryName: String = "food"
    @State private var note: String = ""
    @State private var date: Date = Date()
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var showDuplicateWarning = false
    @State private var duplicateMatches: [Expense] = []
    @State private var pendingDraft: ExpenseDraft?

    private let currencyCode: String
    private let entryType: EntryType
    private let editingExpense: Expense?
    private let userCategories: [SpendCategory]?
    private let existingExpenses: [Expense]
    private let onSubmit: (ExpenseDraft) async -> Bool

    private static let fallbackCategories = [
        "food", "transport", "rent", "entertainment",
        "education", "shopping", "health", "subscription", "other"
    ]

    public init(
        currencyCode: String = "USD",
        entryType: EntryType = .expense,
        editingExpense: Expense? = nil,
        categories: [SpendCategory]? = nil,
        existingExpenses: [Expense] = [],
        onSubmit: @escaping (ExpenseDraft) async -> Bool
    ) {
        if let expense = editingExpense {
            _amountText = State(initialValue: "\(expense.amount)")
            _selectedCategoryId = State(initialValue: expense.categoryId ?? "")
            _selectedCategoryName = State(initialValue: expense.category)
            _note = State(initialValue: expense.note)
            _date = State(initialValue: expense.date)
        } else if let cats = categories, let first = cats.first {
            _selectedCategoryId = State(initialValue: first.id)
            _selectedCategoryName = State(initialValue: first.name)
        }
        self.currencyCode = currencyCode
        self.entryType = editingExpense?.type ?? entryType
        self.editingExpense = editingExpense
        self.userCategories = categories
        self.existingExpenses = existingExpenses
        self.onSubmit = onSubmit
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: SpendWiseSpacing.xxl) {
                    amountSection
                    categoryGrid
                    formFields
                    if let error = errorMessage {
                        errorView(error)
                    }
                    submitButton
                }
                .padding(SpendWiseSpacing.xl)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
            .navigationTitle(editingExpense != nil ? "Edit \(entryType == .income ? "Income" : "Expense")" : "New Expense")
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
            .alert("Possible Duplicate", isPresented: $showDuplicateWarning) {
                Button("Add Anyway", role: .destructive) {
                    Task { await confirmSubmit() }
                }
                Button("Cancel", role: .cancel) {
                    pendingDraft = nil
                }
            } message: {
                if let match = duplicateMatches.first {
                    let catLabel = CategoryIcon.info(for: CategoryResolver.key(for: match)).label
                    Text("You already added \(CurrencyFormatter.format(match.amount, currencyCode: match.currency)) for \(catLabel) on \(Self.duplicateDateFormatter.string(from: match.date))\(match.note.isEmpty ? "" : " — \"\(match.note)\"")\n\nAre you sure this isn't a duplicate?")
                } else {
                    Text("A similar expense was found. Are you sure this isn't a duplicate?")
                }
            }
        }
    }

    private static let duplicateDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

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
                .onChange(of: amountText) { _, newValue in
                    amountText = formatAmountInput(newValue)
                }

            if let amount = Decimal(string: amountText.replacingOccurrences(of: ",", with: "")), amount > 0 {
                Text(CurrencyFormatter.format(amount, currencyCode: currencyCode))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.lg)
        .animation(.easeInOut(duration: 0.15), value: amountText)
    }

    private func formatAmountInput(_ text: String) -> String {
        let cleaned = text.replacingOccurrences(of: ",", with: "")
        guard !cleaned.isEmpty else { return "" }

        let parts = cleaned.split(separator: ".", maxSplits: 2)
        guard let integerPart = parts.first else { return cleaned }

        let digits = String(integerPart).filter(\.isNumber)
        guard !digits.isEmpty else {
            if cleaned.hasPrefix(".") { return "0." }
            return ""
        }

        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = ","
        formatter.maximumFractionDigits = 0
        let formatted = formatter.string(from: NSNumber(value: Int(digits) ?? 0)) ?? digits

        if parts.count > 1 {
            let decimals = String(parts[1].prefix(2)).filter(\.isNumber)
            return "\(formatted).\(decimals)"
        } else if cleaned.hasSuffix(".") {
            return "\(formatted)."
        }
        return formatted
    }

    // MARK: - Category Grid

    private var categoryGrid: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("CATEGORY")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 3), spacing: SpendWiseSpacing.sm) {
                if let cats = userCategories {
                    ForEach(cats) { cat in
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
            withAnimation(.spring(response: 0.25)) {
                selectedCategoryId = cat.id
                selectedCategoryName = cat.name
            }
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

    private func categoryButtonLegacy(_ category: String) -> some View {
        let info = CategoryIcon.info(for: category)
        let isSelected = selectedCategoryName == category && selectedCategoryId.isEmpty

        return Button {
            HapticFeedback.selection()
            withAnimation(.spring(response: 0.25)) {
                selectedCategoryId = ""
                selectedCategoryName = category
            }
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

        guard let amount = Decimal(string: amountText.replacingOccurrences(of: ",", with: "")), amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }

        let draft = ExpenseDraft(
            amount: amount,
            category: selectedCategoryName,
            categoryId: selectedCategoryId.isEmpty ? nil : selectedCategoryId,
            note: note,
            date: date,
            currency: currencyCode,
            type: entryType
        )

        // Only check duplicates for new entries, not edits
        if editingExpense == nil {
            let matches = findDuplicates(for: draft)
            if !matches.isEmpty {
                HapticFeedback.warning()
                duplicateMatches = matches
                pendingDraft = draft
                showDuplicateWarning = true
                return
            }
        }

        await performSubmit(draft)
    }

    private func confirmSubmit() async {
        guard let draft = pendingDraft else { return }
        pendingDraft = nil
        await performSubmit(draft)
    }

    private func performSubmit(_ draft: ExpenseDraft) async {
        isSubmitting = true
        defer { isSubmitting = false }

        let success = await onSubmit(draft)
        if success {
            HapticFeedback.success()
            dismiss()
        } else {
            HapticFeedback.error()
            errorMessage = "Failed to save. Please try again."
        }
    }

    /// Check for existing expenses with the same amount within ±1 day of the selected date.
    private func findDuplicates(for draft: ExpenseDraft) -> [Expense] {
        let calendar = Calendar.current
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: draft.date) ?? draft.date
        let dayAfter = calendar.date(byAdding: .day, value: 1, to: draft.date) ?? draft.date

        return existingExpenses.filter { expense in
            expense.amount == draft.amount
            && expense.type == draft.type
            && expense.date >= dayBefore
            && expense.date <= dayAfter
        }
    }
}
#endif

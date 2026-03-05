import SwiftUI

struct ExpenseFormView: View {
    let entryType: TransactionType
    var initialData: Expense? = nil
    let onSubmit: (Expense) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var currencyService: CurrencyService

    @State private var amount = ""
    @State private var category = ""
    @State private var note = ""
    @State private var date = Date()
    @State private var isRecurring = false
    @State private var frequency: BillFrequency = .monthly
    @State private var isLoading = false
    @State private var errorMessage: String?

    private var isEditing: Bool { initialData != nil }
    private var isIncomeEntry: Bool { entryType == .income }
    private var categories: [ExpenseCategory] {
        isIncomeEntry ? Constants.incomeCategories : Constants.expenseCategories
    }

    private var numericAmount: Double { Double(amount) ?? 0 }
    private var isValid: Bool { numericAmount > 0 && !category.isEmpty }

    private var title: String {
        if isEditing {
            return isIncomeEntry ? "Edit Income" : "Edit Expense"
        }
        return isIncomeEntry ? "New Income" : "New Expense"
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.surfacePrimary.ignoresSafeArea()

                ScrollView {
                    VStack(spacing: 24) {
                        amountSection
                        categorySection
                        noteSection
                        dateAndRecurringSection
                        submitButton
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear(perform: populateInitialData)
    }

    // MARK: - Amount

    private var amountSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Amount")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.textPrimary)

            HStack(spacing: 8) {
                Text(Constants.currencyMap[currencyService.hostCurrency]?.symbol ?? "$")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(.textSecondary)

                TextField("0.00", text: $amount)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .keyboardType(.decimalPad)
                    .foregroundColor(.textPrimary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .glassSurface()

            if currencyService.hostCurrency != currencyService.homeCurrency && numericAmount > 0 {
                let homeAmount = currencyService.convertToHome(numericAmount)
                Text("≈ \(Formatters.currency(homeAmount, code: currencyService.homeCurrency))")
                    .font(.system(size: 13))
                    .foregroundColor(.textTertiary)
                    .padding(.leading, 4)
            }
        }
    }

    // MARK: - Category

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Category")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.textPrimary)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4), spacing: 12) {
                ForEach(categories) { cat in
                    Button {
                        category = cat.id
                        HapticManager.light()
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .fill(category == cat.id ? cat.color.opacity(0.2) : Color.surfaceTertiary)
                                    .frame(width: 48, height: 48)
                                    .overlay(
                                        Circle()
                                            .stroke(category == cat.id ? cat.color : Color.borderSubtle, lineWidth: category == cat.id ? 2 : 1)
                                    )
                                Text(cat.icon)
                                    .font(.title3)
                            }
                            Text(cat.label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(category == cat.id ? .textPrimary : .textTertiary)
                                .lineLimit(1)
                        }
                    }
                    .scaleEffect(category == cat.id ? 1.05 : 1.0)
                    .animation(.easeInOut(duration: 0.15), value: category)
                }
            }
        }
    }

    // MARK: - Note

    private var noteSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Note")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.textPrimary)
            TextField(isIncomeEntry ? "What is this income for? (Optional)" : "What was this for? (Optional)", text: $note)
                .font(.system(size: 15))
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .glassSurface()
                .foregroundColor(.textPrimary)
        }
    }

    // MARK: - Date & Recurring

    private var dateAndRecurringSection: some View {
        HStack(spacing: 12) {
            // Date picker
            VStack(alignment: .leading, spacing: 8) {
                Text("Date")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.textPrimary)
                DatePicker("", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .tint(.accentPrimary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassSurface()
            }

            // Recurring toggle (expenses only)
            if !isEditing && !isIncomeEntry {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Recurring")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundColor(.textPrimary)
                    Button {
                        isRecurring.toggle()
                        HapticManager.light()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isRecurring ? "repeat.circle.fill" : "repeat.circle")
                                .foregroundColor(isRecurring ? .accentPrimary : .textTertiary)
                            Text(isRecurring ? "On" : "Off")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(isRecurring ? .accentPrimary : .textTertiary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .glassSurface()
                    }
                }
            }
        }

        // Frequency picker (when recurring)
        if isRecurring && !isIncomeEntry {
            VStack(alignment: .leading, spacing: 8) {
                Text("Frequency")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.textPrimary)
                HStack(spacing: 8) {
                    ForEach(BillFrequency.allCases) { freq in
                        Button {
                            frequency = freq
                            HapticManager.selection()
                        } label: {
                            Text(freq.label)
                        }
                        .buttonStyle(PillButtonStyle(isSelected: frequency == freq))
                    }
                }
            }
        }
    }

    // MARK: - Submit

    private var submitButton: some View {
        Button {
            submit()
        } label: {
            Group {
                if isLoading {
                    ProgressView().tint(.white)
                } else {
                    Text(isEditing ? "Save Changes" : (isIncomeEntry ? "Add Income" : "Add Expense"))
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(isValid ? Color.accentPrimary : Color.accentPrimary.opacity(0.5))
            .foregroundColor(.white)
            .cornerRadius(25)
            .shadow(color: .accentPrimary.opacity(0.4), radius: 12, y: 4)
        }
        .disabled(!isValid || isLoading)
        .padding(.top, 8)
    }

    // MARK: - Actions

    private func populateInitialData() {
        guard let data = initialData else { return }
        amount = String(format: "%.2f", data.amount)
        category = data.category
        note = data.note ?? ""
        date = data.date
        isRecurring = data.isRecurring
        if let freq = data.frequency.flatMap({ BillFrequency(rawValue: $0) }) {
            frequency = freq
        }
    }

    private func submit() {
        guard isValid else { return }
        isLoading = true
        HapticManager.success()

        let homeAmount = currencyService.convertToHome(numericAmount)
        let rate = currencyService.getRate(from: currencyService.hostCurrency, to: currencyService.homeCurrency)

        var expense = Expense(
            id: initialData?.id,
            amount: numericAmount,
            amountHome: homeAmount,
            exchangeRate: rate,
            category: category,
            date: date,
            note: note.isEmpty ? nil : note,
            type: entryType,
            isRecurring: isIncomeEntry ? false : isRecurring,
            frequency: !isIncomeEntry && isRecurring ? frequency.rawValue : nil
        )

        Task {
            do {
                try await onSubmit(expense)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
        }
    }
}

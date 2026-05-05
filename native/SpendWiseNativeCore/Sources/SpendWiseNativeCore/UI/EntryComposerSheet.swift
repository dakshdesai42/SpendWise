#if canImport(SwiftUI)
import SwiftUI

// MARK: - EntryComposerSheet

public struct EntryComposerSheet: View {
    public enum Mode { case quick, full }

    @Environment(\.dismiss) private var dismiss

    // MARK: Form State
    @State private var amountText: String = ""
    @State private var merchant: String = ""
    @State private var selectedCategoryId: String = ""
    @State private var selectedCategoryName: String = ""
    @State private var note: String = ""
    @State private var date: Date = Date()
    @State private var isRecurring = false
    @State private var isAvoidable = false
    @State private var recurringFrequency: RecurringFrequency?
    @State private var showMoreDetails: Bool
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var showDuplicateWarning = false
    @State private var duplicateMatches: [Expense] = []
    @State private var pendingDraft: ExpenseDraft?
    @State private var pendingDuplicateMode: DuplicateMode?
    @State private var showNewCategorySheet = false

    @FocusState private var focusedField: Field?

    // MARK: Config
    private let entryType: EntryType
    private let mode: Mode
    private let currencyCode: String
    private let editingExpense: Expense?
    private let userCategories: [SpendCategory]?
    private let recurringRules: [RecurringRule]
    private let existingExpenses: [Expense]
    private let categoryViewModel: CategoryViewModel?
    private let userId: String?
    private let onSubmit: (ExpenseDraft) async -> Bool
    private let onSaveAndAddAnother: ((ExpenseDraft) async -> Bool)?

    private enum Field: Hashable { case amount, merchant, note }
    private enum DuplicateMode { case submit, addAnother }

    // MARK: Category Usage
    @State private var topCategories: [SpendCategory] = []
    @State private var restCategories: [SpendCategory] = []

    // MARK: Last-used category persistence
    @AppStorage("lastCategoryId_expense") private var lastExpenseCategoryId: String = ""
    @AppStorage("lastCategoryId_income") private var lastIncomeCategoryId: String = ""
    @AppStorage("lastCategoryName_expense") private var lastExpenseCategoryName: String = ""
    @AppStorage("lastCategoryName_income") private var lastIncomeCategoryName: String = ""

    private static let fallbackExpenseCategories = [
        "food", "transport", "rent", "entertainment",
        "education", "shopping", "health", "subscription", "other"
    ]
    private static let fallbackIncomeCategories = [
        "salary", "freelance", "investment",
        "gift", "refund", "rental", "other"
    ]
    private static let recurringFrequencies: [RecurringFrequency] = [.weekly, .monthly, .yearly]

    private var accentColor: Color {
        entryType == .income ? SpendWiseColors.accentGreen : SpendWiseColors.accentBlue
    }

    private var fallbackCategories: [String] {
        entryType == .income ? Self.fallbackIncomeCategories : Self.fallbackExpenseCategories
    }

    private var categoryType: CategoryType {
        entryType == .income ? .income : .expense
    }

    private var recurringToggleSubtitle: String {
        if editingExpense?.recurringId != nil {
            return "Changes here will also update the linked recurring bill in Plan."
        }
        return "Turn this on to create a recurring bill in Plan."
    }

    // MARK: - Init

    public init(
        entryType: EntryType = .expense,
        mode: Mode = .quick,
        currencyCode: String = "USD",
        editingExpense: Expense? = nil,
        categories: [SpendCategory]? = nil,
        recurringRules: [RecurringRule] = [],
        existingExpenses: [Expense] = [],
        categoryViewModel: CategoryViewModel? = nil,
        userId: String? = nil,
        onSubmit: @escaping (ExpenseDraft) async -> Bool,
        onSaveAndAddAnother: ((ExpenseDraft) async -> Bool)? = nil
    ) {
        self.entryType = editingExpense?.type == .income ? .income : (editingExpense?.type == .expense ? .expense : entryType)
        self.mode = editingExpense != nil ? .full : mode
        self.currencyCode = currencyCode
        self.editingExpense = editingExpense
        self.userCategories = categories
        self.recurringRules = recurringRules
        self.existingExpenses = existingExpenses
        self.categoryViewModel = categoryViewModel
        self.userId = userId
        self.onSubmit = onSubmit
        self.onSaveAndAddAnother = onSaveAndAddAnother

        let existingRecurringRule = editingExpense.flatMap { expense in
            recurringRules.first { $0.id == expense.recurringId }
        }
        let initialRecurringFrequency: RecurringFrequency?
        if let expense = editingExpense, expense.recurringId != nil {
            initialRecurringFrequency = existingRecurringRule?.frequency
        } else {
            initialRecurringFrequency = .monthly
        }

        // Pre-populate for edits
        if let expense = editingExpense {
            _amountText = State(initialValue: "\(expense.amount)")
            _merchant = State(initialValue: expense.merchant ?? "")
            _selectedCategoryId = State(initialValue: expense.categoryId ?? "")
            _selectedCategoryName = State(initialValue: expense.category)
            _note = State(initialValue: expense.note)
            _date = State(initialValue: expense.date)
            _isRecurring = State(initialValue: expense.isRecurring || existingRecurringRule != nil)
            _isAvoidable = State(initialValue: expense.isAvoidable)
            _recurringFrequency = State(initialValue: initialRecurringFrequency)
            _showMoreDetails = State(initialValue: true)
        } else {
            _isRecurring = State(initialValue: false)
            _recurringFrequency = State(initialValue: .monthly)
            _showMoreDetails = State(initialValue: false)
        }
    }

    // MARK: - Body

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: SpendWiseSpacing.xxl) {
                    amountSection
                    merchantSection
                    categorySection
                    recurringSection
                    avoidableSection
                    detailsSection
                    if let error = errorMessage {
                        errorView(error)
                    }
                    actionButtons
                }
                .padding(SpendWiseSpacing.xl)
            }
            .background(SpendWiseColors.background.ignoresSafeArea())
            .navigationTitle(navigationTitle)
            .interactiveDismissDisabled(isSubmitting)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Next") { advanceFocus() }
                        .font(SpendWiseFont.callout)
                    Button("Done") { focusedField = nil }
                        .font(SpendWiseFont.callout)
                        .fontWeight(.semibold)
                }
                #endif
            }
            #if os(iOS)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
            .alert("Possible Duplicate", isPresented: $showDuplicateWarning) {
                Button("Add Anyway", role: .destructive) {
                    guard beginSubmission() else { return }
                    Task { await confirmSubmit() }
                }
                Button("Cancel", role: .cancel) {
                    pendingDraft = nil
                    pendingDuplicateMode = nil
                }
            } message: {
                duplicateAlertMessage
            }
            .sheet(isPresented: $showNewCategorySheet) {
                CategoryEditSheet(type: categoryType) { name, icon, colorHex in
                    guard let vm = categoryViewModel, let uid = userId else { return false }
                    let success = await vm.addCategory(userId: uid, name: name, type: categoryType, icon: icon, colorHex: colorHex)
                    if success {
                        // Auto-select the newly created category
                        if let newCat = vm.categories.last(where: { $0.name == name && $0.type == categoryType }) {
                            selectedCategoryId = newCat.id
                            selectedCategoryName = newCat.name
                            rebuildCategoryRanking()
                        }
                    }
                    return success
                }
            }
            .onAppear {
                setupInitialCategory()
                rebuildCategoryRanking()
                if editingExpense == nil {
                    focusedField = .amount
                }
            }
        }
    }

    private var navigationTitle: String {
        if editingExpense != nil {
            return "Edit \(entryType == .income ? "Income" : "Expense")"
        }
        return entryType == .income ? "New Income" : "New Expense"
    }

    // MARK: - Amount Section

    private var amountSection: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            Text(currencyCode)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)

            TextField("0.00", text: $amountText)
                .focused($focusedField, equals: .amount)
                .font(SpendWiseFont.heroAmount)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .accessibilityLabel("Amount in \(currencyCode)")
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .tint(accentColor)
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
        .animation(SpendWiseAnimation.snappy, value: amountText)
    }

    // MARK: - Merchant Section

    private var merchantSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entryType == .income ? "SOURCE / PAYEE" : "MERCHANT / PAYEE")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            TextField(entryType == .income ? "e.g. Employer, Client" : "e.g. Starbucks, Amazon", text: $merchant)
                .focused($focusedField, equals: .merchant)
                .font(SpendWiseFont.body)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .tint(accentColor)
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

    // MARK: - Category Section

    private var categorySection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            // Top recent categories (if any)
            if !topCategories.isEmpty {
                Text("RECENT")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: SpendWiseSpacing.sm) {
                        ForEach(topCategories) { cat in
                            quickCategoryChip(cat)
                        }
                    }
                }
            }

            // Full category grid
            Text("CATEGORY")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(), spacing: SpendWiseSpacing.sm), count: 3),
                spacing: SpendWiseSpacing.sm
            ) {
                if let cats = activeCategories {
                    ForEach(cats) { cat in
                        categoryButtonEntity(cat)
                    }
                } else {
                    ForEach(fallbackCategories, id: \.self) { category in
                        categoryButtonLegacy(category)
                    }
                }

                // Inline "+ New" button
                if categoryViewModel != nil && userId != nil {
                    newCategoryButton
                }
            }
        }
    }

    private var activeCategories: [SpendCategory]? {
        guard let cats = userCategories else { return nil }
        return cats.filter { $0.type == categoryType && !$0.isArchived }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    private func quickCategoryChip(_ cat: SpendCategory) -> some View {
        let info = CategoryIcon.info(for: cat)
        let isSelected = selectedCategoryId == cat.id

        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.springTight) {
                selectedCategoryId = cat.id
                selectedCategoryName = cat.name
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: info.symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(info.color)
                Text(info.label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isSelected ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isSelected ? info.color.opacity(0.15) : SpendWiseColors.surface)
            .clipShape(Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(isSelected ? info.color.opacity(0.4) : SpendWiseColors.surfaceBorder, lineWidth: isSelected ? 1.5 : 0.5)
            )
        }
        .buttonStyle(.plain)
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
            withAnimation(SpendWiseAnimation.springTight) {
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

    private var newCategoryButton: some View {
        Button {
            HapticFeedback.selection()
            showNewCategorySheet = true
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(SpendWiseColors.surface)
                        .frame(width: 44, height: 44)
                    Image(systemName: "plus")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                Text("New")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.md)
            .background(Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .strokeBorder(SpendWiseColors.surfaceBorder.opacity(0.5), lineWidth: 0.5)
                    .foregroundStyle(.clear)
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - More Details

    @ViewBuilder
    private var recurringSection: some View {
        if entryType == .expense {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                Text("RECURRING")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)

                Toggle(isOn: recurringToggleBinding) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Track in Bills automatically")
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        Text(recurringToggleSubtitle)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                }
                .toggleStyle(SwitchToggleStyle(tint: accentColor))
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                        .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                )

                if isRecurring {
                    VStack(alignment: .leading, spacing: 8) {
                        if recurringFrequency == nil {
                            Text("Current frequency isn't loaded yet. Save to keep the existing bill cadence, or choose a new one.")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textSecondary)
                        }

                        Text("FREQUENCY")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .tracking(1)

                        HStack(spacing: SpendWiseSpacing.sm) {
                            ForEach(Self.recurringFrequencies, id: \.self) { frequency in
                                recurringFrequencyButton(frequency)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .animation(SpendWiseAnimation.snappy, value: isRecurring)
        }
    }

    private var recurringToggleBinding: Binding<Bool> {
        Binding(
            get: { isRecurring },
            set: { newValue in
                isRecurring = newValue
                if newValue, recurringFrequency == nil {
                    recurringFrequency = .monthly
                }
            }
        )
    }

    private func recurringFrequencyButton(_ frequency: RecurringFrequency) -> some View {
        let isSelected = recurringFrequency == frequency

        return Button {
            HapticFeedback.selection()
            recurringFrequency = frequency
        } label: {
            Text(frequency.entryComposerLabel)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSelected ? .white : SpendWiseColors.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(isSelected ? accentColor.opacity(0.9) : SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                        .strokeBorder(isSelected ? accentColor.opacity(0.35) : SpendWiseColors.surfaceBorder, lineWidth: isSelected ? 1.2 : 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var avoidableSection: some View {
        if entryType == .expense {
            Toggle(isOn: $isAvoidable) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Avoidable")
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text("Mark if this expense could have been avoided.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            .toggleStyle(SwitchToggleStyle(tint: .orange))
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

    private var detailsSection: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            if mode == .quick && editingExpense == nil {
                Button {
                    withAnimation(SpendWiseAnimation.spring) {
                        showMoreDetails.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showMoreDetails ? "chevron.down" : "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                        Text("More Details")
                            .font(SpendWiseFont.callout)
                    }
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
            }

            if showMoreDetails || mode == .full || editingExpense != nil {
                VStack(spacing: SpendWiseSpacing.lg) {
                    // Note field
                    VStack(alignment: .leading, spacing: 6) {
                        Text("NOTE")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .tracking(1)
                        TextField("Add a note (optional)", text: $note)
                            .focused($focusedField, equals: .note)
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .tint(accentColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(SpendWiseColors.surface)
                            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                                    .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                            )
                    }

                    // Date picker
                    VStack(alignment: .leading, spacing: 6) {
                        Text("DATE")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .tracking(1)
                        DatePicker("", selection: $date, displayedComponents: .date)
                            .datePickerStyle(.compact)
                            .labelsHidden()
                            .tint(accentColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(SpendWiseColors.surface)
                            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                            .colorScheme(.dark)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    // MARK: - Error View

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

    // MARK: - Action Buttons

    private var actionButtons: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            // Primary submit
            Button {
                guard beginSubmission() else { return }
                Task { await submit() }
            } label: {
                HStack(spacing: 8) {
                    if isSubmitting {
                        ProgressView()
                            .tint(.white)
                            .controlSize(.small)
                    }
                    Text(submitLabel)
                        .font(SpendWiseFont.subheadline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(accentColor)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isSubmitting)

            // "Save & Add Another" — only in quick mode for new entries
            if editingExpense == nil, let saveAndAdd = onSaveAndAddAnother {
                Button {
                    guard beginSubmission() else { return }
                    Task { await submitAndAddAnother(saveAndAdd) }
                } label: {
                    Text("Save & Add Another")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(accentColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(accentColor.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                                .strokeBorder(accentColor.opacity(0.25), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(isSubmitting)
            }
        }
        .padding(.top, SpendWiseSpacing.sm)
    }

    private var submitLabel: String {
        if editingExpense != nil { return "Save Changes" }
        return entryType == .income ? "Add Income" : "Add Expense"
    }

    // MARK: - Duplicate Alert

    private var duplicateAlertMessage: Text {
        if let match = duplicateMatches.first {
            let catLabel = CategoryIcon.info(for: CategoryResolver.key(for: match)).label
            return Text("You already added \(CurrencyFormatter.format(match.amount, currencyCode: match.currency)) for \(catLabel) on \(Self.duplicateDateFormatter.string(from: match.date))\(match.note.isEmpty ? "" : " — \"\(match.note)\"")\n\nAre you sure this isn't a duplicate?")
        } else {
            return Text("A similar entry was found. Are you sure this isn't a duplicate?")
        }
    }

    private static let duplicateDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .none
        return f
    }()

    // MARK: - Logic

    private func setupInitialCategory() {
        guard editingExpense == nil else { return }

        // Try to restore last-used category
        let lastId = entryType == .income ? lastIncomeCategoryId : lastExpenseCategoryId
        let lastName = entryType == .income ? lastIncomeCategoryName : lastExpenseCategoryName

        if !lastId.isEmpty, let cats = activeCategories, cats.contains(where: { $0.id == lastId }) {
            selectedCategoryId = lastId
            selectedCategoryName = lastName
        } else if let cats = activeCategories, let first = cats.first {
            selectedCategoryId = first.id
            selectedCategoryName = first.name
        } else {
            selectedCategoryName = fallbackCategories.first ?? ""
        }
    }

    private func rebuildCategoryRanking() {
        guard let cats = activeCategories else {
            topCategories = []
            restCategories = []
            return
        }
        let (top, rest) = CategoryUsageRanker.ranked(
            categories: cats,
            recentExpenses: existingExpenses,
            limit: 4
        )
        topCategories = top
        restCategories = rest
    }

    private func advanceFocus() {
        switch focusedField {
        case .amount: focusedField = .merchant
        case .merchant:
            if showMoreDetails || mode == .full {
                focusedField = .note
            } else {
                focusedField = nil
            }
        case .note: focusedField = nil
        case nil: break
        }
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

    // MARK: - Submit

    private func beginSubmission() -> Bool {
        guard !isSubmitting else { return false }
        isSubmitting = true
        return true
    }

    private func submit() async {
        defer { isSubmitting = false }

        guard let draft = buildDraft() else { return }

        // Only check duplicates for new entries
        if editingExpense == nil {
            let matches = findDuplicates(for: draft)
            if !matches.isEmpty {
                HapticFeedback.warning()
                duplicateMatches = matches
                pendingDraft = draft
                pendingDuplicateMode = .submit
                showDuplicateWarning = true
                return
            }
        }

        await performSubmit(draft)
    }

    private func submitAndAddAnother(_ handler: @escaping (ExpenseDraft) async -> Bool) async {
        defer { isSubmitting = false }

        guard let draft = buildDraft() else { return }

        // Check duplicates
        let matches = findDuplicates(for: draft)
        if !matches.isEmpty {
            HapticFeedback.warning()
            duplicateMatches = matches
            pendingDraft = draft
            pendingDuplicateMode = .addAnother
            showDuplicateWarning = true
            return
        }

        let success = await handler(draft)
        if success {
            HapticFeedback.success()
            persistLastUsedCategory()
            resetForNextEntry()
        } else {
            HapticFeedback.error()
            errorMessage = "Failed to save. Please try again."
        }
    }

    private func confirmSubmit() async {
        defer { isSubmitting = false }

        guard let draft = pendingDraft else { return }
        pendingDraft = nil
        let mode = pendingDuplicateMode ?? .submit
        pendingDuplicateMode = nil

        switch mode {
        case .submit:
            await performSubmit(draft)
        case .addAnother:
            guard let handler = onSaveAndAddAnother else {
                await performSubmit(draft)
                return
            }
            let success = await handler(draft)
            if success {
                HapticFeedback.success()
                persistLastUsedCategory()
                resetForNextEntry()
            } else {
                HapticFeedback.error()
                errorMessage = "Failed to save. Please try again."
            }
        }
    }

    private func performSubmit(_ draft: ExpenseDraft) async {
        let success = await onSubmit(draft)
        if success {
            HapticFeedback.success()
            persistLastUsedCategory()
            dismiss()
        } else {
            HapticFeedback.error()
            errorMessage = "Failed to save. Please try again."
        }
    }

    private func buildDraft() -> ExpenseDraft? {
        errorMessage = nil

        guard let amount = Decimal(string: amountText.replacingOccurrences(of: ",", with: "")), amount > 0 else {
            errorMessage = "Enter a valid amount."
            return nil
        }

        return ExpenseDraft(
            amount: amount,
            category: selectedCategoryName,
            categoryId: selectedCategoryId.isEmpty ? nil : selectedCategoryId,
            note: note,
            merchant: merchant,
            date: date,
            currency: currencyCode,
            type: entryType,
            isRecurring: entryType == .expense ? isRecurring : false,
            isAvoidable: entryType == .expense ? isAvoidable : false,
            recurringFrequency: entryType == .expense && isRecurring ? recurringFrequency : nil,
            recurringId: editingExpense?.recurringId
        )
    }

    private func persistLastUsedCategory() {
        if entryType == .income {
            lastIncomeCategoryId = selectedCategoryId
            lastIncomeCategoryName = selectedCategoryName
        } else {
            lastExpenseCategoryId = selectedCategoryId
            lastExpenseCategoryName = selectedCategoryName
        }
    }

    private func resetForNextEntry() {
        // Keep category selection, reset everything else
        amountText = ""
        merchant = ""
        note = ""
        date = Date()
        isRecurring = false
        isAvoidable = false
        recurringFrequency = .monthly
        errorMessage = nil
        showMoreDetails = false
        focusedField = .amount
    }

    // MARK: - Duplicate Detection

    private func findDuplicates(for draft: ExpenseDraft) -> [Expense] {
        let calendar = Calendar.current
        let dayBefore = calendar.date(byAdding: .day, value: -1, to: draft.date) ?? draft.date
        let dayAfter = calendar.date(byAdding: .day, value: 1, to: draft.date) ?? draft.date
        let draftMerchantKey = duplicateMerchantKey(for: draft)
        let draftNoteKey = normalizedDuplicateKey(draft.note)
        let draftCategoryKey = duplicateCategoryKey(for: draft)

        return existingExpenses.filter { expense in
            guard expense.amount == draft.amount,
                  expense.type == draft.type,
                  expense.date >= dayBefore,
                  expense.date <= dayAfter else {
                return false
            }

            let expenseMerchantKey = duplicateMerchantKey(for: expense)
            if !draftMerchantKey.isEmpty || !expenseMerchantKey.isEmpty {
                return !draftMerchantKey.isEmpty && draftMerchantKey == expenseMerchantKey
            }

            if !draftNoteKey.isEmpty {
                return draftCategoryKey == CategoryResolver.key(for: expense)
                    && draftNoteKey == normalizedDuplicateKey(expense.note)
            }

            return draftCategoryKey == CategoryResolver.key(for: expense)
        }
    }

    private func duplicateMerchantKey(for draft: ExpenseDraft) -> String {
        let trimmedMerchant = draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMerchant.isEmpty else { return "" }
        let displayName = MerchantNormalizer.normalizedDisplayName(
            from: trimmedMerchant,
            category: draft.category,
            type: draft.type
        )
        return normalizedDuplicateKey(displayName)
    }

    private func duplicateMerchantKey(for expense: Expense) -> String {
        let trimmedMerchant = (expense.merchant ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedMerchant.isEmpty else { return "" }
        return normalizedDuplicateKey(expense.cleanedMerchantName)
    }

    private func duplicateCategoryKey(for draft: ExpenseDraft) -> String {
        if let categoryId = draft.categoryId,
           !categoryId.isEmpty,
           categoryId.hasPrefix("system_") {
            return categoryId.lowercased()
        }
        return draft.category.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func normalizedDuplicateKey(_ value: String) -> String {
        value
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .lowercased()
            .replacingOccurrences(of: #"[^\p{L}\p{N}]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private extension RecurringFrequency {
    var entryComposerLabel: String {
        switch self {
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        case .yearly: return "Yearly"
        case .daily: return "Daily"
        }
    }
}
#endif

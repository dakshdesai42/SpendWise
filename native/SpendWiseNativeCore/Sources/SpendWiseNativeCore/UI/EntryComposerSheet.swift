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
    @State private var showMoreDetails: Bool
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var showDuplicateWarning = false
    @State private var duplicateMatches: [Expense] = []
    @State private var pendingDraft: ExpenseDraft?
    @State private var showNewCategorySheet = false

    @FocusState private var focusedField: Field?

    // MARK: Config
    private let entryType: EntryType
    private let mode: Mode
    private let currencyCode: String
    private let editingExpense: Expense?
    private let userCategories: [SpendCategory]?
    private let existingExpenses: [Expense]
    private let categoryViewModel: CategoryViewModel?
    private let userId: String?
    private let onSubmit: (ExpenseDraft) async -> Bool
    private let onSaveAndAddAnother: ((ExpenseDraft) async -> Bool)?

    private enum Field: Hashable { case amount, merchant, note }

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

    private var accentColor: Color {
        entryType == .income ? SpendWiseColors.accentGreen : SpendWiseColors.accentBlue
    }

    private var fallbackCategories: [String] {
        entryType == .income ? Self.fallbackIncomeCategories : Self.fallbackExpenseCategories
    }

    private var categoryType: CategoryType {
        entryType == .income ? .income : .expense
    }

    // MARK: - Init

    public init(
        entryType: EntryType = .expense,
        mode: Mode = .quick,
        currencyCode: String = "USD",
        editingExpense: Expense? = nil,
        categories: [SpendCategory]? = nil,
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
        self.existingExpenses = existingExpenses
        self.categoryViewModel = categoryViewModel
        self.userId = userId
        self.onSubmit = onSubmit
        self.onSaveAndAddAnother = onSaveAndAddAnother

        // Pre-populate for edits
        if let expense = editingExpense {
            _amountText = State(initialValue: "\(expense.amount)")
            _merchant = State(initialValue: expense.merchant ?? "")
            _selectedCategoryId = State(initialValue: expense.categoryId ?? "")
            _selectedCategoryName = State(initialValue: expense.category)
            _note = State(initialValue: expense.note)
            _date = State(initialValue: expense.date)
            _showMoreDetails = State(initialValue: true)
        } else {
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
                    Task { await confirmSubmit() }
                }
                Button("Cancel", role: .cancel) {
                    pendingDraft = nil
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
                .font(.system(size: 52, weight: .bold, design: .rounded))
                .foregroundStyle(accentColor)
                .multilineTextAlignment(.center)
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
        .animation(.easeInOut(duration: 0.15), value: amountText)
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
            withAnimation(.spring(response: 0.25)) {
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

    private var detailsSection: some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            if mode == .quick && editingExpense == nil {
                Button {
                    withAnimation(.spring(response: 0.3)) {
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

    private func submit() async {
        guard let draft = buildDraft() else { return }

        // Only check duplicates for new entries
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

    private func submitAndAddAnother(_ handler: @escaping (ExpenseDraft) async -> Bool) async {
        guard let draft = buildDraft() else { return }

        // Check duplicates
        let matches = findDuplicates(for: draft)
        if !matches.isEmpty {
            HapticFeedback.warning()
            duplicateMatches = matches
            pendingDraft = draft
            showDuplicateWarning = true
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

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
            type: entryType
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
        errorMessage = nil
        showMoreDetails = false
        focusedField = .amount
    }

    // MARK: - Duplicate Detection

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

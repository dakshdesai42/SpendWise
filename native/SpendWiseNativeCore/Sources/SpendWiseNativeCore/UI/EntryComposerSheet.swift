#if canImport(SwiftUI)
import SwiftUI

// MARK: - EntryComposerSheet
//
// ONE CANVAS. The entry itself is the form: a hero amount you type on an
// in-app keypad (with quick math), a merchant line, and chips for category,
// date, repeats, avoidable, and note. The magic bar up top can fill any of
// it from one phrase; smart fill from history fills the rest — visibly,
// with one-tap undo. Add and edit are the same screen.
//
// Ownership rules keep three writers from fighting over one field:
//   - command-parsed values OWN a field until the user edits it directly
//   - direct edits revoke command ownership AND block Smart Fill
//   - Smart Fill only ever touches fields neither of the above claimed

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
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var showDuplicateWarning = false
    @State private var duplicateMatches: [Expense] = []
    @State private var pendingDraft: ExpenseDraft?
    @State private var pendingDuplicateMode: DuplicateMode?
    @State private var showNewCategorySheet = false

    // MARK: Canvas State
    @State private var showAllCategories = false
    @State private var showDatePicker = false
    @State private var showNoteField: Bool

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
    /// Learned merchant→category model (on-device). Used as a fallback when
    /// history cannot provide a stronger smart-fill suggestion.
    private let onSuggestCategory: ((String) -> CategorySuggestion?)?
    /// TRIP MODE: name + switch action. When set (and not editing), a quiet
    /// hint offers to log this into the active trip instead.
    private let tripSuggestion: (name: String, onSwitch: () -> Void)?

    private enum Field: Hashable { case quickAdd, amount, merchant, note }
    private enum DuplicateMode { case submit, addAnother }

    // MARK: Category Usage
    @State private var topCategories: [SpendCategory] = []
    @State private var restCategories: [SpendCategory] = []

    // MARK: Magic bar (command field)
    @State private var quickAddText: String = ""
    @State private var parsedQuickEntry: ParsedQuickEntry?
    /// Debounces the magic-bar parse+apply so a fast typist doesn't run the
    /// full parser on every character.
    @State private var quickParseTask: Task<Void, Never>?
    @State private var isApplyingQuickAdd = false
    /// onChange is delivered asynchronously — after `isApplyingQuickAdd`
    /// has already been reset. These markers carry "the machine just wrote
    /// exactly this value" across that gap, so live parsing keeps ownership
    /// while the user keeps typing the phrase.
    @State private var machineAmountWrite: String?
    @State private var machineMerchantWrite: String?
    @State private var commandOwnsAmount = false
    @State private var commandOwnsDate = false
    @State private var commandOwnsMerchant = false
    @State private var commandOwnsRecurring = false
    /// True while the Repeats chip was armed by picking a subscription
    /// category rather than by the user. Lets the offer be withdrawn if the
    /// category changes, and dropped the moment the user takes the chip.
    @State private var categoryOwnsRecurring = false

    // MARK: Smart Fill
    @State private var smartFillSuggestion: SmartExpenseFillSuggestion?
    @State private var categorySuggestion: CategorySuggestion?
    /// Debounces merchant intelligence: one in-flight task, cancelled by
    /// the next keystroke, so typing never races the catalog or history.
    @State private var smartFillTask: Task<Void, Never>?
    @State private var userPickedCategory = false
    @State private var userEditedAmount = false
    @State private var userEditedDate = false
    @State private var isApplyingSmartFill = false
    @State private var smartFilledAmount = false
    @State private var smartFilledDate = false
    @State private var smartFilledCategory = false
    @State private var amountBeforeSmartFill = ""
    @State private var dateBeforeSmartFill = Date()
    @State private var categoryIdBeforeSmartFill = ""
    @State private var categoryNameBeforeSmartFill = ""

    // MARK: Persistence
    @AppStorage("lastCategoryId_expense") private var lastExpenseCategoryId: String = ""
    @AppStorage("lastCategoryId_income") private var lastIncomeCategoryId: String = ""
    @AppStorage("lastCategoryName_expense") private var lastExpenseCategoryName: String = ""
    @AppStorage("lastCategoryName_income") private var lastIncomeCategoryName: String = ""
    /// Magic-bar coaching fades out after a few sessions.
    @AppStorage("quickAddCoachSessions") private var coachSessions: Int = 0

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
            return "Changes here also update the linked bill in Plan."
        }
        return "Creates a recurring bill in Plan."
    }

    private var isNewEntry: Bool { editingExpense == nil }

    private var showsMagicBar: Bool { mode == .quick && isNewEntry }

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
        onSaveAndAddAnother: ((ExpenseDraft) async -> Bool)? = nil,
        onSuggestCategory: ((String) -> CategorySuggestion?)? = nil,
        tripSuggestion: (name: String, onSwitch: () -> Void)? = nil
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
        self.onSuggestCategory = onSuggestCategory
        self.tripSuggestion = tripSuggestion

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
            _showNoteField = State(initialValue: !expense.note.isEmpty)
        } else {
            _isRecurring = State(initialValue: false)
            _recurringFrequency = State(initialValue: .monthly)
            _showNoteField = State(initialValue: false)
        }
    }

    // MARK: - Body

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    if showsMagicBar {
                        magicBar
                    }
                    smartFillUndoPill
                    if let tripSuggestion, editingExpense == nil {
                        tripHint(tripSuggestion)
                    }
                    entryCard
                    if let error = errorMessage {
                        errorView(error)
                    }
                }
                .padding(SpendWiseSpacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .spendWiseScreenBackground()
            .navigationTitle(navigationTitle)
            .interactiveDismissDisabled(isSubmitting)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomDock }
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
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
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
                            applyCategory(
                                categoryKey: newCat.name,
                                categoryId: newCat.id,
                                markUserPicked: true
                            )
                            rebuildCategoryRanking()
                        }
                    }
                    return success
                }
            }
            .onAppear {
                setupInitialCategory()
                rebuildCategoryRanking()
                if isNewEntry {
                    // Phrase-first: the magic bar opens focused with the
                    // keyboard up. One line in, everything below fills in
                    // for the user to confirm — or tap to edit.
                    focusedField = showsMagicBar ? .quickAdd : .amount
                    if showsMagicBar, coachSessions < 5 {
                        coachSessions += 1
                    }
                    AnalyticsTracker.shared.track(.addExpenseStarted(
                        type: entryType.rawValue,
                        mode: mode == .quick ? "quick" : "full"
                    ))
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

    // MARK: - Magic bar

    private static let expensePlaceholders = [
        "starbucks 6.50 june 5",
        "chai 20 daily",
        "uber 250 yesterday",
        "netflix 199 monthly"
    ]
    private static let incomePlaceholders = [
        "salary 50000 yesterday",
        "freelance 12000 june 1"
    ]

    private var magicPlaceholder: String {
        let options = entryType == .income ? Self.incomePlaceholders : Self.expensePlaceholders
        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 0
        return options[day % options.count]
    }

    private var magicBar: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            HStack(spacing: SpendWiseSpacing.md) {
                Image(systemName: "sparkles")
                    .font(SpendWiseFont.scaled(size: 16, weight: .medium))
                    .foregroundStyle(accentColor)

                TextField(magicPlaceholder, text: $quickAddText)
                    .focused($focusedField, equals: .quickAdd)
                    .font(SpendWiseFont.headline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(accentColor)
                    .autocorrectionDisabled()
                    .onChange(of: quickAddText) { _, newValue in
                        quickParseTask?.cancel()
                        quickParseTask = Task {
                            try? await Task.sleep(nanoseconds: 130_000_000)
                            guard !Task.isCancelled, quickAddText == newValue else { return }
                            parsedQuickEntry = QuickEntryParser.parse(newValue)
                            applyParsedLive(parsedQuickEntry)
                        }
                    }
                    .onSubmit {
                        // Return: jump to whatever's missing, or settle.
                        if amountText.isEmpty {
                            focusedField = .amount
                        } else {
                            focusedField = nil
                        }
                    }
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, SpendWiseSpacing.lg)
            .background(SpendWiseColors.surface)
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .strokeBorder(
                        parsedQuickEntry != nil ? accentColor.opacity(0.5) : SpendWiseColors.surfaceBorder,
                        lineWidth: parsedQuickEntry != nil ? 1.5 : 0.5
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            .accessibilityLabel("Magic bar. Type the whole entry in one line — amount, place, and when.")

            // Recognition surfaces right under the cursor, autocorrect-style:
            // a faint, color-coded read-back of what the phrase parsed to.
            // Tapping it accepts and reveals the filled card below.
            if parsedQuickEntry != nil {
                ghostInterpretationLine
            } else {
                coachingRow
            }
        }
        .animation(SpendWiseAnimation.quick, value: parsedQuickEntry)
    }

    // MARK: - Ghost interpretation line

    /// A single faint sentence beneath the magic bar — "→ ₹199 · Netflix ·
    /// Monthly" — with each recognized piece tinted by its role, so the user
    /// sees the app reading them as they type. Tap to accept (drops the
    /// keyboard so the filled card is visible).
    @ViewBuilder
    private var ghostInterpretationLine: some View {
        if let parsed = parsedQuickEntry, let line = interpretationText(parsed) {
            Button {
                HapticFeedback.light()
                focusedField = nil
            } label: {
                Text(line)
                    .font(SpendWiseFont.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.spendWiseTappable)
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityLabel("Understood as \(plainInterpretation(parsed)). Tap to accept.")
        }
    }

    /// Builds the color-coded read-back. Amount rides the accent, the merchant
    /// stays primary text, and the date/cadence takes the cyan "when" tint —
    /// the same role colors used across the sheet.
    private func interpretationText(_ parsed: ParsedQuickEntry) -> AttributedString? {
        var segments: [(text: String, color: Color)] = []
        if let amount = parsed.amount {
            segments.append((CurrencyFormatter.format(amount, currencyCode: currencyCode), accentColor))
        }
        let merchant = parsed.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if !merchant.isEmpty {
            segments.append((merchant.capitalized, SpendWiseColors.textPrimary))
        }
        if let whenText = interpretationWhenText(parsed) {
            segments.append((whenText, SpendWiseColors.accentCyan))
        }
        guard !segments.isEmpty else { return nil }

        var arrow = AttributedString("→  ")
        arrow.foregroundColor = SpendWiseColors.textTertiary
        var result = arrow
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                var separator = AttributedString("  ·  ")
                separator.foregroundColor = SpendWiseColors.textTertiary
                result.append(separator)
            }
            var piece = AttributedString(segment.text)
            piece.foregroundColor = segment.color
            result.append(piece)
        }
        return result
    }

    /// Plain, uncolored version for VoiceOver.
    private func plainInterpretation(_ parsed: ParsedQuickEntry) -> String {
        var parts: [String] = []
        if let amount = parsed.amount {
            parts.append(CurrencyFormatter.format(amount, currencyCode: currencyCode))
        }
        let merchant = parsed.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if !merchant.isEmpty { parts.append(merchant.capitalized) }
        if let whenText = interpretationWhenText(parsed) { parts.append(whenText) }
        return parts.joined(separator: ", ")
    }

    /// "Today/Yesterday/Tomorrow" when close, the cadence word when recurring,
    /// otherwise a short date. Nil when the phrase carried nothing time-related.
    private func interpretationWhenText(_ parsed: ParsedQuickEntry) -> String? {
        if let recurrence = parsed.recurrence,
           let frequency = RecurringFrequency(rawValue: recurrence) {
            return frequency.rawValue.capitalized
        }
        guard let date = parsed.date else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if calendar.isDateInTomorrow(date) { return "Tomorrow" }
        return Self.interpretationDateFormatter.string(from: date)
    }

    private static let interpretationDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter
    }()

    /// First few sessions: tappable ghost examples that demonstrate the
    /// magic bar by doing, not explaining.
    @ViewBuilder
    private var coachingRow: some View {
        if coachSessions <= 3, quickAddText.isEmpty {
            HStack(spacing: SpendWiseSpacing.sm) {
                Text("Try")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                ForEach(coachExamples, id: \.self) { example in
                    Button {
                        HapticFeedback.light()
                        quickAddText = example
                        focusedField = .quickAdd
                    } label: {
                        Text("\u{201C}\(example)\u{201D}")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(accentColor)
                            .padding(.horizontal, SpendWiseSpacing.md)
                            .padding(.vertical, 5)
                            .background(accentColor.opacity(0.08))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.spendWiseTappable)
                }
            }
            .transition(.opacity)
        } else {
            Text("Type it in one line — amount, place, and when.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
    }

    private var coachExamples: [String] {
        entryType == .income
            ? ["salary 50000 yesterday"]
            : ["chai 20 daily", "uber 250 yesterday"]
    }

    // MARK: - Hero amount

    private var heroAmount: some View {
        VStack(spacing: 6) {
            Text(currencyCode)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .tracking(1)

            TextField("0", text: $amountText)
                .focused($focusedField, equals: .amount)
                .font(SpendWiseFont.largeTitle)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .tint(accentColor)
                .accessibilityLabel("Amount in \(currencyCode)")
                .onChange(of: amountText) { _, newValue in
                    let formatted = formatAmountInput(newValue)
                    if amountText != formatted {
                        amountText = formatted
                    }
                    // The machine wrote this value — consume the marker and
                    // keep the magic bar's ownership intact.
                    if formatted == machineAmountWrite {
                        machineAmountWrite = nil
                        return
                    }
                    guard !isApplyingSmartFill, !isApplyingQuickAdd else { return }
                    // Direct edit: revoke every other writer.
                    userEditedAmount = !formatted.isEmpty
                    smartFilledAmount = false
                    commandOwnsAmount = false
                }

            HStack(spacing: 6) {
                if let amount = Decimal(moneyInput: amountText), amount > 0 {
                    Text(CurrencyFormatter.format(amount, currencyCode: currencyCode))
                        .font(SpendWiseFont.moneyCaption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
                if smartFilledAmount {
                    HStack(spacing: 3) {
                        Image(systemName: "sparkles")
                            .font(.caption2)
                        Text("from history")
                            .font(SpendWiseFont.label)
                    }
                    .foregroundStyle(accentColor)
                }
            }
            .animation(SpendWiseAnimation.quick, value: smartFilledAmount)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SpendWiseSpacing.lg)
        .animation(SpendWiseAnimation.snappy, value: amountText)
    }

    // MARK: - Smart fill undo

    /// Smart Fill announces itself and offers a single undo — trust is the
    /// currency in a money app. Reverts every field it touched.
    @ViewBuilder
    private var smartFillUndoPill: some View {
        if smartFilledAmount || smartFilledDate || smartFilledCategory {
            HStack(spacing: SpendWiseSpacing.sm) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(accentColor)
                Text(smartFillNoticeText)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    HapticFeedback.light()
                    withAnimation(SpendWiseAnimation.quick) {
                        clearSmartFill(restoreFields: true)
                    }
                } label: {
                    Text("Undo")
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                }
                .buttonStyle(.spendWiseTappable)
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, SpendWiseSpacing.sm)
            .background(accentColor.opacity(0.07))
            .clipShape(Capsule())
            .transition(.opacity.combined(with: .move(edge: .top)))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(smartFillNoticeText). Double tap Undo to revert.")
        }
    }

    private var smartFillNoticeText: String {
        if let suggestion = smartFillSuggestion {
            let noun = suggestion.matchCount == 1 ? "entry" : "entries"
            return "Filled from \(suggestion.matchCount) past \(noun)"
        }
        return "Category filled from your history"
    }

    // MARK: - Entry card (the form IS the entry)

    /// TRIP MODE hint: one tap swaps this personal entry for a split into
    /// the active trip — where a purchase made on a trip usually belongs.
    private func tripHint(_ suggestion: (name: String, onSwitch: () -> Void)) -> some View {
        Button {
            HapticFeedback.light()
            suggestion.onSwitch()
        } label: {
            HStack(spacing: SpendWiseSpacing.sm) {
                Image(systemName: "airplane")
                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentCyan)
                Text("On the trip? Add this to \(suggestion.name) instead")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, 10)
            .background(SpendWiseColors.accentCyan.opacity(0.08))
            .clipShape(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityHint("Opens the trip's split composer")
    }

    private var entryCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg, elevation: .raised) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                heroAmount
                Divider().overlay(SpendWiseColors.surfaceBorder)
                merchantRow
                merchantStatusLine
                Divider().overlay(SpendWiseColors.surfaceBorder)
                categoryChipRow
                if showAllCategories {
                    allCategoriesGrid
                }
                dateChipRow
                if showDatePicker {
                    inlineDatePicker
                }
                optionChipRow
                if isRecurring, entryType == .expense {
                    recurringDetail
                }
                if showNoteField {
                    noteField
                }
            }
        }
    }

    private var merchantRow: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(
                merchant: merchant.isEmpty ? "?" : merchant,
                category: selectedCategoryName.isEmpty ? "other" : selectedCategoryName,
                size: 40
            )

            TextField(
                entryType == .income ? "Source — employer, client…" : "Where was this? Starbucks, Amazon…",
                text: $merchant
            )
            .focused($focusedField, equals: .merchant)
            .font(SpendWiseFont.subheadline)
            .foregroundStyle(SpendWiseColors.textPrimary)
            .tint(accentColor)
            .onChange(of: merchant) { _, newValue in
                if newValue == machineMerchantWrite {
                    // The magic bar wrote this — it keeps ownership.
                    machineMerchantWrite = nil
                } else if !isApplyingQuickAdd {
                    // Direct edit: the magic bar stops owning merchant.
                    commandOwnsMerchant = false
                }
                // Smart Fill reacts to ALL merchant changes (including
                // command-parsed ones) — that's how a parsed merchant
                // still gets its learned category and history fill.
                // Debounced: intelligence runs once typing pauses, not on
                // every keystroke.
                scheduleSmartFill(for: newValue)
            }
        }
    }

    /// One quiet line about what the app understood about this merchant.
    @ViewBuilder
    private var merchantStatusLine: some View {
        let trimmed = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 3 {
            HStack(spacing: 5) {
                if smartFillSuggestion != nil || categorySuggestion != nil {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentColor)
                }
                Text(merchantPreviewTitle)
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .lineLimit(1)
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    // MARK: Category chips

    private var categoryChipRow: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("CATEGORY")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SpendWiseSpacing.sm) {
                    suggestionChip

                    if let cats = activeCategories {
                        ForEach(rankedChipCategories(cats)) { cat in
                            quickCategoryChip(cat)
                        }
                    } else {
                        ForEach(fallbackCategories.prefix(5), id: \.self) { category in
                            legacyCategoryChip(category)
                        }
                    }

                    allCategoriesChip
                }
            }
        }
    }

    /// Selected category always rides in the chip row, followed by the
    /// most-used ones.
    private func rankedChipCategories(_ cats: [SpendCategory]) -> [SpendCategory] {
        var chips = topCategories
        if !selectedCategoryId.isEmpty,
           !chips.contains(where: { $0.id == selectedCategoryId }),
           let selected = cats.first(where: { $0.id == selectedCategoryId }) {
            chips.insert(selected, at: 0)
        }
        if chips.isEmpty {
            chips = Array(cats.prefix(4))
        }
        return chips
    }

    private var allCategoriesChip: some View {
        Button {
            HapticFeedback.light()
            withAnimation(SpendWiseAnimation.standard) {
                showAllCategories.toggle()
            }
        } label: {
            HStack(spacing: 5) {
                Text("All")
                    .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                Image(systemName: showAllCategories ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(SpendWiseColors.textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(SpendWiseColors.surface)
            .clipShape(Capsule())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel(showAllCategories ? "Hide all categories" : "Show all categories")
    }

    private var allCategoriesGrid: some View {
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

            if categoryViewModel != nil && userId != nil {
                newCategoryButton
            }
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: Date chips

    private var dateChipRow: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("WHEN")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .tracking(1)

            HStack(spacing: SpendWiseSpacing.sm) {
                dateQuickChip(label: "Today", offset: 0)
                dateQuickChip(label: "Yesterday", offset: -1)

                Button {
                    HapticFeedback.light()
                    withAnimation(SpendWiseAnimation.standard) {
                        showDatePicker.toggle()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "calendar")
                            .font(.caption.weight(.semibold))
                        Text(customDateLabel)
                            .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                    }
                    .foregroundStyle(isCustomDateSelected ? .white : SpendWiseColors.textSecondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(isCustomDateSelected ? accentColor.opacity(0.9) : SpendWiseColors.surface)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            isCustomDateSelected ? accentColor.opacity(0.35) : SpendWiseColors.surfaceBorder,
                            lineWidth: isCustomDateSelected ? 1.2 : 0.5
                        )
                    )
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Pick a date. Currently \(customDateLabel)")

                if smartFilledDate {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .accessibilityLabel("Date filled from history")
                }
            }
        }
    }

    private func dateQuickChip(label: String, offset: Int) -> some View {
        let target = Calendar.current.startOfDay(
            for: Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
        )
        let isSelected = Calendar.current.isDate(date, inSameDayAs: target)

        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.quick) {
                setDateManually(target)
                showDatePicker = false
            }
        } label: {
            Text(label)
                .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                .foregroundStyle(isSelected ? .white : SpendWiseColors.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(isSelected ? accentColor.opacity(0.9) : SpendWiseColors.surface)
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? accentColor.opacity(0.35) : SpendWiseColors.surfaceBorder,
                        lineWidth: isSelected ? 1.2 : 0.5
                    )
                )
        }
        .buttonStyle(.spendWiseTappable)
    }

    private var isCustomDateSelected: Bool {
        !Calendar.current.isDateInToday(date) && !Calendar.current.isDateInYesterday(date)
    }

    private var customDateLabel: String {
        if isCustomDateSelected {
            return date.formatted(date: .abbreviated, time: .omitted)
        }
        return "Pick"
    }

    /// Adapts to the app theme — no forced color scheme (the old composer
    /// hardcoded .dark and rendered wrong in light mode).
    private var inlineDatePicker: some View {
        DatePicker(
            "Date",
            selection: Binding(
                get: { date },
                set: { setDateManually($0) }
            ),
            displayedComponents: .date
        )
        .datePickerStyle(.compact)
        .labelsHidden()
        .tint(accentColor)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func setDateManually(_ newDate: Date) {
        date = newDate
        userEditedDate = true
        smartFilledDate = false
        commandOwnsDate = false
    }

    // MARK: Option chips (repeats / avoidable / note)

    private var optionChipRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SpendWiseSpacing.sm) {
                if entryType == .expense {
                    optionChip(
                        icon: "arrow.trianglehead.2.clockwise",
                        label: isRecurring
                            ? "Repeats · \((recurringFrequency ?? .monthly).entryComposerLabel)"
                            : "Repeats",
                        isOn: isRecurring,
                        tint: accentColor
                    ) {
                        withAnimation(SpendWiseAnimation.snappy) {
                            isRecurring.toggle()
                            // Manual touch = the user owns recurring now.
                            commandOwnsRecurring = false
                            categoryOwnsRecurring = false
                            if isRecurring, recurringFrequency == nil {
                                recurringFrequency = .monthly
                            }
                        }
                    }

                    optionChip(
                        icon: "hand.raised",
                        label: "Avoidable",
                        isOn: isAvoidable,
                        tint: .orange
                    ) {
                        withAnimation(SpendWiseAnimation.quick) {
                            isAvoidable.toggle()
                        }
                    }
                }

                optionChip(
                    icon: "text.alignleft",
                    label: note.isEmpty ? "Note" : "Note added",
                    isOn: !note.isEmpty || showNoteField,
                    tint: accentColor
                ) {
                    withAnimation(SpendWiseAnimation.standard) {
                        showNoteField.toggle()
                    }
                    if showNoteField {
                        focusedField = .note
                    }
                }
            }
        }
    }

    private func optionChip(
        icon: String,
        label: String,
        isOn: Bool,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            HapticFeedback.selection()
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(label)
                    .font(SpendWiseFont.scaled(size: 15, weight: .medium))
            }
            .foregroundStyle(isOn ? tint : SpendWiseColors.textSecondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(isOn ? tint.opacity(0.12) : SpendWiseColors.surface)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isOn ? tint.opacity(0.4) : SpendWiseColors.surfaceBorder,
                    lineWidth: isOn ? 1.2 : 0.5
                )
            )
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private var recurringDetail: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            if recurringFrequency == nil {
                Text("Current frequency isn't loaded yet. Save to keep the existing bill cadence, or choose a new one.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }

            HStack(spacing: SpendWiseSpacing.sm) {
                ForEach(Self.recurringFrequencies, id: \.self) { frequency in
                    recurringFrequencyButton(frequency)
                }
            }

            Text(recurringToggleSubtitle)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func recurringFrequencyButton(_ frequency: RecurringFrequency) -> some View {
        let isSelected = recurringFrequency == frequency

        return Button {
            HapticFeedback.selection()
            recurringFrequency = frequency
        } label: {
            Text(frequency.entryComposerLabel)
                .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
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
        .buttonStyle(.spendWiseTappable)
    }

    private var noteField: some View {
        TextField("Add a note (optional)", text: $note)
            .focused($focusedField, equals: .note)
            .font(SpendWiseFont.body)
            .foregroundStyle(SpendWiseColors.textPrimary)
            .tint(accentColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
            .transition(.opacity.combined(with: .move(edge: .top)))
    }

    // MARK: - Bottom dock (pinned actions)

    private var bottomDock: some View {
        actionBar
            .background(
                SpendWiseColors.background
                    .opacity(0.97)
                    .ignoresSafeArea()
                    .spendWiseDockShadow()
            )
    }

    /// Always visible, always reachable — the save action never hides
    /// behind a scroll or a keyboard again.
    private var actionBar: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            if isNewEntry, onSaveAndAddAnother != nil {
                Button {
                    guard beginSubmission() else { return }
                    Task { await submitAndAddAnother(onSaveAndAddAnother!) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.square.on.square")
                            .font(.caption.weight(.semibold))
                        Text("Save & New")
                            .font(SpendWiseFont.callout)
                    }
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, SpendWiseSpacing.lg)
                    .padding(.vertical, 15)
                    .background(accentColor.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.25), lineWidth: 1)
                    )
                }
                .buttonStyle(.spendWiseTappable)
                .disabled(isSubmitting)
                .accessibilityLabel("Save and add another")
            }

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
                .padding(.vertical, 15)
                .background(accentColor)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(isSubmitting)
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.vertical, SpendWiseSpacing.md)
    }

    private var submitLabel: String {
        if editingExpense != nil { return "Save Changes" }
        return entryType == .income ? "Add Income" : "Add Expense"
    }

    /// Machine writers (magic bar, smart fill) route amount changes here.
    private func machineSetAmount(_ text: String) {
        let formatted = formatAmountInput(text)
        machineAmountWrite = formatted
        amountText = formatted
    }

    // MARK: - Magic bar → live fill

    /// Live application: the magic bar fills any field it parsed, unless
    /// the user already edited that field directly.
    private func applyParsedLive(_ parsed: ParsedQuickEntry?) {
        guard let parsed else { return }
        isApplyingQuickAdd = true
        defer { isApplyingQuickAdd = false }

        withAnimation(SpendWiseAnimation.quick) {
            if let amount = parsed.amount, commandOwnsAmount || !userEditedAmount {
                machineSetAmount("\(amount)")
                commandOwnsAmount = true
                // A typed amount is explicit intent — Smart Fill stays away.
                userEditedAmount = true
                smartFilledAmount = false
            }
            if !parsed.merchant.isEmpty, commandOwnsMerchant || merchant.isEmpty {
                let next = parsed.merchant.capitalized
                if merchant != next {
                    machineMerchantWrite = next
                    merchant = next
                }
                commandOwnsMerchant = true
            }
            if let parsedDate = parsed.date, commandOwnsDate || !userEditedDate {
                date = parsedDate
                commandOwnsDate = true
                userEditedDate = true
                smartFilledDate = false
            }
            // "iphone hafta", "netflix mahine", "gym roj" — a recurrence word
            // in the phrase flips the recurring switch and picks the cadence.
            // Only while the magic bar owns recurring (the user hasn't
            // touched the chip themselves).
            if let cadence = parsed.recurrence,
               let frequency = RecurringFrequency(rawValue: cadence),
               commandOwnsRecurring || !isRecurring {
                isRecurring = true
                recurringFrequency = frequency
                commandOwnsRecurring = true
            } else if parsed.recurrence == nil, commandOwnsRecurring {
                // The phrase no longer says recurring — release it.
                isRecurring = false
                commandOwnsRecurring = false
            }
        }
    }

    // MARK: - Smart Fill

    /// Debounced entry point for keystrokes: cancels the in-flight pass and
    /// waits ~180ms of quiet before running the full intelligence.
    private func scheduleSmartFill(for merchantText: String) {
        smartFillTask?.cancel()
        smartFillTask = Task {
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            await refreshSmartFill(for: merchantText)
        }
    }

    /// Fills untouched fields from matching recent merchant behavior. New
    /// entries only — edits already carry the user's intentional values.
    private func refreshSmartFill(for merchantText: String) async {
        guard editingExpense == nil else {
            clearSmartFill(restoreFields: false)
            return
        }

        let trimmed = merchantText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else {
            clearSmartFill(restoreFields: true)
            return
        }

        let learnedCategory = onSuggestCategory?(trimmed)
        let brandCategory = entryType == .expense
            ? MerchantLogoCatalog.suggestedCategory(for: trimmed).map { CategorySuggestion(categoryKey: $0, confidence: 0.7) }
            : nil
        let categoryFallback = learnedCategory ?? brandCategory
        // The history scan walks the whole expense list — run it off the
        // main actor so typing stays glass-smooth on big histories.
        let expensesSnapshot = existingExpenses
        let scanType = entryType
        let scanCurrency = currencyCode
        let historySuggestion = await Task.detached(priority: .userInitiated) {
            SmartExpenseFillEngine.suggestion(
                for: trimmed,
                recentExpenses: expensesSnapshot,
                entryType: scanType,
                currencyCode: scanCurrency,
                referenceDate: Date()
            )
        }.value
        // Stale guard: the field moved on while we were computing.
        guard !Task.isCancelled, merchant == merchantText else { return }

        if let historySuggestion {
            withAnimation(SpendWiseAnimation.quick) {
                smartFillSuggestion = historySuggestion
                categorySuggestion = categoryFallback
            }
            applySmartFill(historySuggestion, fallbackCategory: categoryFallback)
        } else if let categoryFallback {
            clearSmartFill(restoreFields: true, clearCategorySuggestion: false)
            withAnimation(SpendWiseAnimation.quick) {
                categorySuggestion = categoryFallback
            }
            applyCategory(
                categoryKey: categoryFallback.categoryKey,
                categoryId: nil,
                markUserPicked: false,
                isSmartFill: true
            )
        } else {
            clearSmartFill(restoreFields: true)
        }
    }

    private func applySmartFill(
        _ suggestion: SmartExpenseFillSuggestion,
        fallbackCategory: CategorySuggestion?
    ) {
        isApplyingSmartFill = true
        defer { isApplyingSmartFill = false }

        let highConfidenceMemory = fallbackCategory?.confidence ?? 0 >= 0.9
        let categoryKey: String
        let categoryId: String?
        if highConfidenceMemory, let fallbackCategory {
            categoryKey = fallbackCategory.categoryKey
            categoryId = nil
        } else if suggestion.category == "other" {
            categoryKey = fallbackCategory?.categoryKey ?? suggestion.category
            categoryId = fallbackCategory == nil ? suggestion.categoryId : nil
        } else {
            categoryKey = suggestion.category
            categoryId = suggestion.categoryId
        }

        if categoryKey != "other", !userPickedCategory {
            applyCategory(
                categoryKey: categoryKey,
                categoryId: categoryId,
                markUserPicked: false,
                isSmartFill: true
            )
        }

        if let amount = suggestion.amount,
           !userEditedAmount || smartFilledAmount {
            if !smartFilledAmount {
                amountBeforeSmartFill = amountText
            }
            machineSetAmount(NSDecimalNumber(decimal: amount).stringValue)
            smartFilledAmount = true
        }

        if let suggestedDate = suggestion.date,
           !userEditedDate || smartFilledDate {
            if !smartFilledDate {
                dateBeforeSmartFill = date
            }
            date = suggestedDate
            smartFilledDate = true
        }
    }

    private func clearSmartFill(
        restoreFields: Bool,
        clearCategorySuggestion: Bool = true
    ) {
        if restoreFields {
            isApplyingSmartFill = true
            if smartFilledAmount && !userEditedAmount {
                machineSetAmount(amountBeforeSmartFill)
            }
            if smartFilledDate && !userEditedDate {
                date = dateBeforeSmartFill
            }
            if smartFilledCategory && !userPickedCategory {
                selectedCategoryId = categoryIdBeforeSmartFill
                selectedCategoryName = categoryNameBeforeSmartFill
            }
            isApplyingSmartFill = false
        }

        smartFillSuggestion = nil
        smartFilledAmount = false
        smartFilledDate = false
        smartFilledCategory = false
        amountBeforeSmartFill = ""
        categoryIdBeforeSmartFill = ""
        categoryNameBeforeSmartFill = ""
        dateBeforeSmartFill = Date()

        if clearCategorySuggestion {
            categorySuggestion = nil
        }
    }

    private func applySuggestion(_ suggestion: CategorySuggestion) {
        HapticFeedback.selection()
        withAnimation(SpendWiseAnimation.springTight) {
            applyCategory(categoryKey: suggestion.categoryKey, markUserPicked: true)
            categorySuggestion = nil
        }
    }

    private func applyCategory(
        categoryKey: String,
        categoryId: String? = nil,
        markUserPicked: Bool,
        isSmartFill: Bool = false
    ) {
        if isSmartFill, !smartFilledCategory {
            categoryIdBeforeSmartFill = selectedCategoryId
            categoryNameBeforeSmartFill = selectedCategoryName
        }

        if let entity = activeCategories?.first(where: { category in
            category.id == categoryId
                || category.id == categoryKey
                || category.name.caseInsensitiveCompare(categoryKey) == .orderedSame
        }) {
            selectedCategoryId = entity.id
            selectedCategoryName = entity.name
        } else {
            selectedCategoryId = categoryId ?? ""
            selectedCategoryName = categoryKey
        }

        if markUserPicked {
            userPickedCategory = true
            smartFilledCategory = false
        } else if isSmartFill {
            smartFilledCategory = true
        }

        armRecurringForSubscriptionCategory()
    }

    /// A subscription is recurring by definition — Netflix does not bill you
    /// once. So choosing that category pre-arms the Repeats chip at monthly
    /// instead of making the user state the obvious twice.
    ///
    /// It only ever *offers*: the chip stays visible and switchable, and this
    /// yields to anyone with a stronger claim — the phrase parser (which may
    /// have said "weekly"), an explicit tap on the chip, and any expense
    /// already linked to a bill. If the category moves off subscriptions and
    /// nobody has touched the chip since, the offer is withdrawn.
    private func armRecurringForSubscriptionCategory() {
        // Income never recurs through this pipeline, an edit already has its
        // answer, and a phrase-driven cadence outranks a category guess.
        guard entryType == .expense, editingExpense == nil, !commandOwnsRecurring else { return }

        if isSubscriptionCategory {
            guard !isRecurring else { return }
            withAnimation(SpendWiseAnimation.snappy) {
                isRecurring = true
                if recurringFrequency == nil { recurringFrequency = .monthly }
            }
            categoryOwnsRecurring = true
        } else if categoryOwnsRecurring {
            withAnimation(SpendWiseAnimation.snappy) {
                isRecurring = false
            }
            categoryOwnsRecurring = false
        }
    }

    /// Matches the built-in "subscription" key and user-renamed variants
    /// ("Subscriptions", "My subscriptions") without claiming every category
    /// that merely contains a word like "monthly".
    private var isSubscriptionCategory: Bool {
        let name = selectedCategoryName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !name.isEmpty else { return false }
        return name.contains("subscription")
    }

    private var merchantPreviewTitle: String {
        if let correction = merchantCorrectionName {
            if let suggestion = smartFillSuggestion {
                let noun = suggestion.matchCount == 1 ? "entry" : "entries"
                return "Smart filled from \(suggestion.matchCount) past \(noun) • corrected to \(correction)"
            }
            return "Will save as \(correction)"
        }
        if let suggestion = smartFillSuggestion {
            let noun = suggestion.matchCount == 1 ? "entry" : "entries"
            return "Smart filled from \(suggestion.matchCount) past \(noun)"
        }
        if let categorySuggestion {
            return "Looks like \(CategoryIcon.info(for: categorySuggestion.categoryKey).label)"
        }
        if MerchantLogoCatalog.domain(for: merchant) != nil {
            return "Brand recognized"
        }
        return "New merchant"
    }

    private var merchantCorrectionName: String? {
        let trimmed = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 3 else { return nil }
        return MerchantLogoCatalog.correctedDisplayName(for: trimmed)
    }

    private var normalizedDraftMerchant: String {
        MerchantCleanup.cleanedDisplayName(for: merchant)
    }

    @ViewBuilder
    private var suggestionChip: some View {
        if let suggestion = categorySuggestion, !userPickedCategory {
            let info = CategoryIcon.info(for: suggestion.categoryKey)
            Button {
                applySuggestion(suggestion)
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.semibold))
                    Image(systemName: info.symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(info.color)
                    Text(info.label)
                        .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                }
                .foregroundStyle(SpendWiseColors.textPrimary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(info.color.opacity(0.12))
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(info.color.opacity(0.35), lineWidth: 1)
                )
            }
            .buttonStyle(.spendWiseTappable)
            .transition(.opacity.combined(with: .scale(scale: 0.92)))
            .accessibilityLabel("Suggested category: \(info.label). Based on your past entries. Tap to apply.")
        }
    }

    // MARK: Category chips & grid pieces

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
                applyCategory(
                    categoryKey: cat.name,
                    categoryId: cat.id,
                    markUserPicked: true
                )
                categorySuggestion = nil
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: info.symbol)
                    .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                    .foregroundStyle(info.color)
                Text(info.label)
                    .font(SpendWiseFont.scaled(size: 15, weight: .medium))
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
        .buttonStyle(.spendWiseTappable)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func legacyCategoryChip(_ category: String) -> some View {
        let info = CategoryIcon.info(for: category)
        let isSelected = selectedCategoryName == category && selectedCategoryId.isEmpty

        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.springTight) {
                applyCategory(
                    categoryKey: category,
                    categoryId: nil,
                    markUserPicked: true
                )
                categorySuggestion = nil
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: info.symbol)
                    .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                    .foregroundStyle(info.color)
                Text(info.label)
                    .font(SpendWiseFont.scaled(size: 15, weight: .medium))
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
        .buttonStyle(.spendWiseTappable)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func categoryButtonEntity(_ cat: SpendCategory) -> some View {
        let info = CategoryIcon.info(for: cat)
        let isSelected = selectedCategoryId == cat.id

        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.springTight) {
                applyCategory(
                    categoryKey: cat.name,
                    categoryId: cat.id,
                    markUserPicked: true
                )
                categorySuggestion = nil
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(info.color.opacity(isSelected ? 0.25 : 0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: info.symbol)
                        .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                        .foregroundStyle(info.color)
                }
                Text(info.label)
                    .font(SpendWiseFont.scaled(size: 11, weight: .medium))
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
        .buttonStyle(.spendWiseTappable)
    }

    private func categoryButtonLegacy(_ category: String) -> some View {
        let info = CategoryIcon.info(for: category)
        let isSelected = selectedCategoryName == category && selectedCategoryId.isEmpty

        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.springTight) {
                applyCategory(
                    categoryKey: category,
                    categoryId: nil,
                    markUserPicked: true
                )
                categorySuggestion = nil
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(info.color.opacity(isSelected ? 0.25 : 0.12))
                        .frame(width: 44, height: 44)
                    Image(systemName: info.symbol)
                        .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                        .foregroundStyle(info.color)
                }
                Text(info.label)
                    .font(SpendWiseFont.scaled(size: 11, weight: .medium))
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
        .buttonStyle(.spendWiseTappable)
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
                        .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                Text("New")
                    .font(SpendWiseFont.scaled(size: 11, weight: .medium))
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.md)
            .background(Color.clear)
            .overlay(
                RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                    .strokeBorder(SpendWiseColors.surfaceBorder.opacity(0.5), lineWidth: 0.5)
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
        .buttonStyle(.spendWiseTappable)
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
        case .quickAdd: focusedField = .amount
        case .amount: focusedField = .merchant
        case .merchant:
            if showNoteField {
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

    private func amountInputString(for amount: Decimal) -> String {
        let raw = NSDecimalNumber(decimal: amount).stringValue
        return formatAmountInput(raw)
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
            errorMessage = Strings.EntryComposer.failedToSave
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
                trackQuickAddOutcome()
                persistLastUsedCategory()
                resetForNextEntry()
            } else {
                HapticFeedback.error()
                errorMessage = Strings.EntryComposer.failedToSave
            }
        }
    }

    private func performSubmit(_ draft: ExpenseDraft) async {
        let success = await onSubmit(draft)
        if success {
            HapticFeedback.success()
            trackQuickAddOutcome()
            persistLastUsedCategory()
            dismiss()
        } else {
            HapticFeedback.error()
            errorMessage = Strings.EntryComposer.failedToSave
        }
    }

    /// Did the magic bar do its job this session? Fired once per save;
    /// counts fields only (privacy contract: never the text).
    private func trackQuickAddOutcome() {
        let typed = quickAddText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return }
        if let parsed = parsedQuickEntry {
            var fields = 0
            if parsed.amount != nil { fields += 1 }
            if !parsed.merchant.isEmpty { fields += 1 }
            if parsed.date != nil { fields += 1 }
            if parsed.recurrence != nil { fields += 1 }
            if fields > 0 {
                AnalyticsTracker.shared.track(.quickAddUsed(fieldsParsed: fields))
            } else {
                AnalyticsTracker.shared.track(.quickAddParseFailed)
            }
        } else {
            AnalyticsTracker.shared.track(.quickAddParseFailed)
        }
    }

    private func buildDraft() -> ExpenseDraft? {
        errorMessage = nil

        guard let amount = Decimal(moneyInput: amountText), amount > 0 else {
            errorMessage = "Enter a valid amount."
            return nil
        }

        return ExpenseDraft(
            amount: amount,
            category: selectedCategoryName,
            categoryId: selectedCategoryId.isEmpty ? nil : selectedCategoryId,
            note: note,
            merchant: normalizedDraftMerchant,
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
        showAllCategories = false
        showDatePicker = false
        showNoteField = false
        // "Save & New" restarts the pipeline at the magic bar — the next
        // entry begins with a phrase, same as the first.
        quickAddText = ""
        parsedQuickEntry = nil
        commandOwnsAmount = false
        commandOwnsDate = false
        commandOwnsMerchant = false
        commandOwnsRecurring = false
        categoryOwnsRecurring = false
        machineAmountWrite = nil
        machineMerchantWrite = nil
        focusedField = showsMagicBar ? .quickAdd : .amount
        smartFillSuggestion = nil
        categorySuggestion = nil
        userPickedCategory = false
        userEditedAmount = false
        userEditedDate = false
        smartFilledAmount = false
        smartFilledDate = false
        smartFilledCategory = false
        amountBeforeSmartFill = ""
        dateBeforeSmartFill = Date()
        categoryIdBeforeSmartFill = ""
        categoryNameBeforeSmartFill = ""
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

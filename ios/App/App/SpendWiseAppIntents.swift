import AppIntents
import Foundation
#if canImport(SpendWiseNativeCore)
import SpendWiseNativeCore

// MARK: - App Intents (Siri / Shortcuts / Spotlight / Action Button)
//
// Intents run outside the normal app lifecycle, so they don't write to
// Firebase directly — they enqueue into the shared App Group queue
// (`SharedActionQueues`) and the host view drains it on the next activation
// through the standard `submitNewEntry` path.

enum QuickEntryCategory: String, AppEnum {
    case food, transport, rent, entertainment, education, shopping, health, subscription, other

    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Category")

    static let caseDisplayRepresentations: [QuickEntryCategory: DisplayRepresentation] = [
        .food: "Food",
        .transport: "Transport",
        .rent: "Rent",
        .entertainment: "Entertainment",
        .education: "Education",
        .shopping: "Shopping",
        .health: "Health",
        .subscription: "Subscription",
        .other: "Other"
    ]
}

struct LogExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Expense"
    static let description = IntentDescription(
        "Quickly log an expense. It's added to SpendWise the next time the app opens.",
        categoryName: "Logging"
    )
    // Queue-only write; no UI needed.
    static let openAppWhenRun = false

    // Both REQUIRED: Siri only voice-prompts for non-optional parameters.
    // "Log an expense" → "How much did you spend?" → "Where did you spend it?"
    @Parameter(title: "Amount", requestValueDialog: "How much did you spend?")
    var amount: Double

    @Parameter(title: "Merchant", requestValueDialog: "Where did you spend it?")
    var merchant: String

    @Parameter(title: "Category")
    var category: QuickEntryCategory?

    @Parameter(title: "Date")
    var date: Date?

    @Parameter(title: "Note")
    var note: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) at \(\.$merchant)") {
            \.$date
            \.$category
            \.$note
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard amount > 0, amount.isFinite else {
            throw $amount.needsValueError("How much did you spend?")
        }
        let cleanedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedMerchant.isEmpty else {
            throw $merchant.needsValueError("Where did you spend it?")
        }

        let payload = QuickEntryPayload(
            amount: Decimal(amount),
            merchant: cleanedMerchant,
            categoryKey: category?.rawValue,
            type: .expense,
            note: note ?? "",
            date: date ?? Date()
        )
        SharedActionQueues.quickEntries().enqueue(payload)

        let formatted = SpendWiseIntentSupport.formatHomeCurrency(amount)
        let dateText = SpendWiseIntentSupport.formatIntentDate(date ?? Date())
        return .result(dialog: "Got it — \(formatted) at \(cleanedMerchant) for \(dateText) will be added when you open SpendWise.")
    }
}

/// Shared helpers for intents (which run without the app's profile loaded).
enum SpendWiseIntentSupport {
    /// Formats using the home currency the app last wrote to the shared
    /// widget snapshot; falls back to a plain number if unavailable.
    static func formatHomeCurrency(_ amount: Double) -> String {
        let currencyCode = WidgetSnapshotData.load()?.currencyCode ?? "USD"
        return CurrencyFormatter.format(Decimal(amount), currencyCode: currencyCode)
    }

    static func formatIntentDate(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "today" }
        if calendar.isDateInYesterday(date) { return "yesterday" }
        if calendar.isDateInTomorrow(date) { return "tomorrow" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}

struct LogIncomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Income"
    static let description = IntentDescription(
        "Quickly log income. It's added to SpendWise the next time the app opens.",
        categoryName: "Logging"
    )
    static let openAppWhenRun = false

    @Parameter(title: "Amount", requestValueDialog: "How much did you receive?")
    var amount: Double

    @Parameter(title: "Source", requestValueDialog: "Who is it from?")
    var source: String

    @Parameter(title: "Date")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) from \(\.$source)") {
            \.$date
        }
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard amount > 0, amount.isFinite else {
            throw $amount.needsValueError("How much did you receive?")
        }
        let cleanedSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedSource.isEmpty else {
            throw $source.needsValueError("Who is it from?")
        }

        let payload = QuickEntryPayload(
            amount: Decimal(amount),
            merchant: cleanedSource,
            categoryKey: "other",
            type: .income,
            date: date ?? Date()
        )
        SharedActionQueues.quickEntries().enqueue(payload)

        let formatted = SpendWiseIntentSupport.formatHomeCurrency(amount)
        let dateText = SpendWiseIntentSupport.formatIntentDate(date ?? Date())
        return .result(dialog: "Got it — \(formatted) from \(cleanedSource) for \(dateText) will be added when you open SpendWise.")
    }
}

struct SpendWiseShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogExpenseIntent(),
            phrases: [
                "Log an expense in \(.applicationName)",
                "Add an expense to \(.applicationName)",
                "Track spending in \(.applicationName)"
            ],
            shortTitle: "Log Expense",
            systemImageName: "plus.circle.fill"
        )
        AppShortcut(
            intent: LogIncomeIntent(),
            phrases: [
                "Log income in \(.applicationName)",
                "Add income to \(.applicationName)"
            ],
            shortTitle: "Log Income",
            systemImageName: "arrow.down.circle.fill"
        )
    }
}
#endif

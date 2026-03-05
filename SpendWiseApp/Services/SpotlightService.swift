import Foundation
import CoreSpotlight
import MobileCoreServices
import UniformTypeIdentifiers

actor SpotlightService {

    static let shared = SpotlightService()
    private let domainIdentifier = "com.spendwise.expenses"

    // MARK: - Index Expenses

    func indexExpenses(_ expenses: [Expense]) {
        let items = expenses.compactMap { expense -> CSSearchableItem? in
            guard let id = expense.id else { return nil }

            let category = Constants.category(for: expense.category, type: expense.type)
            let attributeSet = CSSearchableItemAttributeSet(contentType: .content)

            // Title: category label or note
            attributeSet.title = expense.note?.isEmpty == false ? expense.note : category.label

            // Description with amount and date
            let typeLabel = expense.isIncome ? "Income" : "Expense"
            let amount = Formatters.currency(expense.amount, code: "USD")
            attributeSet.contentDescription = "\(typeLabel) • \(amount) • \(Formatters.date(expense.date))"

            // Keywords for search
            attributeSet.keywords = [
                category.label,
                typeLabel,
                expense.note ?? "",
                expense.category,
                expense.isRecurring ? "recurring" : "",
            ].filter { !$0.isEmpty }

            // Display metadata
            attributeSet.identifier = id
            attributeSet.relatedUniqueIdentifier = id

            return CSSearchableItem(
                uniqueIdentifier: id,
                domainIdentifier: domainIdentifier,
                attributeSet: attributeSet
            )
        }

        guard !items.isEmpty else { return }

        CSSearchableIndex.default().indexSearchableItems(items) { error in
            if let error {
                print("Spotlight indexing error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Index Single Expense

    func indexExpense(_ expense: Expense) {
        indexExpenses([expense])
    }

    // MARK: - Remove Expense from Index

    func removeExpense(id: String) {
        CSSearchableIndex.default().deleteSearchableItems(withIdentifiers: [id]) { error in
            if let error {
                print("Spotlight removal error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Remove All

    func removeAllExpenses() {
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domainIdentifier]) { error in
            if let error {
                print("Spotlight clear error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Index Recurring Bills

    func indexRecurringBills(_ bills: [RecurringBill]) {
        let items = bills.compactMap { bill -> CSSearchableItem? in
            guard let id = bill.id else { return nil }

            let category = Constants.expenseCategoryMap[bill.category] ?? Constants.expenseCategories.last!
            let attributeSet = CSSearchableItemAttributeSet(contentType: .content)

            attributeSet.title = bill.note?.isEmpty == false ? bill.note : category.label
            attributeSet.contentDescription = "Recurring \(bill.frequency.label) • \(Formatters.currency(bill.amount, code: "USD"))"
            attributeSet.keywords = [
                category.label,
                "recurring",
                bill.frequency.label,
                bill.note ?? "",
            ].filter { !$0.isEmpty }

            return CSSearchableItem(
                uniqueIdentifier: "recurring-\(id)",
                domainIdentifier: "\(domainIdentifier).recurring",
                attributeSet: attributeSet
            )
        }

        guard !items.isEmpty else { return }

        CSSearchableIndex.default().indexSearchableItems(items) { error in
            if let error {
                print("Spotlight recurring indexing error: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Handle Spotlight Continue

    func expenseId(from userActivity: NSUserActivity) -> String? {
        guard userActivity.activityType == CSSearchableItemActionType,
              let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String else {
            return nil
        }
        return identifier
    }
}

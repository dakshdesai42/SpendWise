import Foundation
import Testing
@testable import SpendWiseNativeCore

@Suite("Category Model")
struct CategoryModelTests {

    @Test("Default values are correct")
    func defaultValues() {
        let cat = SpendCategory(userId: "u1", name: "Food", type: .expense, icon: "fork.knife", colorHex: "#0A84FF")
        #expect(!cat.id.isEmpty)
        #expect(cat.sortOrder == 0)
        #expect(cat.isSystem == false)
        #expect(cat.isArchived == false)
    }

    @Test("Equatable compares all fields")
    func equatable() {
        let a = SpendCategory(id: "c1", userId: "u1", name: "Food", type: .expense, icon: "fork.knife", colorHex: "#0A84FF", sortOrder: 0)
        let b = SpendCategory(id: "c1", userId: "u1", name: "Food", type: .expense, icon: "fork.knife", colorHex: "#0A84FF", sortOrder: 0)
        #expect(a == b)

        var c = a
        c.name = "Dining"
        #expect(a != c)
    }

    @Test("CategoryType raw values match expected strings")
    func categoryTypeRawValues() {
        #expect(CategoryType.expense.rawValue == "expense")
        #expect(CategoryType.income.rawValue == "income")
    }
}

@Suite("DefaultCategories")
struct DefaultCategoriesTests {

    @Test("Expense defaults contain expected count and names")
    func expenseDefaults() {
        let categories = DefaultCategories.expense(userId: "u1")
        #expect(categories.count == 10)

        let names = categories.map(\.name)
        #expect(names.contains("food"))
        #expect(names.contains("transport"))
        #expect(names.contains("rent"))
        #expect(names.contains("entertainment"))
        #expect(names.contains("education"))
        #expect(names.contains("shopping"))
        #expect(names.contains("health"))
        #expect(names.contains("subscription"))
        #expect(names.contains("utilities"))
        #expect(names.contains("other"))

        // All should be system + expense type
        for cat in categories {
            #expect(cat.isSystem == true)
            #expect(cat.type == .expense)
            #expect(cat.userId == "u1")
            #expect(cat.isArchived == false)
        }
    }

    @Test("Income defaults contain expected count and names")
    func incomeDefaults() {
        let categories = DefaultCategories.income(userId: "u1")
        #expect(categories.count == 7)

        let names = categories.map(\.name)
        #expect(names.contains("salary"))
        #expect(names.contains("freelance"))
        #expect(names.contains("investment"))
        #expect(names.contains("gift"))
        #expect(names.contains("refund"))
        #expect(names.contains("rental"))
        #expect(names.contains("other"))

        for cat in categories {
            #expect(cat.isSystem == true)
            #expect(cat.type == .income)
        }
    }

    @Test("All defaults combine expense and income")
    func allDefaults() {
        let all = DefaultCategories.all(userId: "u1")
        #expect(all.count == 17) // 10 expense + 7 income
    }

    @Test("System IDs are deterministic and unique")
    func deterministicIds() {
        let all = DefaultCategories.all(userId: "u1")
        let ids = all.map(\.id)
        let uniqueIds = Set(ids)
        #expect(ids.count == uniqueIds.count) // all unique

        // Spot-check deterministic IDs
        #expect(all.first(where: { $0.name == "food" && $0.type == .expense })?.id == "system_food")
        #expect(all.first(where: { $0.name == "salary" && $0.type == .income })?.id == "system_salary")
    }

    @Test("Sort orders are sequential within each type")
    func sortOrdersSequential() {
        let expense = DefaultCategories.expense(userId: "u1")
        for (index, cat) in expense.enumerated() {
            #expect(cat.sortOrder == index)
        }

        let income = DefaultCategories.income(userId: "u1")
        for (index, cat) in income.enumerated() {
            #expect(cat.sortOrder == index)
        }
    }

    @Test("Legacy name lookup maps aliases correctly")
    func legacyNameLookup() {
        #expect(DefaultCategories.legacyNameToSystemId["food"] == "system_food")
        #expect(DefaultCategories.legacyNameToSystemId["dining"] == "system_food")
        #expect(DefaultCategories.legacyNameToSystemId["groceries"] == "system_food")
        #expect(DefaultCategories.legacyNameToSystemId["salary"] == "system_salary")
        #expect(DefaultCategories.legacyNameToSystemId["paycheck"] == "system_salary")
        #expect(DefaultCategories.legacyNameToSystemId["utilities"] == "system_utilities")
        #expect(DefaultCategories.legacyNameToSystemId["bills"] == "system_utilities")
        #expect(DefaultCategories.legacyNameToSystemId["nonexistent"] == nil)
    }

    @Test("Each default category has a non-empty icon and colorHex")
    func iconsAndColors() {
        for cat in DefaultCategories.all(userId: "u1") {
            #expect(!cat.icon.isEmpty)
            #expect(cat.colorHex.hasPrefix("#"))
            #expect(cat.colorHex.count == 7) // #RRGGBB
        }
    }
}

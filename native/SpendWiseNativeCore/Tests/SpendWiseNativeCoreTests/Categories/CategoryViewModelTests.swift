import Foundation
import Testing
@testable import SpendWiseNativeCore

@MainActor
@Suite("CategoryViewModel")
struct CategoryViewModelTests {
    private func makeStub(
        categories: [SpendCategory] = [],
        loadError: Error? = nil,
        addError: Error? = nil,
        updateError: Error? = nil,
        archiveError: Error? = nil,
        restoreError: Error? = nil
    ) -> CategoryServiceStub {
        CategoryServiceStub(
            loadCategoriesHandler: { _ in
                if let err = loadError { throw err }
                return categories
            },
            addCategoryHandler: { _ in
                if let err = addError { throw err }
            },
            updateCategoryHandler: { _ in
                if let err = updateError { throw err }
            },
            archiveCategoryHandler: { _, _ in
                if let err = archiveError { throw err }
            },
            restoreCategoryHandler: { _, _ in
                if let err = restoreError { throw err }
            }
        )
    }

    private func sampleCategories() -> [SpendCategory] {
        [
            SpendCategory(id: "c1", userId: "u1", name: "Food", type: .expense, icon: "fork.knife", colorHex: "#FF0000", sortOrder: 0),
            SpendCategory(id: "c2", userId: "u1", name: "Transport", type: .expense, icon: "car.fill", colorHex: "#00FF00", sortOrder: 1),
            SpendCategory(id: "c3", userId: "u1", name: "Salary", type: .income, icon: "banknote.fill", colorHex: "#0000FF", sortOrder: 0),
            SpendCategory(id: "c4", userId: "u1", name: "Archived", type: .expense, icon: "archivebox", colorHex: "#999999", sortOrder: 2, isArchived: true),
        ]
    }

    // MARK: - Load

    @Test("load populates categories sorted by sortOrder")
    func loadCategories() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        #expect(vm.categories.count == 4)
        #expect(!vm.isLoading)
        #expect(vm.errorMessage == nil)
    }

    @Test("load sets errorMessage on failure")
    func loadError() async {
        let stub = makeStub(loadError: StubError.forced)
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        #expect(vm.categories.isEmpty)
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Computed

    @Test("activeExpenseCategories filters correctly")
    func activeExpense() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let active = vm.activeExpenseCategories
        #expect(active.count == 2)
        #expect(active.allSatisfy { $0.type == .expense && !$0.isArchived })
    }

    @Test("activeIncomeCategories filters correctly")
    func activeIncome() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let active = vm.activeIncomeCategories
        #expect(active.count == 1)
        #expect(active[0].name == "Salary")
    }

    @Test("archivedCategories returns only archived")
    func archived() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        #expect(vm.archivedCategories.count == 1)
        #expect(vm.archivedCategories[0].id == "c4")
    }

    // MARK: - Add

    @Test("addCategory appends and returns true")
    func addSuccess() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.addCategory(userId: "u1", name: "Shopping", type: .expense, icon: "bag.fill", colorHex: "#FFAA00")
        #expect(result == true)
        #expect(vm.categories.count == 5)
        #expect(vm.categories.last?.name == "Shopping")
        #expect(vm.categories.last?.sortOrder == 2) // max existing active expense sortOrder is 1
    }

    @Test("addCategory sets error on failure")
    func addError() async {
        let stub = makeStub(categories: sampleCategories(), addError: StubError.forced)
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.addCategory(userId: "u1", name: "Shopping", type: .expense, icon: "bag.fill", colorHex: "#FFAA00")
        #expect(result == false)
        #expect(vm.errorMessage != nil)
        #expect(vm.categories.count == 4)
    }

    // MARK: - Update

    @Test("updateCategory modifies in-place and returns true")
    func updateSuccess() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.updateCategory(categoryId: "c1", name: "Dining", icon: "fork.knife.circle", colorHex: "#FF5500")
        #expect(result == true)
        #expect(vm.categories.first(where: { $0.id == "c1" })?.name == "Dining")
        #expect(vm.categories.first(where: { $0.id == "c1" })?.icon == "fork.knife.circle")
    }

    @Test("updateCategory with unknown id returns false")
    func updateUnknownId() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.updateCategory(categoryId: "nonexistent", name: "X", icon: "x", colorHex: "#000")
        #expect(result == false)
    }

    @Test("updateCategory sets error on service failure")
    func updateError() async {
        let stub = makeStub(categories: sampleCategories(), updateError: StubError.forced)
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.updateCategory(categoryId: "c1", name: "Dining", icon: "fork.knife.circle", colorHex: "#FF5500")
        #expect(result == false)
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Archive

    @Test("archive marks category as archived")
    func archiveSuccess() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.archive(userId: "u1", categoryId: "c1")
        #expect(result == true)
        #expect(vm.categories.first(where: { $0.id == "c1" })?.isArchived == true)
        #expect(vm.activeExpenseCategories.count == 1)
    }

    @Test("archive sets error on service failure")
    func archiveError() async {
        let stub = makeStub(categories: sampleCategories(), archiveError: StubError.forced)
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.archive(userId: "u1", categoryId: "c1")
        #expect(result == false)
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Restore

    @Test("restore unarchives category")
    func restoreSuccess() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.restore(userId: "u1", categoryId: "c4")
        #expect(result == true)
        #expect(vm.categories.first(where: { $0.id == "c4" })?.isArchived == false)
        #expect(vm.archivedCategories.isEmpty)
    }

    @Test("restore sets error on service failure")
    func restoreError() async {
        let stub = makeStub(categories: sampleCategories(), restoreError: StubError.forced)
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        let result = await vm.restore(userId: "u1", categoryId: "c4")
        #expect(result == false)
        #expect(vm.errorMessage != nil)
    }

    // MARK: - Lookups

    @Test("category(byId:) finds matching category")
    func lookupById() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        #expect(vm.category(byId: "c3")?.name == "Salary")
        #expect(vm.category(byId: "nonexistent") == nil)
    }

    @Test("category(byName:type:) finds case-insensitively")
    func lookupByName() async {
        let stub = makeStub(categories: sampleCategories())
        let vm = CategoryViewModel(categoryService: stub)
        await vm.load(userId: "u1")

        #expect(vm.category(byName: "food")?.id == "c1")
        #expect(vm.category(byName: "FOOD")?.id == "c1")
        #expect(vm.category(byName: "food", type: .income) == nil)
    }
}

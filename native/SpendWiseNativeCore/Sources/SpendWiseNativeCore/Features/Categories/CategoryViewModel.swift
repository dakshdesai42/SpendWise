import Foundation
import Observation

@MainActor
@Observable
public final class CategoryViewModel {
    public private(set) var categories: [SpendCategory] = []
    public private(set) var isLoading = false
    public private(set) var isMutating = false
    public private(set) var errorMessage: String?

    private let categoryService: any CategoryService

    public init(categoryService: any CategoryService) {
        self.categoryService = categoryService
    }

    public func load(userId: String) async {
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil

        do {
            categories = try await categoryService.loadCategories(userId: userId)
                .sorted { $0.sortOrder < $1.sortOrder }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    public var activeExpenseCategories: [SpendCategory] {
        categories.filter { $0.type == .expense && !$0.isArchived }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    public var activeIncomeCategories: [SpendCategory] {
        categories.filter { $0.type == .income && !$0.isArchived }
            .sorted { $0.sortOrder < $1.sortOrder }
    }

    public var archivedCategories: [SpendCategory] {
        categories.filter(\.isArchived)
    }

    public func addCategory(userId: String, name: String, type: CategoryType, icon: String, colorHex: String) async -> Bool {
        guard !isMutating else { return false }

        // Enforce unique names within the same type (active categories only)
        let normalized = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = categories.contains {
            $0.type == type && !$0.isArchived &&
            $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalized
        }
        if duplicate {
            errorMessage = "A \(type.rawValue) category named \"\(name)\" already exists."
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        let maxOrder = categories.filter { $0.type == type && !$0.isArchived }.map(\.sortOrder).max() ?? -1
        let category = SpendCategory(
            userId: userId,
            name: name,
            type: type,
            icon: icon,
            colorHex: colorHex,
            sortOrder: maxOrder + 1
        )

        do {
            try await categoryService.addCategory(category)
            categories.append(category)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func updateCategory(categoryId: String, name: String, icon: String, colorHex: String) async -> Bool {
        guard !isMutating else { return false }

        // Enforce unique names within the same type (excluding the category being edited)
        guard let index = categories.firstIndex(where: { $0.id == categoryId }) else { return false }
        let existing = categories[index]
        let normalized = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = categories.contains {
            $0.id != categoryId && $0.type == existing.type && !$0.isArchived &&
            $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalized
        }
        if duplicate {
            errorMessage = "A \(existing.type.rawValue) category named \"\(name)\" already exists."
            return false
        }

        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        var updated = categories[index]
        updated.name = name
        updated.icon = icon
        updated.colorHex = colorHex

        do {
            try await categoryService.updateCategory(updated)
            categories[index] = updated
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func archive(userId: String, categoryId: String) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await categoryService.archiveCategory(userId: userId, categoryId: categoryId)
            if let index = categories.firstIndex(where: { $0.id == categoryId }) {
                categories[index].isArchived = true
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func restore(userId: String, categoryId: String) async -> Bool {
        guard !isMutating else { return false }
        isMutating = true
        defer { isMutating = false }
        errorMessage = nil

        do {
            try await categoryService.restoreCategory(userId: userId, categoryId: categoryId)
            if let index = categories.firstIndex(where: { $0.id == categoryId }) {
                categories[index].isArchived = false
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func reorder(userId: String, type: CategoryType, fromIndex: Int, toIndex: Int) async {
        var subset = categories.filter { $0.type == type && !$0.isArchived }
            .sorted { $0.sortOrder < $1.sortOrder }
        guard fromIndex >= 0, fromIndex < subset.count,
              toIndex >= 0, toIndex < subset.count,
              fromIndex != toIndex else { return }

        let moved = subset.remove(at: fromIndex)
        subset.insert(moved, at: toIndex)

        // Snapshot previous state so we can roll back on failure.
        let previousCategories = categories

        // Optimistically update local state.
        for (i, cat) in subset.enumerated() {
            if let idx = categories.firstIndex(where: { $0.id == cat.id }) {
                categories[idx].sortOrder = i
            }
        }

        // Persist each changed sort order.
        for (i, cat) in subset.enumerated() {
            var updated = cat
            updated.sortOrder = i
            do {
                try await categoryService.updateCategory(updated)
            } catch {
                // Roll back to previous state on failure.
                categories = previousCategories
                errorMessage = "Failed to save category order. Please try again."
                return
            }
        }
    }

    /// Find a category by ID.
    public func category(byId id: String) -> SpendCategory? {
        categories.first { $0.id == id }
    }

    /// Find a category by legacy name string (case-insensitive, for backward compat).
    public func category(byName name: String, type: CategoryType? = nil) -> SpendCategory? {
        let normalized = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        return categories.first { cat in
            if let type, cat.type != type { return false }
            return cat.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalized
        }
    }
}

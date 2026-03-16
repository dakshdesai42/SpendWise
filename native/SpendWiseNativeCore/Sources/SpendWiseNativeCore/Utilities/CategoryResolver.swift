import Foundation

/// Single-point fallback logic for resolving a category key during the
/// migration period where some expenses have `categoryId` and some only
/// have the legacy `category` string.
public enum CategoryResolver {
    /// Returns the canonical category key for an expense.
    /// Uses `categoryId` for system categories (deterministic IDs like `system_food`);
    /// falls back to normalized category name for custom or legacy entries so display
    /// layers can render the name without an entity lookup.
    public static func key(for expense: Expense) -> String {
        if let id = expense.categoryId, id.hasPrefix("system_") {
            return id
        }
        return expense.category.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns the canonical category key for a recurring rule.
    public static func key(for rule: RecurringRule) -> String {
        if let id = rule.categoryId, id.hasPrefix("system_") {
            return id
        }
        return rule.category.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

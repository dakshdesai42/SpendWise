import Foundation

public enum ExpensesFilter: Equatable, Sendable {
    case all
    case recurring
    case category(String)
}

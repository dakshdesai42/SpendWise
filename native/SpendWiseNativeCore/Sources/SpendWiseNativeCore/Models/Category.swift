import Foundation

public enum CategoryType: String, Codable, Equatable, Sendable {
    case expense
    case income
}

public struct SpendCategory: Identifiable, Equatable, Codable, Sendable {
    public let id: String
    public var userId: String
    public var name: String
    public var type: CategoryType
    public var icon: String
    public var colorHex: String
    public var sortOrder: Int
    public var isSystem: Bool
    public var isArchived: Bool

    public init(
        id: String = UUID().uuidString,
        userId: String,
        name: String,
        type: CategoryType,
        icon: String,
        colorHex: String,
        sortOrder: Int = 0,
        isSystem: Bool = false,
        isArchived: Bool = false
    ) {
        self.id = id
        self.userId = userId
        self.name = name
        self.type = type
        self.icon = icon
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.isSystem = isSystem
        self.isArchived = isArchived
    }
}

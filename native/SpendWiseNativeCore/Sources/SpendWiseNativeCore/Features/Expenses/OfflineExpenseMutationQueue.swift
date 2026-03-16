import Foundation

public enum OfflineExpenseMutationType: String, Codable, Sendable {
    case add
    case update
    case delete
}

public struct OfflineExpenseMutation: Identifiable, Codable, Sendable {
    public let id: String
    public let createdAt: Date
    public let userId: String
    public let month: String
    public let type: OfflineExpenseMutationType
    public let expense: Expense?
    public let expenseId: String?

    public init(
        id: String = UUID().uuidString,
        createdAt: Date = Date(),
        userId: String,
        month: String,
        type: OfflineExpenseMutationType,
        expense: Expense? = nil,
        expenseId: String? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.userId = userId
        self.month = month
        self.type = type
        self.expense = expense
        self.expenseId = expenseId
    }
}

public actor OfflineExpenseMutationQueue {
    public static let shared = OfflineExpenseMutationQueue()

    private let userDefaults: UserDefaults
    private let storageKey: String
    private var allMutations: [OfflineExpenseMutation] = []

    public init(
        userDefaults: UserDefaults = .standard,
        storageKey: String = "spendwise.offline.expense.mutations"
    ) {
        self.userDefaults = userDefaults
        self.storageKey = storageKey
        self.allMutations = Self.loadFromDisk(userDefaults: userDefaults, storageKey: storageKey)
    }

    public func pendingMutations(userId: String) -> [OfflineExpenseMutation] {
        allMutations
            .filter { $0.userId == userId }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public func pendingCount(userId: String) -> Int {
        allMutations.reduce(into: 0) { partialResult, mutation in
            if mutation.userId == userId {
                partialResult += 1
            }
        }
    }

    public func enqueue(_ mutation: OfflineExpenseMutation) {
        allMutations.append(mutation)
        persist()
    }

    public func remove(ids: [String]) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        allMutations.removeAll { idSet.contains($0.id) }
        persist()
    }

    public func clear(userId: String) {
        allMutations.removeAll { $0.userId == userId }
        persist()
    }

    private func persist() {
        do {
            let data = try JSONEncoder().encode(allMutations)
            userDefaults.set(data, forKey: storageKey)
        } catch {
            return
        }
    }

    private static func loadFromDisk(userDefaults: UserDefaults, storageKey: String) -> [OfflineExpenseMutation] {
        guard let data = userDefaults.data(forKey: storageKey) else { return [] }
        do {
            return try JSONDecoder().decode([OfflineExpenseMutation].self, from: data)
        } catch {
            return []
        }
    }
}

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

    private let fileURL: URL
    private var allMutations: [OfflineExpenseMutation] = []

    /// Whether the last persist() call failed — callers can check this to warn the user.
    public private(set) var lastPersistFailed = false

    public init(fileName: String = "offline_expense_mutations.json") {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("SpendWise", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent(fileName)
        self.allMutations = Self.loadFromDisk(fileURL: self.fileURL)
        // Migrate from UserDefaults if file is empty but legacy data exists
        if allMutations.isEmpty, let legacyData = UserDefaults.standard.data(forKey: "spendwise.offline.expense.mutations") {
            if let legacy = try? JSONDecoder().decode([OfflineExpenseMutation].self, from: legacyData), !legacy.isEmpty {
                allMutations = legacy
                lastPersistFailed = !Self.persist(allMutations, to: fileURL)
                if !lastPersistFailed {
                    UserDefaults.standard.removeObject(forKey: "spendwise.offline.expense.mutations")
                }
            }
        }
    }

    /// Test-friendly initializer: creates an isolated file-based queue in a temp directory.
    public init(userDefaults: UserDefaults, storageKey: String) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SpendWiseTests-\(storageKey)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.fileURL = directory.appendingPathComponent("mutations.json")
        // Start fresh for tests
        try? FileManager.default.removeItem(at: self.fileURL)
        self.allMutations = []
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
        // Validate mutation before persisting
        switch mutation.type {
        case .add, .update:
            guard mutation.expense != nil else {
                #if DEBUG
                print("[OfflineQueue] Rejected \(mutation.type) mutation: missing expense")
                #endif
                return
            }
        case .delete:
            guard mutation.expenseId != nil else {
                #if DEBUG
                print("[OfflineQueue] Rejected delete mutation: missing expenseId")
                #endif
                return
            }
        }
        guard !mutation.userId.isEmpty, !mutation.month.isEmpty else {
            #if DEBUG
            print("[OfflineQueue] Rejected mutation: empty userId or month")
            #endif
            return
        }
        allMutations.append(mutation)
        persist()
    }

    public func remove(ids: [String]) {
        guard !ids.isEmpty else { return }
        let idSet = Set(ids)
        let snapshot = allMutations
        allMutations.removeAll { idSet.contains($0.id) }
        if !persistOrRevert(snapshot: snapshot) {
            return
        }
    }

    public func clear(userId: String) {
        let snapshot = allMutations
        allMutations.removeAll { $0.userId == userId }
        if !persistOrRevert(snapshot: snapshot) {
            return
        }
    }

    private func persist() {
        if Self.persist(allMutations, to: fileURL) {
            lastPersistFailed = false
            return
        }

        lastPersistFailed = true
        #if DEBUG
        print("[OfflineQueue] persist failed")
        #endif
    }

    /// Persists current state; reverts to snapshot on failure. Returns true if persisted successfully.
    private func persistOrRevert(snapshot: [OfflineExpenseMutation]) -> Bool {
        if Self.persist(allMutations, to: fileURL) {
            lastPersistFailed = false
            return true
        }

        allMutations = snapshot
        lastPersistFailed = true
        #if DEBUG
        print("[OfflineQueue] persist failed, reverted")
        #endif
        return false
    }

    private static func persist(_ mutations: [OfflineExpenseMutation], to fileURL: URL) -> Bool {
        do {
            let data = try JSONEncoder().encode(mutations)
            try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
            return true
        } catch {
            return false
        }
    }

    private static func loadFromDisk(fileURL: URL) -> [OfflineExpenseMutation] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode([OfflineExpenseMutation].self, from: data)
        } catch {
            #if DEBUG
            print("[OfflineQueue] loadFromDisk failed: \(error.localizedDescription)")
            #endif
            return []
        }
    }
}

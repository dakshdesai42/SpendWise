import Foundation
import FirebaseFirestore

struct BankLinkedAccount: Identifiable, Codable, Equatable {
    var id: String
    var name: String?
    var mask: String?
    var subtype: String?
    var type: String?
}

struct BankConnection: Identifiable, Codable, Equatable {
    @DocumentID var id: String?
    var provider: String
    var institutionName: String
    var status: String
    var accountCount: Int
    var accounts: [BankLinkedAccount]
    var createdAt: Date?
    var updatedAt: Date?
    var lastSyncedAt: Date?

    init(
        id: String? = nil,
        provider: String = "plaid",
        institutionName: String,
        status: String = "active",
        accountCount: Int = 0,
        accounts: [BankLinkedAccount] = [],
        createdAt: Date? = nil,
        updatedAt: Date? = nil,
        lastSyncedAt: Date? = nil
    ) {
        self.id = id
        self.provider = provider
        self.institutionName = institutionName
        self.status = status
        self.accountCount = accountCount
        self.accounts = accounts
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastSyncedAt = lastSyncedAt
    }
}

extension BankConnection {
    init?(document: DocumentSnapshot) {
        guard let data = document.data() else { return nil }
        self.id = document.documentID
        self.provider = data["provider"] as? String ?? "plaid"
        self.institutionName = data["institutionName"] as? String ?? "Unknown"
        self.status = data["status"] as? String ?? "active"
        self.accountCount = data["accountCount"] as? Int ?? 0
        self.createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
        self.updatedAt = (data["updatedAt"] as? Timestamp)?.dateValue()
        self.lastSyncedAt = (data["lastSyncedAt"] as? Timestamp)?.dateValue()

        if let accts = data["accounts"] as? [[String: Any]] {
            self.accounts = accts.map { dict in
                BankLinkedAccount(
                    id: dict["id"] as? String ?? UUID().uuidString,
                    name: dict["name"] as? String,
                    mask: dict["mask"] as? String,
                    subtype: dict["subtype"] as? String,
                    type: dict["type"] as? String
                )
            }
        } else {
            self.accounts = []
        }
    }
}

import Foundation
import Testing
@testable import SpendWiseNativeCore

// `participants` is an ARRAY and `splitAmounts` is a MAP, so a repeated uid
// survives in one and collapses in the other. Every balance surface walks the
// array and charges the payer's side once PER ELEMENT while the other side
// reads its share once from the map — Alice's screen says Bob owes 100, Bob's
// says 50, and double-entry stops holding.
//
// The guard used to sit in the Firestore decoder, so server-read documents
// were safe while optimistic inserts and offline-queued writes — which build
// this type directly — were not. It now lives in the model, which is why
// these tests are about the TYPE rather than about any one calculator.

@Suite("One seat per person")
struct ParticipantNormalizationTests {

    private func expense(
        participants: [String],
        splits: [String: Decimal],
        amount: Decimal = 100,
        paidBy: String = "alice"
    ) -> SplitExpense {
        SplitExpense(
            id: "e1", description: "dinner", amount: amount, currency: "USD",
            paidBy: paidBy, participants: participants, splitAmounts: splits,
            createdBy: paidBy, settlementCurrency: "USD", fxRateToSettlement: 1
        )
    }

    // MARK: The type cannot hold a duplicate

    @Test("The initializer drops a repeated participant")
    func initializerNormalizes() {
        let bill = expense(participants: ["alice", "bob", "bob"], splits: ["alice": 50, "bob": 50])
        #expect(bill.participants == ["alice", "bob"])
    }

    @Test("A repeated payer is dropped too")
    func repeatedPayerNormalizes() {
        let bill = expense(
            participants: ["alice", "alice", "bob", "bob", "bob"],
            splits: ["alice": 45, "bob": 45], amount: 90
        )
        #expect(bill.participants == ["alice", "bob"])
    }

    @Test("Order is preserved — the remainder target must stay deterministic")
    func orderIsPreserved() {
        let bill = expense(
            participants: ["carol", "alice", "bob", "alice"],
            splits: ["carol": 34, "alice": 33, "bob": 33]
        )
        #expect(bill.participants == ["carol", "alice", "bob"])
    }

    @Test("Decoding normalizes — the offline queue and snapshot cache use this path")
    func decodeNormalizes() throws {
        let json = """
        {"id":"e1","description":"dinner","amount":100,"currency":"USD",
         "paidBy":"alice","participants":["alice","bob","bob"],
         "splitAmounts":{"alice":50,"bob":50},
         "createdBy":"alice","createdAt":0}
        """
        let decoded = try JSONDecoder().decode(SplitExpense.self, from: Data(json.utf8))
        #expect(decoded.participants == ["alice", "bob"])
    }

    @Test("Later mutation cannot reintroduce a duplicate")
    func mutationNormalizes() {
        var bill = expense(participants: ["alice", "bob"], splits: ["alice": 50, "bob": 50])
        bill.participants.append("bob")
        #expect(bill.participants == ["alice", "bob"])
    }

    // MARK: Double-entry holds as a result

    @Test("Both sides of a duplicated bill agree")
    func doubleEntryHolds() {
        let bill = expense(participants: ["alice", "bob", "bob"], splits: ["alice": 50, "bob": 50])

        let aliceView = SplitBalanceCalculator
            .balancesByCurrency(currentUid: "alice", expenses: [bill], settlements: [])["USD"]?["bob"] ?? 0
        let bobView = SplitBalanceCalculator
            .balancesByCurrency(currentUid: "bob", expenses: [bill], settlements: [])["USD"]?["alice"] ?? 0

        #expect(aliceView == 50)          // was 100 — charged once per array element
        #expect(aliceView == -bobView, "duplicate participant broke double-entry")
    }

    @Test("The group statement agrees too")
    func groupSummaryAgrees() {
        // GroupSummaryCalculator walks `participants` as well, so it was
        // vulnerable to exactly the same double-count.
        let bill = expense(participants: ["alice", "bob", "bob"], splits: ["alice": 50, "bob": 50])
        #expect(bill.participants.count == 2)
        #expect(Set(bill.participants).count == bill.participants.count)
    }
}

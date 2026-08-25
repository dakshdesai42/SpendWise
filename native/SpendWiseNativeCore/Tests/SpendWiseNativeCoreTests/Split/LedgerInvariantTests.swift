import Foundation
import Testing
@testable import SpendWiseNativeCore

/// Property tests for the two-party money rules (see
/// docs/ledger-verification/TWO_PARTY_MONEY_RULES.md).
///
/// These pin the invariants that a balance MUST satisfy, rather than the
/// output of any one example. The rules were previously verified by an
/// external simulation; encoding them here means CI fails instead of a user's
/// ledger.
struct LedgerInvariantTests {

    private let alice = "uid_alice"
    private let bob = "uid_bob"

    private func expense(
        id: String = UUID().uuidString,
        amount: Decimal,
        paidBy: String,
        participants: [String],
        splits: [String: Decimal]? = nil,
        currency: String = "USD",
        settlementCurrency: String? = nil,
        rate: Decimal? = nil
    ) -> SplitExpense {
        SplitExpense(
            id: id,
            description: "test",
            amount: amount,
            currency: currency,
            paidBy: paidBy,
            participants: participants,
            splitAmounts: splits ?? SplitExpense.equalSplit(
                amount: amount, participants: participants, payer: paidBy,
                currencyCode: currency
            ),
            createdBy: paidBy,
            settlementCurrency: settlementCurrency,
            fxRateToSettlement: rate
        )
    }

    private func settlement(
        from: String,
        to: String,
        amount: Decimal,
        currency: String = "USD"
    ) -> SplitSettlement {
        SplitSettlement(
            id: UUID().uuidString,
            fromUid: from,
            toUid: to,
            amount: amount,
            currency: currency,
            createdBy: from
        )
    }

    /// What A believes B owes, in `currency`.
    private func balance(
        _ uid: String,
        against other: String,
        expenses: [SplitExpense],
        settlements: [SplitSettlement],
        currency: String = "USD"
    ) -> Decimal {
        SplitBalanceCalculator.balancesByCurrency(
            currentUid: uid, expenses: expenses, settlements: settlements
        )[currency]?[other] ?? 0
    }

    // MARK: R1 — antisymmetry

    /// THE master rule: the two people must be looking at the same ledger.
    /// Checked over a deterministic sweep rather than one hand-picked case.
    @Test
    func balancesAreAntisymmetricAcrossManyLedgers() {
        var seed: UInt64 = 20_260_730
        func next(_ bound: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(bound))
        }

        for _ in 0..<500 {
            var expenses: [SplitExpense] = []
            var settlements: [SplitSettlement] = []

            for _ in 0..<(1 + next(4)) {
                let cents = 1 + next(50_000)
                let amount = Decimal(cents) / 100
                let payer = next(2) == 0 ? alice : bob
                expenses.append(expense(amount: amount, paidBy: payer, participants: [alice, bob]))
            }
            for _ in 0..<next(3) {
                let cents = 1 + next(50_000)
                settlements.append(settlement(
                    from: next(2) == 0 ? alice : bob,
                    to: next(2) == 0 ? bob : alice,
                    amount: Decimal(cents) / 100
                ))
            }

            let mine = balance(alice, against: bob, expenses: expenses, settlements: settlements)
            let theirs = balance(bob, against: alice, expenses: expenses, settlements: settlements)
            #expect(mine == -theirs, "antisymmetry broken: \(mine) vs \(theirs)")
        }
    }

    // MARK: F1 — duplicated participants (the bug this suite was written for)

    /// `participants` is an array and `splitAmounts` is a map, so a repeated
    /// uid survives in one and collapses in the other. The payer's side must
    /// not charge it twice — that is precisely what made two devices disagree.
    @Test
    func duplicatedParticipantIsChargedExactlyOnce() {
        let bill = expense(
            amount: 100,
            paidBy: alice,
            participants: [alice, bob, bob],
            splits: [alice: 50, bob: 50]
        )
        let aliceView = balance(alice, against: bob, expenses: [bill], settlements: [])
        let bobView = balance(bob, against: alice, expenses: [bill], settlements: [])

        #expect(aliceView == 50)
        #expect(aliceView == -bobView, "duplicate participant broke double-entry")
    }

    @Test
    func repeatedPayerInParticipantsIsStillSkipped() {
        let bill = expense(
            amount: 90,
            paidBy: alice,
            participants: [alice, alice, bob, bob, bob],
            splits: [alice: 45, bob: 45]
        )
        #expect(balance(alice, against: bob, expenses: [bill], settlements: []) == 45)
    }

    // MARK: R10 — settle-to-zero

    /// Paying exactly what the screen shows must zero the balance. If this
    /// fails, users "settle up" and are left holding a residue.
    @Test
    func payingTheDisplayedBalanceZeroesIt() {
        for cents in stride(from: 1, through: 9_999, by: 37) {
            let amount = Decimal(cents) / 100
            let bill = expense(amount: amount, paidBy: alice, participants: [alice, bob])
            let owed = balance(alice, against: bob, expenses: [bill], settlements: [])
            guard owed != 0 else { continue }
            let payment = settlement(from: bob, to: alice, amount: owed)
            let after = balance(alice, against: bob, expenses: [bill], settlements: [payment])
            #expect(after == 0, "residual \(after) after paying \(owed) on a \(amount) bill")
        }
    }

    // MARK: R6 — negative shares cannot move money

    @Test
    func negativeSharesAreClampedAndStaySymmetric() {
        let forged = expense(
            amount: 100,
            paidBy: alice,
            participants: [alice, bob],
            splits: [alice: 150, bob: -50]
        )
        let aliceView = balance(alice, against: bob, expenses: [forged], settlements: [])
        let bobView = balance(bob, against: alice, expenses: [forged], settlements: [])
        #expect(aliceView == 0, "a negative share must never create a debt")
        #expect(aliceView == -bobView)
    }

    // MARK: R7 — currencies never merge

    @Test
    func currenciesAreBucketedSeparately() {
        let usd = expense(amount: 100, paidBy: alice, participants: [alice, bob])
        let eur = expense(amount: 100, paidBy: alice, participants: [alice, bob], currency: "EUR")
        let byCurrency = SplitBalanceCalculator.balancesByCurrency(
            currentUid: alice, expenses: [usd, eur], settlements: []
        )
        #expect(byCurrency["USD"]?[bob] == 50)
        #expect(byCurrency["EUR"]?[bob] == 50)
        #expect(byCurrency.count == 2)
    }

    // MARK: R14 / F2 — dust thresholds agree

    /// The settle-up planner used to admit positions at 0.005 and then discard
    /// them at 0.01, so a position in between showed as open but was never
    /// offered a payment. Admission and retirement must use one threshold.
    @Test
    func everyAdmittedPositionReceivesATransfer() {
        for milli in [5, 7, 9, 10, 25, 100] {
            let value = Decimal(milli) / 1000
            let transfers = SettlementSuggestionCalculator.suggestTransfers(
                netPositions: [alice: value, bob: -value], currency: "USD"
            )
            let planned = transfers.reduce(Decimal(0)) { $0 + $1.amount }
            if value >= SettlementSuggestionCalculator.settlementDust(for: "USD") {
                #expect(!transfers.isEmpty, "position \(value) admitted but never paid")
                #expect(planned == value)
            } else {
                #expect(transfers.isEmpty, "sub-dust position \(value) should not be planned")
            }
        }
    }

    // MARK: R8 — the settle-up plan conserves money

    @Test
    func settlementPlanConservesAndNeverOverpays() {
        let cases: [[String: Decimal]] = [
            ["a": 100, "b": -100],
            ["a": 60, "b": 40, "c": -100],
            ["a": 75, "b": -25, "c": -50],
            ["a": Decimal(string: "33.33")!, "b": Decimal(string: "33.33")!,
             "c": Decimal(string: "-66.66")!],
            ["a": 10, "b": 20, "c": 30, "d": -60],
        ]
        for positions in cases {
            let transfers = SettlementSuggestionCalculator.suggestTransfers(
                netPositions: positions, currency: "USD"
            )
            var moved: [String: Decimal] = [:]
            for t in transfers {
                moved[t.fromUid, default: 0] -= t.amount
                moved[t.toUid, default: 0] += t.amount
            }
            for (uid, want) in positions {
                #expect(moved[uid, default: 0] == want, "\(uid) moved \(moved[uid] ?? 0), owed \(want)")
            }
            // Nobody pays more than they owe.
            for (uid, net) in positions where net < 0 {
                let paid = transfers.filter { $0.fromUid == uid }.reduce(Decimal(0)) { $0 + $1.amount }
                #expect(paid <= -net, "\(uid) asked to pay \(paid) against a debt of \(-net)")
            }
            // At most (people - 1) payments.
            #expect(transfers.count <= positions.count - 1)
        }
    }

    // MARK: R9 — determinism

    /// Two devices must derive the identical plan, because settlements are
    /// recorded against the row the user tapped.
    @Test
    func settlementPlanIsOrderIndependent() {
        let positions: [String: Decimal] = ["a": 50, "b": 30, "c": -20, "d": -60]
        let first = SettlementSuggestionCalculator.suggestTransfers(
            netPositions: positions, currency: "USD"
        )
        // Dictionaries have no guaranteed order; rebuilding it repeatedly
        // exercises different iteration orders for the same logical ledger.
        for _ in 0..<25 {
            var shuffled: [String: Decimal] = [:]
            for (k, v) in positions.shuffled() { shuffled[k] = v }
            let again = SettlementSuggestionCalculator.suggestTransfers(
                netPositions: shuffled, currency: "USD"
            )
            #expect(again == first, "plan changed with input order")
        }
    }

    // MARK: R5 — exact division

    @Test
    func equalSplitSumsExactlyWithRemainderToPayer() {
        for total in [Decimal(10), Decimal(100), Decimal(string: "0.03")!, Decimal(7)] {
            for people in 2...5 {
                let uids = (0..<people).map { "u\($0)" }
                let splits = SplitExpense.equalSplit(
                    amount: total, participants: uids, payer: uids[0], currencyCode: "USD"
                )
                let sum = splits.values.reduce(Decimal(0), +)
                #expect(sum == total, "\(total) over \(people) summed to \(sum)")
            }
        }
    }
}

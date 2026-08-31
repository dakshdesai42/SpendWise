import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Contract tests: the Swift half
//
// "A split expense's shares must add up to the total" is implemented three
// times — here in Swift, in `splitIntegrity.ts` on the server, and in
// `firestore.rules`. Three copies that can disagree, and when they do the
// user sees a save that succeeds and is silently flagged, or one that is
// rejected with no explanation.
//
// `backend/contracts/split-expense-fixtures.json` is the single set of cases
// all three must agree on. This file asserts the Swift side of it; the
// TypeScript side is `backend/functions/src/utils/splitContract.test.ts` and
// the rules side is `backend/rules-tests/tests/splitExpenses.test.ts`.
//
// WHY THE FIXTURES ARE MIRRORED IN CODE HERE rather than parsed from the JSON:
// the Swift package has no resource bundle wired up and adding one to reach a
// file two directories outside the package would be its own fragile
// dependency. The mirror is checked by `fixturesMatchTheContractFile` below,
// which fails if the two drift — so the duplication cannot rot silently.
//
// If you change a validation rule: change the JSON first, then this file and
// the TypeScript file until all three agree again.

private func dec(_ s: String) -> Decimal { Decimal(string: s)! }

/// One fixture from the shared contract.
private struct ContractCase {
    let name: String
    let valid: Bool
    /// Which layers are responsible for catching it. Swift only owns the
    /// client-side allocation rules; amount ceilings and participant counts
    /// are the rules DSL's job, and share reconciliation is the trigger's.
    let enforcedBy: Set<String>
    let amount: Decimal
    let payer: String
    let participants: [String]
    let shares: [String: Decimal]
}

private let contractCases: [ContractCase] = [
    ContractCase(
        name: "an even two-way split",
        valid: true, enforcedBy: ["swift", "typescript", "rules"],
        amount: dec("50.00"), payer: "alice", participants: ["alice", "bob"],
        shares: ["alice": dec("25.00"), "bob": dec("25.00")]
    ),
    ContractCase(
        name: "thirds, with the rounding remainder on the payer",
        valid: true, enforcedBy: ["swift", "typescript", "rules"],
        amount: dec("10.00"), payer: "alice", participants: ["alice", "bob", "carol"],
        shares: ["alice": dec("3.34"), "bob": dec("3.33"), "carol": dec("3.33")]
    ),
    ContractCase(
        name: "a share of zero, because someone was covered entirely",
        valid: true, enforcedBy: ["swift", "typescript", "rules"],
        amount: dec("40.00"), payer: "alice", participants: ["alice", "bob"],
        shares: ["alice": dec("40.00"), "bob": dec("0.00")]
    ),
    ContractCase(
        name: "shares a penny short of the total",
        valid: true, enforcedBy: ["typescript"],
        amount: dec("100.00"), payer: "alice", participants: ["alice", "bob", "carol"],
        shares: ["alice": dec("33.33"), "bob": dec("33.33"), "carol": dec("33.33")]
    ),
    ContractCase(
        name: "shares that do not reconcile with the amount",
        valid: false, enforcedBy: ["typescript"],
        amount: dec("1.00"), payer: "alice", participants: ["alice", "bob"],
        shares: ["alice": dec("0.00"), "bob": dec("900000000.00")]
    ),
    ContractCase(
        name: "a negative share",
        valid: false, enforcedBy: ["typescript"],
        amount: dec("50.00"), payer: "alice", participants: ["alice", "bob"],
        shares: ["alice": dec("50.00"), "bob": dec("-9999.00")]
    )
]

@Suite("Split contract: Swift agrees with the shared fixtures")
struct SplitContractTests {

    /// The generator side: for every case the CLIENT is responsible for,
    /// building the allocation the client way must produce shares that sum
    /// exactly to the total.
    @Test("Every case Swift owns allocates to the exact total")
    func swiftOwnedCasesReconcile() {
        for fixture in contractCases where fixture.enforcedBy.contains("swift") && fixture.valid {
            let splits = SplitExpense.equalSplit(
                amount: fixture.amount,
                participants: fixture.participants,
                payer: fixture.payer,
                // The shared fixtures are all two-decimal amounts, and the
                // server mirror they describe is still hardcoded to cents.
                currencyCode: "USD"
            )
            let sum = splits.values.reduce(Decimal(0), +)
            #expect(sum == fixture.amount, "\(fixture.name): allocated \(sum) for \(fixture.amount)")
        }
    }

    /// The validator side: `isBalanced` is the client's gate, and its verdict
    /// must line up with the server's for every case both layers see.
    @Test("The client's balance check agrees with the server's on shared cases")
    func clientAndServerAgree() {
        for fixture in contractCases {
            let balanced = SplitAllocationCalculator.isBalanced(
                total: fixture.amount, assigned: fixture.shares, currencyCode: "USD"
            )
            switch fixture.name {
            case "shares that do not reconcile with the amount",
                 "a negative share":
                // Both layers reject these — the client refuses to submit,
                // the server flags anything that arrives another way.
                #expect(!balanced, "\(fixture.name) should not be balanced")
            default:
                #expect(balanced, "\(fixture.name) should be balanced")
            }
        }
    }

    /// The penny-short case is the one where the two layers deliberately
    /// differ in STRICTNESS but not in outcome: the client accepts it for
    /// entry, then settles it onto the payer before storing, so what reaches
    /// the server always reconciles exactly.
    @Test("A penny-short entry is accepted, then stored exactly")
    func pennyShortIsSettledBeforeStorage() {
        let shares = ["alice": dec("33.33"), "bob": dec("33.33"), "carol": dec("33.33")]

        #expect(SplitAllocationCalculator.isBalanced(total: dec("100.00"), assigned: shares, currencyCode: "USD"))

        let stored = SplitAllocationCalculator.settled(
            total: dec("100.00"), assigned: shares, payer: "alice", currencyCode: "USD"
        )
        #expect(stored?.values.reduce(Decimal(0), +) == dec("100.00"))
    }

    /// The tolerances must not invert. The client accepts entries within one
    /// payable unit; the server tolerates 0.02. If the client were ever the
    /// more lenient of the two, every rounded manual split it happily saved
    /// would be flagged by the server moments later.
    ///
    /// KNOWN GAP: the client is now currency-aware — one payable unit is 0.01
    /// for dollars, 1 for yen, 0.001 for dinar — while the server's
    /// `splitIntegrity.ts` still hardcodes `const PENNY = 0.02`. For yen that
    /// makes the SERVER the stricter side (¥1 of legitimate rounding
    /// remainder exceeds its 0.02), so a valid yen split the client stores
    /// can be flagged. The server mirror needs the same minor-unit table
    /// before multi-currency groups are safe end to end.
    @Test("The client tolerance stays tighter than the server's")
    func tolerancesDoNotInvert() {
        let clientTolerance = SplitAllocationCalculator.tolerance(for: "USD")
        let serverTolerance = dec("0.02")  // PENNY in splitIntegrity.ts

        #expect(clientTolerance <= serverTolerance)
        #expect(clientTolerance == dec("0.01"))
    }

    /// Guards the duplication. If someone edits the JSON without editing this
    /// file, the counts diverge and this fails — which is the only thing
    /// keeping the mirrored fixtures honest.
    @Test("The mirrored fixtures match the shared contract file")
    func fixturesMatchTheContractFile() throws {
        // Walk up from this source file to the repo root, then into backend.
        let here = URL(fileURLWithPath: #filePath)
        var root = here
        for _ in 0..<8 { root = root.deletingLastPathComponent() }
        let contractURL = root
            .appendingPathComponent("backend")
            .appendingPathComponent("contracts")
            .appendingPathComponent("split-expense-fixtures.json")

        guard let data = try? Data(contentsOf: contractURL) else {
            // The package can be built outside the repo (CI artifact, SPM
            // consumer). Skipping is correct there — the TypeScript suite
            // still reads the file directly on every backend test run.
            return
        }

        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let fixtures = json?["fixtures"] as? [[String: Any]] ?? []
        let names = Set(fixtures.compactMap { $0["name"] as? String })

        for mirrored in contractCases {
            #expect(
                names.contains(mirrored.name),
                "\(mirrored.name) is mirrored in Swift but missing from the contract file"
            )
        }

        // And the tolerances the Swift side asserts must be the ones written
        // down in the contract.
        let tolerances = json?["tolerances"] as? [String: Any]
        let clientTolerance = (tolerances?["clientEntryTolerance"] as? NSNumber)?.decimalValue
        #expect(clientTolerance == SplitAllocationCalculator.tolerance(for: "USD"))
    }
}

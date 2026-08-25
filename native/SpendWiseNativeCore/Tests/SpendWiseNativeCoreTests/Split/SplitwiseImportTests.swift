import Foundation
import Testing
@testable import SpendWiseNativeCore

// MARK: - Splitwise import
//
// The migration must be penny-exact: shares reconstruct from net columns,
// payments become settlements with the right direction, the trailing
// balance row never imports, and anything ambiguous is REPORTED, not
// guessed.

@Suite("Splitwise importer")
struct SplitwiseImportTests {

    private let sample = """
    Date,Description,Category,Cost,Currency,Alice,Bob,Chandler
    2023-06-12,Dinner,Food and drink,60.00,USD,40.00,-20.00,-20.00
    2023-06-13,"Taxi, airport",Transport,30.00,USD,-10.00,20.00,-10.00
    2023-06-14,Alice paid Bob,Payment,20.00,USD,20.00,-20.00,0.00
    ,Total balance,,,USD,50.00,-20.00,-30.00
    """

    private var mapping: [String: String] {
        ["Alice": "uid-a", "Bob": "uid-b", "Chandler": "uid-c"]
    }

    private func plan(_ csv: SplitwiseCSV) -> SplitwiseImporter.Plan {
        SplitwiseImporter.buildPlan(
            csv: csv,
            groupName: "NYC 2023",
            mapping: mapping,
            displayNames: ["uid-a": "Alice", "uid-b": "Bob", "uid-c": "Chandler"],
            importerUid: "uid-a",
            groupId: "g-import"
        )
    }

    @Test("Header, quoted fields, and the balance row parse correctly")
    func parsing() throws {
        let csv = try SplitwiseImporter.parse(sample)
        #expect(csv.memberNames == ["Alice", "Bob", "Chandler"])
        #expect(csv.rows.count == 3)                       // balance row dropped
        #expect(csv.rows[1].description == "Taxi, airport") // comma inside quotes
        #expect(csv.skipped.isEmpty)
    }

    @Test("Shares reconstruct penny-exact from net columns")
    func shareReconstruction() throws {
        let csv = try SplitwiseImporter.parse(sample)
        let result = plan(csv)

        #expect(result.expenses.count == 2)
        #expect(result.settlements.count == 1)
        #expect(result.skipped.isEmpty)

        // Dinner: Alice paid 60; everyone's share is 20.
        let dinner = result.expenses.first { $0.description == "Dinner" }!
        #expect(dinner.paidBy == "uid-a")
        #expect(dinner.splitAmounts == ["uid-a": 20, "uid-b": 20, "uid-c": 20])
        #expect(dinner.amount == 60)

        // Taxi: Bob paid 30; shares 10 each.
        let taxi = result.expenses.first { $0.description == "Taxi, airport" }!
        #expect(taxi.paidBy == "uid-b")
        #expect(taxi.splitAmounts.values.reduce(0, +) == 30)
    }

    @Test("Payments become settlements in the right direction")
    func paymentDirection() throws {
        let csv = try SplitwiseImporter.parse(sample)
        let result = plan(csv)
        let payment = result.settlements[0]
        #expect(payment.fromUid == "uid-a")   // Alice paid…
        #expect(payment.toUid == "uid-b")     // …Bob
        #expect(payment.amount == 20)
        #expect(payment.groupId == "g-import")
    }

    @Test("Imported ledger balances match Splitwise's final balances")
    func balancesMatch() throws {
        let csv = try SplitwiseImporter.parse(sample)
        let result = plan(csv)
        // Splitwise's own trailing row said: Alice +50, Bob −20, Chandler −30.
        let nets = ["uid-a", "uid-b", "uid-c"].map { uid in
            SplitBalanceCalculator.balances(
                currentUid: uid,
                expenses: result.expenses,
                settlements: result.settlements
            ).values.reduce(Decimal(0), +)
        }
        #expect(nets[0] == 50)
        #expect(nets[1] == -20)
        #expect(nets[2] == -30)
    }

    @Test("Historical dates survive the trip")
    func datesPreserved() throws {
        let csv = try SplitwiseImporter.parse(sample)
        let result = plan(csv)
        let year = Calendar(identifier: .gregorian).component(.year, from: result.earliestDate!)
        #expect(year == 2023)
    }

    @Test("Unmapped members skip the row with a reason, never guess")
    func unmappedMembersReported() throws {
        let csv = try SplitwiseImporter.parse(sample)
        let partial = SplitwiseImporter.buildPlan(
            csv: csv,
            groupName: "X",
            mapping: ["Alice": "uid-a", "Bob": "uid-b"],   // Chandler missing
            displayNames: [:],
            importerUid: "uid-a",
            groupId: "g"
        )
        // Dinner + taxi involve Chandler → skipped; the A→B payment imports.
        #expect(partial.expenses.isEmpty)
        #expect(partial.settlements.count == 1)
        #expect(partial.skipped.count == 2)
    }

    @Test("A non-Splitwise CSV is refused with guidance")
    func wrongFileRefused() {
        #expect(throws: SplitwiseImportError.notASplitwiseExport) {
            _ = try SplitwiseImporter.parse("Name,Amount\nCoffee,4.50")
        }
    }
}

// MARK: - A real export, and the self-check
//
// The synthetic sample above is tidy. This suite uses rows taken verbatim
// from an actual four-person trip export, because the shapes that break an
// importer only show up in real files: a member sitting out a bill, cents
// that don't divide evenly, someone else fronting the whole tab, blank
// separator lines, and a closing-balance row whose empty cells are spaces.
//
// THE PROMISE: the rebuilt ledger reproduces the balances Splitwise printed
// at the bottom of the file, to the cent. That row is ground truth, so the
// import can prove itself instead of asking to be believed.

@Suite("Splitwise import — real export")
struct SplitwiseRealExportTests {

    /// Verbatim rows, including the blank lines and the ", , ," balance row.
    private let export = """
    Date,Description,Category,Cost,Currency,Daksh Desai,Dhruvil Desai,Abhi Desai,Shreyank Desai

    2026-06-26,Malgudi Food ,General,1400.00,USD,1050.00,-350.00,-350.00,-350.00
    2026-06-26,Tuk Tuk,Taxi,150.00,USD,112.50,-37.50,-37.50,-37.50
    2026-06-26,outing,General,650.00,USD,433.33,0.00,-216.66,-216.67
    2026-06-26,Outing,General,1334.00,USD,-333.50,-333.50,-333.50,1000.50
    2026-06-26,additional,General,1120.00,USD,560.00,0.00,-560.00,0.00
    2026-06-26,7/11,General,120.00,USD,-30.00,90.00,-30.00,-30.00
    2026-07-04,Dhruvil D. paid Abhi D.,Payment,550.34,USD,0.00,550.34,-550.34,0.00
    2026-07-04,Dhruvil D. paid Daksh D.,Payment,339.66,USD,-339.66,339.66,0.00,0.00

    2026-07-19,Total balance, , ,USD,1452.67,259.00,-2078.00,366.33
    """

    private let uids = [
        "Daksh Desai": "u_daksh",
        "Dhruvil Desai": "u_dhruvil",
        "Abhi Desai": "u_abhi",
        "Shreyank Desai": "u_shreyank"
    ]

    private func plan(_ csv: SplitwiseCSV, mapping: [String: String]? = nil) -> SplitwiseImporter.Plan {
        SplitwiseImporter.buildPlan(
            csv: csv,
            groupName: "Thailand",
            mapping: mapping ?? uids,
            displayNames: [:],
            importerUid: "u_daksh",
            groupId: "g1"
        )
    }

    @Test("Every row lands — nothing quietly dropped")
    func nothingSkipped() throws {
        let built = plan(try SplitwiseImporter.parse(export))
        #expect(built.expenses.count == 6)
        #expect(built.settlements.count == 2)
        #expect(built.skipped.isEmpty)
    }

    @Test("The rebuilt ledger reproduces Splitwise's own closing balances")
    func balancesReconcile() throws {
        let result = plan(try SplitwiseImporter.parse(export)).reconciliation
        #expect(result.checked)                 // there was a yardstick…
        #expect(result.discrepancies.isEmpty)   // …and we hit it
        #expect(result.matches)
    }

    @Test("A ledger that doesn't add up is caught before anything is written")
    func brokenBalancesAreCaught() throws {
        let tampered = export.replacingOccurrences(of: "USD,1452.67", with: "USD,999.00")
        let result = plan(try SplitwiseImporter.parse(tampered)).reconciliation
        #expect(result.checked)
        #expect(!result.matches)
        #expect(result.discrepancies.map(\.memberName) == ["Daksh Desai"])
    }

    @Test("An export with no balance row imports, but never claims to be verified")
    func unverifiableIsHonest() throws {
        // NB: the multi-line literal's indentation is stripped by the
        // compiler, so match the *stripped* text, not the source text.
        let noTotals = export.replacingOccurrences(
            of: "\n2026-07-19,Total balance, , ,USD,1452.67,259.00,-2078.00,366.33",
            with: ""
        )
        #expect(!noTotals.contains("Total balance"))   // the edit really landed
        let result = plan(try SplitwiseImporter.parse(noTotals)).reconciliation
        #expect(!result.checked)
        #expect(!result.matches)   // unverified is not the same as correct
    }

    @Test("A member who sat out a bill is not charged for it")
    func nonParticipantExcluded() throws {
        let built = plan(try SplitwiseImporter.parse(export))
        let bill = try #require(built.expenses.first { $0.description == "additional" })
        #expect(bill.paidBy == "u_daksh")
        #expect(Set(bill.participants) == ["u_daksh", "u_abhi"])
        #expect(bill.splitAmounts["u_dhruvil"] == nil)
    }

    @Test("Whoever actually fronted the tab is credited as payer")
    func payerIsWhoeverPaid() throws {
        let built = plan(try SplitwiseImporter.parse(export))
        let bill = try #require(built.expenses.first { $0.description == "Outing" })
        #expect(bill.paidBy == "u_shreyank")
        #expect(bill.splitAmounts.values.reduce(Decimal(0), +) == bill.amount)
    }

    @Test("Uneven cents are preserved, and still sum to the bill")
    func centsSurvive() throws {
        let built = plan(try SplitwiseImporter.parse(export))
        let bill = try #require(built.expenses.first { $0.description == "outing" })
        #expect(bill.splitAmounts["u_abhi"] == Decimal(string: "216.66"))
        #expect(bill.splitAmounts["u_daksh"] == Decimal(string: "216.67"))
        #expect(bill.splitAmounts.values.reduce(Decimal(0), +) == Decimal(string: "650.00"))
    }

    @Test("Rows involving someone unmapped are skipped with a reason, never guessed")
    func unmappedReported() throws {
        var partial = uids
        partial["Shreyank Desai"] = nil
        let built = plan(try SplitwiseImporter.parse(export), mapping: partial)

        #expect(built.skipped.count == 5)                          // the rows he's in
        #expect(built.skipped.allSatisfy { $0.contains("unmapped") })
        #expect(built.expenses.map(\.description) == ["additional"]) // the one he isn't
        #expect(built.settlements.count == 2)
    }

    // MARK: File-format hazards

    @Test("A Windows/Excel export carrying a BOM is still recognised")
    func bomTolerated() throws {
        let csv = try SplitwiseImporter.parse("\u{FEFF}" + export)
        #expect(csv.memberNames.first == "Daksh Desai")
    }

    @Test("Amounts survive whatever a spreadsheet did to their formatting")
    func localisedAmounts() {
        #expect(SplitwiseImporter.parseDecimal("1234.56") == Decimal(string: "1234.56"))
        #expect(SplitwiseImporter.parseDecimal("1,234.56") == Decimal(string: "1234.56"))     // US
        #expect(SplitwiseImporter.parseDecimal("1.234,56") == Decimal(string: "1234.56"))     // Europe
        #expect(SplitwiseImporter.parseDecimal("1,23,456.78") == Decimal(string: "123456.78")) // lakh
        #expect(SplitwiseImporter.parseDecimal("-350.00") == Decimal(string: "-350.00"))
        #expect(SplitwiseImporter.parseDecimal(" ") == nil)
    }

    @Test("Skip reasons point at a line the user can actually find")
    func skipReasonsCiteLines() throws {
        let broken = export.replacingOccurrences(of: "2026-06-26,Tuk Tuk", with: "not-a-date,Tuk Tuk")
        let csv = try SplitwiseImporter.parse(broken)
        #expect(csv.skipped.count == 1)
        #expect(csv.skipped[0].hasPrefix("Line 4:"))
    }
}

// MARK: - End to end: the import lands settled, untouched
//
// THE COMPLAINT THIS PINS SHUT: "why do I have to turn on debt
// simplification for the balance to be 0?" You don't. Splitwise settles by
// person-level nets (its own closing-balance row says so), so an import
// adopts that semantics automatically. A trip that is square in Splitwise
// must be square here the moment it lands — no settings visit.

private final class ImportServiceStub: SplitService, @unchecked Sendable {
    private struct Sub: SplitRealtimeSubscription { func cancel() {} }
    func friends(userId: String) async throws -> [SplitFriend] { [] }
    func sendFriendRequest(userId: String, email: String) async throws -> SplitFriend {
        SplitFriend(friendUid: "x", displayName: "X", email: email, status: .outgoing)
    }
    func sendFriendRequest(userId: String, friendUid: String) async throws -> SplitFriend {
        SplitFriend(friendUid: friendUid, displayName: "X", email: "", status: .outgoing)
    }
    func respondToFriendRequest(userId: String, friendUid: String, accept: Bool) async throws {}
    func removeFriend(userId: String, friendUid: String) async throws {}
    func searchUsers(matching query: String, excluding userId: String) async throws -> [SplitFriend] { [] }
    func splitExpenses(userId: String) async throws -> [SplitExpense] { [] }
    func addSplitExpense(_ expense: SplitExpense) async throws {}
    func deleteSplitExpense(id: String) async throws {}
    func settlements(userId: String) async throws -> [SplitSettlement] { [] }
    func addSettlement(_ settlement: SplitSettlement) async throws {}
    func deleteSettlement(id: String) async throws {}
    func groups(userId: String) async throws -> [SplitGroup] { [] }
    func createGroup(_ group: SplitGroup) async throws {}
    func deleteGroup(id: String) async throws {}
    func observeGroupActivity(
        userId: String, groupId: String,
        onUpdate: @escaping (SplitGroupRealtimeSnapshot) -> Void,
        onError: @escaping (String) -> Void
    ) -> SplitRealtimeSubscription? { Sub() }
}

@Suite("Splitwise import — lands settled")
@MainActor
struct SplitwiseImportLandingTests {

    private let export = """
    Date,Description,Category,Cost,Currency,Daksh Desai,Dhruvil Desai,Abhi Desai,Shreyank Desai

    2026-06-26,Malgudi Food ,General,1400.00,USD,1050.00,-350.00,-350.00,-350.00
    2026-06-26,Tuk Tuk,Taxi,150.00,USD,112.50,-37.50,-37.50,-37.50
    2026-06-26,outing,General,650.00,USD,433.33,0.00,-216.66,-216.67
    2026-06-26,Outing,General,1334.00,USD,-333.50,-333.50,-333.50,1000.50
    2026-06-26,additional,General,1120.00,USD,560.00,0.00,-560.00,0.00
    2026-06-26,7/11,General,120.00,USD,-30.00,90.00,-30.00,-30.00
    2026-07-04,Dhruvil D. paid Abhi D.,Payment,550.34,USD,0.00,550.34,-550.34,0.00
    2026-07-04,Dhruvil D. paid Daksh D.,Payment,339.66,USD,-339.66,339.66,0.00,0.00

    2026-07-19,Total balance, , ,USD,1452.67,259.00,-2078.00,366.33
    """

    @Test("A trip square in Splitwise is square here on arrival — no toggle")
    func settledFileLandsSettled() async throws {
        let csv = try SplitwiseImporter.parse(export)
        let plan = SplitwiseImporter.buildPlan(
            csv: csv,
            groupName: "Thailand",
            mapping: [
                "Daksh Desai": "u_daksh",
                "Dhruvil Desai": "u_dhruvil",
                "Abhi Desai": "u_abhi",
                "Shreyank Desai": "u_shreyank"
            ],
            displayNames: [:],
            importerUid: "u_daksh",
            groupId: "g1"
        )

        let vm = SplitViewModel(
            service: ImportServiceStub(),
            makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        let ok = await vm.importSplitwise(plan: plan, userId: "u_daksh")
        #expect(ok)

        let group = try #require(vm.groups.first(where: { $0.id == "g1" }))
        // Net semantics adopted automatically — the file's own convention.
        #expect(group.simplifyDebts == true)
        // The trip arrives knowing when it happened — no setup visit.
        #expect(group.startDate == plan.earliestDate)
        #expect(group.endDate == plan.latestDate)
        // This fixture is NOT fully settled (real remaining debts) — but the
        // debts shown must be the net ones, mirroring Splitwise's closing
        // row, not a pairwise re-derivation.
        let debts = vm.openDebts(in: group)
        #expect(!debts.isEmpty)
        // Abhi is the group's only true debtor (−2078.00): every transfer
        // should flow FROM him, none between the three creditors.
        #expect(debts.allSatisfy { $0.fromUid == "u_abhi" })
    }

    @Test("A FULLY settled export shows zero debts on arrival")
    func fullySettledShowsNothing() async throws {
        // Close the fixture's remaining nets with three exact payments.
        let closed = export.replacingOccurrences(
            of: "\n2026-07-19,Total balance, , ,USD,1452.67,259.00,-2078.00,366.33",
            with: """

            2026-07-05,Abhi D. paid Daksh D.,Payment,1452.67,USD,-1452.67,0.00,1452.67,0.00
            2026-07-05,Abhi D. paid Dhruvil D.,Payment,259.00,USD,0.00,-259.00,259.00,0.00
            2026-07-05,Abhi D. paid Shreyank D.,Payment,366.33,USD,0.00,0.00,366.33,-366.33

            2026-07-19,Total balance, , ,USD,0.00,0.00,0.00,0.00
            """
        )
        let csv = try SplitwiseImporter.parse(closed)
        let plan = SplitwiseImporter.buildPlan(
            csv: csv,
            groupName: "Thailand",
            mapping: [
                "Daksh Desai": "u_daksh",
                "Dhruvil Desai": "u_dhruvil",
                "Abhi Desai": "u_abhi",
                "Shreyank Desai": "u_shreyank"
            ],
            displayNames: [:],
            importerUid: "u_daksh",
            groupId: "g1"
        )
        #expect(plan.reconciliation.matches)   // the file's own math holds

        let vm = SplitViewModel(
            service: ImportServiceStub(),
            makeId: { UUID().uuidString },
            writeQueue: SplitWriteQueue(testStorageKey: UUID().uuidString)
        , snapshotStore: SnapshotStore.temporary())
        _ = await vm.importSplitwise(plan: plan, userId: "u_daksh")
        let group = try #require(vm.groups.first(where: { $0.id == "g1" }))

        #expect(vm.openDebts(in: group).isEmpty)   // zero, automatically
        #expect(vm.isGroupSettled(group))          // and the header agrees
    }
}

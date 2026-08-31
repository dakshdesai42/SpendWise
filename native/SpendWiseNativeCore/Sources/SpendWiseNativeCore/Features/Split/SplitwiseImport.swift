import Foundation

// MARK: - Splitwise import
//
// The switching feature: Splitwise exports a group as CSV; this turns that
// file into a real SpendWise group with its full history — bills with
// reconstructed payers and shares, payments as settlements, dates intact.
//
// Splitwise's format (one column per member, values are each member's NET
// effect for that row: positive = owed money by the group, negative = owes):
//
//   Date,Description,Category,Cost,Currency,Alice,Bob,Chandler
//   2023-06-12,Dinner,Food and drink,60.00,USD,40.00,-20.00,-20.00
//   2023-06-13,Alice paid Bob,Payment,20.00,USD,20.00,-20.00,0.00
//   2023-07-01,Total balance, , ,USD,12.00,-4.00,-8.00
//
// Reconstruction: net_i = paid_i − share_i. Assuming the standard single
// payer (the row's most-positive member), paid_payer = Cost, so
// share_payer = Cost − net_payer and share_other = −net_other.
// Rows that don't reconstruct cleanly are reported, never guessed.
//
// Note the sign convention, which holds for payments too: the person who
// PAID is positive. "Alice paid Bob 20" means paid_Alice = 20, share_Bob =
// 20, so Alice is +20 and Bob is −20.
//
// THE TRAILING "Total balance" ROW IS GROUND TRUTH. Splitwise states each
// member's final balance there, so the import can check its own arithmetic
// instead of asking the user to take it on faith. An import that doesn't
// reproduce those numbers exactly is a bug we surface, not ship.

// MARK: Parsed file

public struct SplitwiseCSV: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public let date: Date
        public let description: String
        public let category: String
        public let cost: Decimal
        public let currency: String
        /// Member name → net effect for this row.
        public let nets: [String: Decimal]
        public var isPayment: Bool { category.caseInsensitiveCompare("Payment") == .orderedSame }
    }

    public let memberNames: [String]
    public let rows: [Row]
    /// Rows the parser had to skip, with human reasons — shown, not hidden.
    public let skipped: [String]
    /// Splitwise's own closing balance per member, from the "Total balance"
    /// row. Empty if the export omitted it. This is what the rebuilt ledger
    /// is checked against.
    public let declaredBalances: [String: Decimal]
    /// How many rows carried a day/month-ambiguous slashed date (03/04/2026).
    /// They import day-first; the review step warns instead of guessing
    /// silently — a whole trip shifted by a transposed month is the kind of
    /// wrongness nobody notices until much later.
    public let ambiguousDateCount: Int

    public init(
        memberNames: [String],
        rows: [Row],
        skipped: [String],
        declaredBalances: [String: Decimal] = [:],
        ambiguousDateCount: Int = 0
    ) {
        self.memberNames = memberNames
        self.rows = rows
        self.skipped = skipped
        self.declaredBalances = declaredBalances
        self.ambiguousDateCount = ambiguousDateCount
    }
}

public enum SplitwiseImportError: Error, LocalizedError, Equatable {
    case notASplitwiseExport
    case noMembers
    case empty

    public var errorDescription: String? {
        switch self {
        case .notASplitwiseExport:
            return "This doesn't look like a Splitwise export. In Splitwise: group → settings → Export as spreadsheet."
        case .noMembers:
            return "No member columns found in the file."
        case .empty:
            return "The file has no expenses to import."
        }
    }
}

public enum SplitwiseImporter {

    // MARK: CSV parsing

    /// One parsed record, tagged with the file line it started on. Blank
    /// lines are dropped, so the index in this array is NOT the line number —
    /// and a skip reason that cites the wrong line is worse than none.
    struct Record {
        let line: Int
        let fields: [String]
    }

    /// RFC-4180-ish field splitter: quoted fields, escaped quotes, commas
    /// and newlines inside quotes.
    static func parseCSVRecords(_ text: String) -> [Record] {
        var records: [Record] = []
        var field = ""
        var record: [String] = []
        var inQuotes = false
        var iterator = text.makeIterator()
        var pending: Character?
        var line = 1
        var recordStartLine = 1

        func endField() { record.append(field); field = "" }
        func endRecord() {
            endField()
            if !(record.count == 1 && record[0].isEmpty) {
                records.append(Record(line: recordStartLine, fields: record))
            }
            record = []
            recordStartLine = line
        }

        while let ch = pending ?? iterator.next() {
            pending = nil
            // Counts newlines inside quoted fields too — the file line
            // really did advance, even though the record continues.
            if ch == "\n" { line += 1 }
            if inQuotes {
                if ch == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else {
                switch ch {
                case "\"": inQuotes = true
                case ",": endField()
                case "\r": break
                case "\n": endRecord()
                default: field.append(ch)
                }
            }
        }
        endRecord()
        return records
    }

    /// ISO first — that is what Splitwise actually emits, and it is the only
    /// unambiguous form. The slashed fallbacks exist for hand-edited files;
    /// day-first is tried before month-first because a file that has been
    /// through a spreadsheet is far more likely to be local format, and
    /// genuinely ambiguous values (03/04/2026) are flagged by the caller
    /// rather than silently guessed.
    private static let dateFormats = ["yyyy-MM-dd", "yyyy/MM/dd", "dd-MM-yyyy", "d/M/yyyy", "M/d/yyyy"]

    static func parseDate(_ raw: String) -> Date? {
        parseDateDetailed(raw)?.date
    }

    /// A parsed date plus whether the raw form was day/month-ambiguous.
    struct ParsedDate {
        let date: Date
        let ambiguousDayMonth: Bool
    }

    static func parseDateDetailed(_ raw: String) -> ParsedDate? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in dateFormats {
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                // NOON UTC, not midnight: a date-only parse lands at
                // 00:00 UTC, which every timezone west of Greenwich renders
                // as the PREVIOUS day — an imported June 12 dinner showing
                // June 11 in New York. Noon keeps the calendar day stable
                // across the whole inhabited world (UTC−12 … UTC+14 all
                // agree on the date at 12:00 UTC except the +13/+14
                // islands, the least-bad tradeoff a fixed instant allows).
                return ParsedDate(
                    date: date.addingTimeInterval(12 * 60 * 60),
                    ambiguousDayMonth: isDayMonthAmbiguous(trimmed)
                )
            }
        }
        return nil
    }

    /// "03/04/2026" is March 4 to an American and April 3 to nearly everyone
    /// else. Day-first wins here (see `dateFormats` for why), but genuinely
    /// ambiguous values — both leading numbers a valid month, and different —
    /// are counted so the review step can warn. ISO dates (year first) never
    /// qualify: their third segment isn't a 4-digit year.
    static func isDayMonthAmbiguous(_ trimmed: String) -> Bool {
        let parts = trimmed.split(whereSeparator: { $0 == "/" || $0 == "-" })
        guard parts.count == 3,
              parts[2].count == 4, Int(parts[2]) != nil,
              let first = Int(parts[0]), let second = Int(parts[1]) else { return false }
        return first != second
            && (1...12).contains(first)
            && (1...12).contains(second)
    }

    /// Splitwise writes plain `1234.56`, but files that have been opened in a
    /// spreadsheet come back localised: `1,234.56` (US/India) or `1.234,56`
    /// (much of Europe). Getting this wrong turns 1.234,56 into 1.23, so the
    /// separator roles are decided from the string itself rather than assumed.
    static func parseDecimal(_ raw: String) -> Decimal? {
        var cleaned = raw.trimmingCharacters(in: .whitespaces)
        // Currency symbols and spaces (including non-breaking) are noise here.
        cleaned = cleaned.filter { $0.isNumber || $0 == "." || $0 == "," || $0 == "-" || $0 == "+" }
        guard !cleaned.isEmpty, cleaned != "-", cleaned != "+" else { return nil }

        let lastDot = cleaned.lastIndex(of: ".")
        let lastComma = cleaned.lastIndex(of: ",")
        switch (lastDot, lastComma) {
        case let (dot?, comma?):
            // Both present: the RIGHTMOST one is the decimal separator.
            if dot > comma {
                cleaned = cleaned.replacingOccurrences(of: ",", with: "")
            } else {
                cleaned = cleaned.replacingOccurrences(of: ".", with: "")
                cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
            }
        case (nil, let comma?):
            // Only commas. Exactly two trailing digits after a single comma
            // reads as a decimal ("1234,56"); anything else is grouping.
            let after = cleaned.distance(from: cleaned.index(after: comma), to: cleaned.endIndex)
            let commaCount = cleaned.filter { $0 == "," }.count
            if commaCount == 1 && after == 2 {
                cleaned = cleaned.replacingOccurrences(of: ",", with: ".")
            } else {
                cleaned = cleaned.replacingOccurrences(of: ",", with: "")
            }
        default:
            break
        }
        return Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// The closing-balance row, under any of the labels Splitwise has used.
    private static func isTotalBalanceRow(_ description: String) -> Bool {
        let name = description.trimmingCharacters(in: .whitespaces).lowercased()
        return name == "total balance" || name == "balance" || name == "total"
    }

    /// Parses a Splitwise group export.
    public static func parse(_ text: String) throws -> SplitwiseCSV {
        // Exports downloaded on Windows (and anything that has been through
        // Excel) carry a UTF-8 BOM. Left in place it welds itself to the
        // first header cell, "Date" never matches, and a perfectly good file
        // is rejected as "not a Splitwise export".
        var text = text
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }

        let records = parseCSVRecords(text)
        guard let header = records.first?.fields else { throw SplitwiseImportError.empty }

        // Fixed columns, then one per member.
        let expected = ["Date", "Description", "Category", "Cost", "Currency"]
        guard header.count > expected.count,
              zip(header, expected).allSatisfy({ $0.0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare($0.1) == .orderedSame }) else {
            throw SplitwiseImportError.notASplitwiseExport
        }
        // Two columns with the same display name must stay two PEOPLE.
        // Everything downstream — nets, mapping, the reconciliation check —
        // keys by name, so a silent collision would pour two ledgers into
        // one person and the self-check would inherit the same merge and
        // pass. Disambiguate at the door: "Alex", "Alex (2)".
        // Each member keeps their REAL column index: skipping an empty
        // header cell must not shift every later member one column left —
        // that reindexing poured each person's amounts into their
        // neighbour's ledger.
        var memberColumns: [(name: String, column: Int)] = []
        var seen: [String: Int] = [:]
        for (offset, raw) in header.dropFirst(expected.count).enumerated() {
            let name = raw.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            let count = (seen[name] ?? 0) + 1
            seen[name] = count
            memberColumns.append((
                name: count == 1 ? name : "\(name) (\(count))",
                column: expected.count + offset
            ))
        }
        let memberNames = memberColumns.map(\.name)
        guard !memberNames.isEmpty else { throw SplitwiseImportError.noMembers }

        var rows: [SplitwiseCSV.Row] = []
        var skipped: [String] = []
        var declaredBalances: [String: Decimal] = [:]
        var ambiguousDateCount = 0

        func memberValues(_ record: [String]) -> [String: Decimal] {
            var values: [String: Decimal] = [:]
            for member in memberColumns {
                if member.column < record.count, let value = parseDecimal(record[member.column]) {
                    values[member.name] = value
                }
            }
            return values
        }

        for entry in records.dropFirst() {
            let record = entry.fields
            let line = entry.line
            guard record.count >= expected.count + 1 else { continue }
            let description = record[1].trimmingCharacters(in: .whitespaces)

            // The closing balance row is state, not history — but it is the
            // yardstick everything else gets measured against, so keep it.
            if isTotalBalanceRow(description) {
                declaredBalances = memberValues(record)
                continue
            }
            if description.isEmpty && record[0].trimmingCharacters(in: .whitespaces).isEmpty { continue }

            guard let parsedDate = parseDateDetailed(record[0]) else {
                skipped.append("Line \(line): \"\(description)\" — unreadable date \"\(record[0])\"")
                continue
            }
            let date = parsedDate.date
            if parsedDate.ambiguousDayMonth { ambiguousDateCount += 1 }
            guard let cost = parseDecimal(record[3]), cost > 0 else {
                skipped.append("Line \(line): \"\(description)\" — unreadable amount \"\(record[3])\"")
                continue
            }

            rows.append(SplitwiseCSV.Row(
                date: date,
                description: description,
                category: record[2].trimmingCharacters(in: .whitespaces),
                cost: cost,
                currency: record[4].trimmingCharacters(in: .whitespaces).uppercased(),
                nets: memberValues(record)
            ))
        }

        guard !rows.isEmpty else { throw SplitwiseImportError.empty }
        return SplitwiseCSV(
            memberNames: memberNames,
            rows: rows,
            skipped: skipped,
            declaredBalances: declaredBalances,
            ambiguousDateCount: ambiguousDateCount
        )
    }

    // MARK: Plan building

    /// Everything the import will write, derived BEFORE any network call so
    /// the user can review exactly what lands.
    /// The import's self-check: does the rebuilt ledger land on the exact
    /// balances Splitwise printed at the bottom of the file?
    public struct Reconciliation: Sendable, Equatable {
        public struct Discrepancy: Sendable, Equatable {
            public let memberName: String
            /// What Splitwise says the member's balance is.
            public let expected: Decimal
            /// What the rebuilt ledger produces.
            public let actual: Decimal
            public var difference: Decimal { actual - expected }
        }

        /// False when the export had no balance row to check against — the
        /// import is not *wrong*, it is merely unverified, and says so.
        public let checked: Bool
        public let discrepancies: [Discrepancy]
        public var matches: Bool { checked && discrepancies.isEmpty }
    }

    public struct Plan: Sendable {
        public let groupName: String
        public let currency: String
        public let memberUids: [String]
        public let memberNames: [String: String]
        public let expenses: [SplitExpense]
        public let settlements: [SplitSettlement]
        /// Rows that couldn't be converted, with reasons.
        public let skipped: [String]
        /// Proof the rebuilt ledger agrees with Splitwise, to the cent.
        public let reconciliation: Reconciliation

        public var earliestDate: Date? { (expenses.map(\.createdAt) + settlements.map(\.createdAt)).min() }
        public var latestDate: Date? { (expenses.map(\.createdAt) + settlements.map(\.createdAt)).max() }
    }

    /// Builds the write plan from a parsed file + the user's name→uid mapping.
    /// Every CSV member must be mapped (consent model: real accounts only).
    public static func buildPlan(
        csv: SplitwiseCSV,
        groupName: String,
        mapping: [String: String],      // CSV name → uid
        displayNames: [String: String], // uid → display name
        importerUid: String,
        groupId: String,
        makeId: () -> String = { UUID().uuidString }
    ) -> Plan {
        var expenses: [SplitExpense] = []
        var settlements: [SplitSettlement] = []
        var skipped = csv.skipped

        let mappedUids = csv.memberNames.compactMap { mapping[$0] }
        // Dominant currency becomes the group's settlement currency.
        var currencyCounts: [String: Int] = [:]
        for row in csv.rows { currencyCounts[row.currency, default: 0] += 1 }
        // DETERMINISTIC TIE-BREAK. `max(by:)` over a dictionary picks an
        // arbitrary winner when two currencies appear equally often, because
        // dictionary iteration order is not stable — so the same CSV could
        // import into a different settlement currency on a second run, and
        // two people importing the same export could disagree. Ties now go to
        // the alphabetically first code.
        let groupCurrency = currencyCounts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .first?.key ?? "USD"

        for row in csv.rows {
            // Only members with a net effect participate in this row.
            let active = row.nets.filter { abs(($0.value as NSDecimalNumber).doubleValue) >= 0.005 }
            guard !active.isEmpty else {
                skipped.append("\"\(row.description)\" — no member amounts")
                continue
            }
            guard active.keys.allSatisfy({ mapping[$0] != nil }) else {
                skipped.append("\"\(row.description)\" — involves an unmapped member")
                continue
            }

            if row.isPayment {
                // "Alice paid Bob": Alice's net is +, Bob's is −.
                guard let from = active.first(where: { $0.value > 0 }),
                      let to = active.first(where: { $0.value < 0 }),
                      active.count == 2 else {
                    skipped.append("\"\(row.description)\" — payment shape not recognized")
                    continue
                }
                settlements.append(SplitSettlement(
                    id: makeId(),
                    fromUid: mapping[from.key]!,
                    toUid: mapping[to.key]!,
                    amount: row.cost,
                    currency: row.currency,
                    note: "Imported from Splitwise",
                    groupId: groupId,
                    createdBy: importerUid,
                    createdAt: row.date,
                    settlementCurrency: row.currency,
                    fxRateToSettlement: 1
                ))
                continue
            }

            // Expense: payer = most-positive net; shares derived from nets.
            guard let payerEntry = active.max(by: { $0.value < $1.value }), payerEntry.value > 0 else {
                skipped.append("\"\(row.description)\" — couldn't identify who paid")
                continue
            }
            let payerName = payerEntry.key
            var shares: [String: Decimal] = [:]
            var valid = true
            for (name, net) in active {
                let share = name == payerName ? row.cost - net : -net
                if share < 0 { valid = false; break }
                if share > 0 { shares[mapping[name]!] = share }
            }
            let total = shares.values.reduce(Decimal(0), +)
            guard valid, abs(((total - row.cost) as NSDecimalNumber).doubleValue) < 0.02 else {
                skipped.append("\"\(row.description)\" — shares don't reconstruct (multiple payers?)")
                continue
            }

            let participants = Array(Set(shares.keys).union([mapping[payerName]!]))
            expenses.append(SplitExpense(
                id: makeId(),
                description: String(row.description.prefix(120)),
                amount: row.cost,
                currency: row.currency,
                paidBy: mapping[payerName]!,
                participants: participants,
                splitAmounts: shares,
                groupId: groupId,
                createdBy: importerUid,
                createdAt: row.date,
                // Own-currency bucket, rate 1 — an import never invents an
                // exchange rate. Mixed-currency history stays per-currency.
                settlementCurrency: row.currency,
                fxRateToSettlement: 1
            ))
        }

        var names: [String: String] = [:]
        for uid in mappedUids { names[uid] = displayNames[uid] ?? "Friend" }

        return Plan(
            groupName: groupName,
            currency: groupCurrency,
            memberUids: Array(Set(mappedUids)),
            memberNames: names,
            expenses: expenses.sorted { $0.createdAt < $1.createdAt },
            settlements: settlements.sorted { $0.createdAt < $1.createdAt },
            skipped: skipped,
            reconciliation: reconcile(
                csv: csv,
                mapping: mapping,
                expenses: expenses,
                settlements: settlements
            )
        )
    }

    // MARK: Self-check

    /// Replays the built ledger and compares it to the balances Splitwise
    /// declared, so a silently-wrong import is impossible: either the numbers
    /// agree to the cent, or the user is told exactly who is off and by how
    /// much before anything is written.
    ///
    /// Balance convention, matching Splitwise: positive means the group owes
    /// you. A bill credits its payer the full cost and debits each member
    /// their share; a payment credits the person who paid it and debits the
    /// person who received it.
    static func reconcile(
        csv: SplitwiseCSV,
        mapping: [String: String],
        expenses: [SplitExpense],
        settlements: [SplitSettlement]
    ) -> Reconciliation {
        guard !csv.declaredBalances.isEmpty else {
            return Reconciliation(checked: false, discrepancies: [])
        }

        var net: [String: Decimal] = [:]
        for expense in expenses {
            net[expense.paidBy, default: 0] += expense.amount
            for (uid, share) in expense.splitAmounts {
                net[uid, default: 0] -= share
            }
        }
        for settlement in settlements {
            net[settlement.fromUid, default: 0] += settlement.amount
            net[settlement.toUid, default: 0] -= settlement.amount
        }

        // A cent of drift per member is rounding, not a broken import.
        let tolerance = Decimal(string: "0.01") ?? 0
        var discrepancies: [Reconciliation.Discrepancy] = []
        for (memberName, expected) in csv.declaredBalances {
            guard let uid = mapping[memberName] else { continue }
            let actual = net[uid] ?? 0
            var delta = actual - expected
            if delta < 0 { delta.negate() }
            if delta > tolerance {
                discrepancies.append(Reconciliation.Discrepancy(
                    memberName: memberName,
                    expected: expected,
                    actual: actual
                ))
            }
        }
        return Reconciliation(
            checked: true,
            discrepancies: discrepancies.sorted { $0.memberName < $1.memberName }
        )
    }
}

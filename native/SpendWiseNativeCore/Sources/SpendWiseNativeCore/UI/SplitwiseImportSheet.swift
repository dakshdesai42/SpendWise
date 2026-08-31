#if canImport(SwiftUI)
import SwiftUI
import UniformTypeIdentifiers

// MARK: - SplitwiseImportSheet
//
// The switching ceremony, in three beats:
//   1. Pick the CSV (Splitwise: group → settings → Export as spreadsheet).
//   2. Say who's who — every column maps to You or an accepted friend.
//   3. Review the plan (bills, payments, date range, anything skipped)
//      and land years of history in one tap.
public struct SplitwiseImportSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: SplitViewModel
    let userId: String
    var onImported: ((String) -> Void)? = nil

    @State private var showFilePicker = false
    @State private var parsed: SplitwiseCSV?
    @State private var groupName = ""
    @State private var mapping: [String: String] = [:]   // CSV name → uid
    @State private var parseError: String?
    @State private var isImporting = false
    @State private var importedSummary: String?

    public init(viewModel: SplitViewModel, userId: String, onImported: ((String) -> Void)? = nil) {
        self.viewModel = viewModel
        self.userId = userId
        self.onImported = onImported
    }

    private var mappableUids: [(uid: String, name: String)] {
        [(userId, "You")] + viewModel.acceptedFriends.map { ($0.friendUid, $0.displayName) }
    }

    private var allMapped: Bool {
        guard let parsed else { return false }
        return parsed.memberNames.allSatisfy { mapping[$0] != nil }
            && Set(parsed.memberNames.compactMap { mapping[$0] }).count == parsed.memberNames.count
            && mapsSelf
    }

    private var duplicateGroupExists: Bool {
        let name = groupName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return false }
        return viewModel.groups.contains {
            $0.name.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(name) == .orderedSame
        }
    }

    /// One of these people is you. If nobody is mapped to "You", the import
    /// still succeeds but you join your own trip as a silent extra member
    /// with no history — the group reads "5 members" for a four-person trip,
    /// per-person averages divide by the wrong number, and your own balance
    /// is vacuously zero because none of the bills are yours.
    private var mapsSelf: Bool {
        mapping.values.contains(userId)
    }

    public var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    if let importedSummary {
                        successView(importedSummary)
                    } else if let parsed {
                        mappingSection(parsed)
                        previewSection(parsed)
                    } else {
                        pickSection
                    }
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, SpendWiseSpacing.xxl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Import from Splitwise")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(importedSummary == nil ? "Cancel" : "Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if parsed != nil, importedSummary == nil {
                    importDock
                }
            }
            .fileImporter(
                isPresented: $showFilePicker,
                allowedContentTypes: [.commaSeparatedText, .plainText],
                allowsMultipleSelection: false
            ) { result in
                handlePickedFile(result)
            }
        }
    }

    // MARK: Beat 1 — pick

    private var pickSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
            Text("Bring your history with you. In Splitwise, open the group → settings → Export as spreadsheet, then choose that file here.")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("Every bill, payment, and date carries over. Balances will match to the penny — anything that can't be read cleanly is listed, never guessed.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if let parseError {
                Text(parseError)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.accentOrange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                HapticFeedback.light()
                showFilePicker = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "doc.badge.arrow.up")
                        .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                    Text("Choose CSV file")
                        .font(SpendWiseFont.subheadline)
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(SpendWiseColors.buttonBlue)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.spendWiseTappable)
        }
    }

    // MARK: Beat 2 — who's who

    private func mappingSection(_ csv: SplitwiseCSV) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                Text("Group name")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                TextField("Trip name", text: $groupName)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(SpendWiseColors.accentBlue)
                    .padding(.horizontal, SpendWiseSpacing.lg)
                    .padding(.vertical, 12)
                    .background(SpendWiseColors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))

                // An import is a create, never a merge — say so before the
                // user learns it from two identical groups side by side.
                if duplicateGroupExists {
                    Text("You already have a group named \"\(groupName.trimmingCharacters(in: .whitespaces))\". Importing again creates a second copy — it won't merge into the existing one.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.accentOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Text("Who's who")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)

            Text("Match each Splitwise member to a SpendWise account. Missing someone? Add them as a friend first — imported history belongs to real people.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)

            if !csv.memberNames.isEmpty && !mapsSelf {
                Text("One of these is you — set yourself to \"You\", or you'll join your own trip as an extra member and none of the bills will count as yours.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.accentOrange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(spacing: 0) {
                ForEach(Array(csv.memberNames.enumerated()), id: \.element) { index, name in
                    if index > 0 {
                        Divider().overlay(SpendWiseColors.separator)
                    }
                    HStack(spacing: SpendWiseSpacing.md) {
                        Text(name)
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: SpendWiseSpacing.md)
                        Picker("", selection: Binding(
                            get: { mapping[name] ?? "" },
                            set: { mapping[name] = $0.isEmpty ? nil : $0 }
                        )) {
                            Text("Choose…").tag("")
                            ForEach(mappableUids, id: \.uid) { candidate in
                                Text(candidate.name).tag(candidate.uid)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(mapping[name] == nil ? SpendWiseColors.accentOrange : SpendWiseColors.accentBlue)
                    }
                    .padding(.vertical, SpendWiseSpacing.sm)
                }
            }
        }
    }

    // MARK: Beat 3 — the plan

    @ViewBuilder
    private func previewSection(_ csv: SplitwiseCSV) -> some View {
        let plan = currentPlan(csv)
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            Text("What lands")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.sm) {
                    previewLine("Bills", value: "\(plan.expenses.count)")
                    previewLine("Payments", value: "\(plan.settlements.count)")
                    previewLine(
                        "Total spent",
                        value: CurrencyFormatter.format(totalSpent(csv), currencyCode: plan.currency)
                    )
                    if let first = plan.earliestDate, let last = plan.latestDate {
                        previewLine(
                            "History",
                            value: "\(first.formatted(.dateTime.month(.abbreviated).year())) – \(last.formatted(.dateTime.month(.abbreviated).year()))"
                        )
                    }
                    previewLine("Currency", value: plan.currency)
                }
            }

            reconciliationBadge(plan.reconciliation)

            // Day-first-with-warning: ambiguous slashed dates (03/04/2026)
            // imported as day-first. Right for most of the world, but say so
            // HERE — a US-format file lands with months and days swapped,
            // and nobody notices a whole trip shifted until much later.
            if csv.ambiguousDateCount > 0 {
                HStack(alignment: .top, spacing: SpendWiseSpacing.sm) {
                    Image(systemName: "calendar.badge.exclamationmark")
                        .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                        .padding(.top, 2)
                    Text(csv.ambiguousDateCount == 1
                         ? "1 date like 03/04/2026 was read day-first (3 April). If this file uses US month-first dates, its days and months are swapped — check a couple of rows before importing."
                         : "\(csv.ambiguousDateCount) dates like 03/04/2026 were read day-first (3 April). If this file uses US month-first dates, their days and months are swapped — check a couple of rows before importing.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(SpendWiseSpacing.md)
                .background(SpendWiseColors.accentOrange.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                        .strokeBorder(SpendWiseColors.accentOrange.opacity(0.25), lineWidth: 0.7)
                )
            }

            if !csv.declaredBalances.isEmpty {
                balancesPreview(csv, currency: plan.currency)
            }

            if !plan.skipped.isEmpty {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                    Text("Couldn't import (\(plan.skipped.count))")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.accentOrange)
                    ForEach(plan.skipped.prefix(6), id: \.self) { reason in
                        Text("• \(reason)")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if plan.skipped.count > 6 {
                        Text("…and \(plan.skipped.count - 6) more")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                }
            }
        }
    }

    /// The whole point of the review step. Splitwise printed the closing
    /// balances in the file; this says out loud whether we reproduced them.
    /// Green is a claim we can defend — the arithmetic was actually checked,
    /// not asserted.
    @ViewBuilder
    private func reconciliationBadge(_ result: SplitwiseImporter.Reconciliation) -> some View {
        if result.matches {
            HStack(alignment: .firstTextBaseline, spacing: SpendWiseSpacing.sm) {
                Image(systemName: "checkmark.seal.fill")
                    .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentGreen)
                Text("Balances match Splitwise exactly — every person's total lands on the same number.")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if !result.checked {
            Text("This export has no closing-balance row, so the totals can't be double-checked against Splitwise. The history still imports.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: SpendWiseSpacing.sm) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                    Text("These totals don't match Splitwise. Importing anyway would start you off with the wrong balances.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.accentOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(result.discrepancies, id: \.memberName) { item in
                    Text("• \(item.memberName): Splitwise says \(formatted(item.expected)), this import gives \(formatted(item.actual))")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func formatted(_ value: Decimal) -> String {
        CurrencyFormatter.format(value, currencyCode: parsed?.rows.first?.currency ?? "USD")
    }

    private func totalSpent(_ csv: SplitwiseCSV) -> Decimal {
        var total: Decimal = 0
        for row in csv.rows where !row.isPayment {
            total += row.cost
        }
        return total
    }

    /// Where everyone lands, read from the file's own closing row — the
    /// question every member actually has ("so what do I owe?") answered
    /// before a single doc is written.
    private func balancesPreview(_ csv: SplitwiseCSV, currency: String) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("Where everyone lands")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: SpendWiseSpacing.sm) {
                    ForEach(csv.memberNames, id: \.self) { name in
                        balanceRow(
                            name: name,
                            amount: csv.declaredBalances[name] ?? 0,
                            currency: currency
                        )
                    }
                }
            }
        }
    }

    private func balanceRow(name: String, amount: Decimal, currency: String) -> some View {
        let isYou = mapping[name] == userId
        let magnitude = abs(NSDecimalNumber(decimal: amount).doubleValue)
        let label: String
        let tint: Color
        if magnitude < 0.01 {
            label = "settled"
            tint = SpendWiseColors.textTertiary
        } else if amount > 0 {
            label = "gets back \(CurrencyFormatter.format(amount, currencyCode: currency))"
            tint = SpendWiseColors.accentGreen
        } else {
            label = "owes \(CurrencyFormatter.format(-amount, currencyCode: currency))"
            tint = SpendWiseColors.accentOrange
        }

        return HStack(alignment: .firstTextBaseline, spacing: SpendWiseSpacing.sm) {
            Text(isYou ? "\(name) (you)" : name)
                .font(SpendWiseFont.caption.weight(isYou ? .semibold : .regular))
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)
            DottedLeader()
            Text(label)
                .font(SpendWiseFont.moneyCaption)
                .foregroundStyle(tint)
                .lineLimit(1)
        }
    }

    private func previewLine(_ label: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: SpendWiseSpacing.sm) {
            Text(label)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
            DottedLeader()
            Text(value)
                .font(SpendWiseFont.moneyCaption)
                .foregroundStyle(SpendWiseColors.textPrimary)
        }
    }

    private func successView(_ summary: String) -> some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            Image(systemName: "checkmark.seal.fill")
                .font(SpendWiseFont.scaled(size: 40, weight: .semibold))
                .foregroundStyle(SpendWiseColors.accentGreen)
                .shadow(color: SpendWiseColors.accentGreen.opacity(0.35), radius: 10)
            Text("Welcome home")
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)
            Text(summary)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, SpendWiseSpacing.xxxl)
    }

    // MARK: Dock

    private var importDock: some View {
        VStack(spacing: 0) {
            Button {
                runImport()
            } label: {
                HStack(spacing: 8) {
                    if isImporting {
                        ProgressView().tint(.white).controlSize(.small)
                    } else {
                        Image(systemName: "square.and.arrow.down")
                            .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                    }
                    Text(isImporting ? "Importing…" : "Import everything")
                        .font(SpendWiseFont.subheadline)
                }
                .foregroundStyle(allMapped ? .white : SpendWiseColors.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(allMapped ? SpendWiseColors.buttonBlue : SpendWiseColors.surfaceActive)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(!allMapped || isImporting)
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.vertical, SpendWiseSpacing.md)
        }
        .background(SpendWiseColors.background.opacity(0.97).ignoresSafeArea())
    }

    // MARK: Actions

    private func handlePickedFile(_ result: Result<[URL], Error>) {
        parseError = nil
        guard case .success(let urls) = result, let url = urls.first else { return }
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            let csv = try SplitwiseImporter.parse(text)
            parsed = csv
            groupName = url.deletingPathExtension().lastPathComponent
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
            // Best-effort auto-map by matching names to friends.
            for name in csv.memberNames {
                if let match = mappableUids.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                    mapping[name] = match.uid
                }
            }
            HapticFeedback.success()
        } catch let error as SplitwiseImportError {
            parseError = error.errorDescription
        } catch {
            parseError = "Couldn't read that file. Make sure it's the CSV Splitwise exported."
        }
    }

    private func currentPlan(_ csv: SplitwiseCSV) -> SplitwiseImporter.Plan {
        var displayNames: [String: String] = [userId: "You"]
        for friend in viewModel.acceptedFriends { displayNames[friend.friendUid] = friend.displayName }
        return SplitwiseImporter.buildPlan(
            csv: csv,
            groupName: groupName.isEmpty ? "Imported group" : groupName,
            mapping: mapping,
            displayNames: displayNames,
            importerUid: userId,
            groupId: plannedGroupId
        )
    }

    /// Stable for the sheet's lifetime so preview and import agree.
    @State private var plannedGroupId = UUID().uuidString

    private func runImport() {
        guard let parsed, allMapped, !isImporting else { return }
        isImporting = true
        HapticFeedback.medium()
        let plan = currentPlan(parsed)
        Task {
            let ok = await viewModel.importSplitwise(plan: plan, userId: userId)
            isImporting = false
            if ok {
                HapticFeedback.success()
                importedSummary = "\(plan.groupName) is here — \(plan.expenses.count) bills and \(plan.settlements.count) payments, back to \(plan.earliestDate?.formatted(.dateTime.month(.wide).year()) ?? "the beginning")."
                onImported?(plan.groupName)
            }
        }
    }
}
#endif

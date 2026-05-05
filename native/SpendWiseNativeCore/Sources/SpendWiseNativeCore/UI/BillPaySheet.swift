#if canImport(SwiftUI)
import SwiftUI

/// A compact confirmation sheet shown when marking a recurring bill as paid.
/// Pre-fills with the rule's default amount but lets the user adjust it for
/// this specific occurrence (e.g. rent that varies by $1–2 each month).
public struct BillPaySheet: View {
    @Environment(\.dismiss) private var dismiss

    private let bill: UpcomingBill
    private let currencyCode: String
    private let onConfirm: (Decimal?) async -> Void

    @State private var amountText: String
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MMM d, yyyy"
        return f
    }()

    public init(
        bill: UpcomingBill,
        currencyCode: String = "USD",
        onConfirm: @escaping (Decimal?) async -> Void
    ) {
        self.bill = bill
        self.currencyCode = currencyCode
        self.onConfirm = onConfirm
        self._amountText = State(initialValue: "\(bill.amount)")
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: SpendWiseSpacing.xxl) {
                headerSection
                amountSection
                if let error = errorMessage {
                    errorView(error)
                }
                confirmButton
                Spacer()
            }
            .padding(SpendWiseSpacing.xl)
            .background(SpendWiseColors.background.ignoresSafeArea())
            .navigationTitle("Mark as Paid")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            #if os(iOS)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
            #endif
        }
        #if os(iOS)
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
        #endif
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            CategoryIconView(category: bill.category, size: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(bill.cleanedMerchantName)
                    .font(SpendWiseFont.headline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text("Due \(Self.dateFormatter.string(from: bill.dueDate))")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer()
        }
    }

    // MARK: - Amount

    private var amountSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("AMOUNT")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .tracking(1)
                Spacer()
                Text(currencyCode)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            TextField("0.00", text: $amountText)
                .font(SpendWiseFont.sectionAmount)
                .foregroundStyle(SpendWiseColors.accentGreen)
                #if os(iOS)
                .keyboardType(.decimalPad)
                #endif
                .accessibilityLabel("Payment amount")
                .tint(SpendWiseColors.accentGreen)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(SpendWiseColors.surface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                        .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                )

            if parsedAmount != bill.amount, let parsed = parsedAmount {
                let diff = parsed - bill.amount
                let sign = diff > 0 ? "+" : ""
                Text("\(sign)\(CurrencyFormatter.format(diff, currencyCode: currencyCode)) vs. default")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(diff > 0 ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen)
                    .transition(.opacity)
            }
        }
        .animation(SpendWiseAnimation.quick, value: parsedAmount)
    }

    // MARK: - Error

    private func errorView(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundStyle(SpendWiseColors.accentRed)
            Text(message)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.accentRed)
        }
        .padding(SpendWiseSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SpendWiseColors.accentRed.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
    }

    // MARK: - Confirm

    private var confirmButton: some View {
        Button {
            Task { await confirm() }
        } label: {
            HStack(spacing: 8) {
                if isSubmitting {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.small)
                }
                Text("Confirm Payment")
                    .font(SpendWiseFont.subheadline)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(SpendWiseColors.accentGreen)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isSubmitting)
    }

    // MARK: - Logic

    private var parsedAmount: Decimal? {
        let cleaned = amountText
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return Decimal(string: cleaned)
    }

    private func confirm() async {
        errorMessage = nil

        guard let amount = parsedAmount, amount > 0 else {
            errorMessage = "Enter a valid amount."
            return
        }

        isSubmitting = true
        defer { isSubmitting = false }

        // Pass nil if amount unchanged — service uses bill's default.
        let customAmount: Decimal? = amount == bill.amount ? nil : amount
        await onConfirm(customAmount)
        HapticFeedback.success()
        dismiss()
    }
}
#endif

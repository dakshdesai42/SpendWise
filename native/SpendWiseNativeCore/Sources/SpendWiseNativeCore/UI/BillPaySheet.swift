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

    @State private var engine: AmountKeypadEngine
    @State private var showKeypad = true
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
        self._engine = State(initialValue: AmountKeypadEngine(amount: bill.amount))
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: SpendWiseSpacing.xl) {
                headerSection
                amountSection
                if let error = errorMessage {
                    errorView(error)
                }
                Spacer()
            }
            .padding(SpendWiseSpacing.xl)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                MoneySheetDock(
                    accent: SpendWiseColors.accentGreen,
                    keypadVisible: showKeypad,
                    onKey: { key in
                        HapticFeedback.light()
                        if engine.handle(key) {
                            withAnimation(SpendWiseAnimation.standard) { showKeypad = false }
                        }
                    }
                ) {
                    confirmButton
                }
            }
            .spendWiseScreenBackground()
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
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
        }
        #if os(iOS)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        #endif
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            MerchantLogoView(merchant: bill.cleanedMerchantName, category: bill.category, size: 40)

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
        VStack(spacing: 6) {
            KeypadHeroAmount(
                engine: engine,
                currencyCode: currencyCode,
                accent: SpendWiseColors.accentGreen,
                keypadVisible: showKeypad
            ) {
                withAnimation(SpendWiseAnimation.standard) { showKeypad.toggle() }
            }

            if parsedAmount != bill.amount, let parsed = parsedAmount {
                let diff = parsed - bill.amount
                let sign = diff > 0 ? "+" : ""
                Text("\(sign)\(CurrencyFormatter.format(diff, currencyCode: currencyCode)) vs. default")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(diff > 0 ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen)
                    .transition(.opacity.combined(with: .move(edge: .top)))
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
        PrimaryButton("Confirm Payment", isLoading: isSubmitting) {
            Task { await confirm() }
        }
    }

    // MARK: - Logic

    private var parsedAmount: Decimal? {
        engine.amount
    }

    private func confirm() async {
        errorMessage = nil
        engine.collapse()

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

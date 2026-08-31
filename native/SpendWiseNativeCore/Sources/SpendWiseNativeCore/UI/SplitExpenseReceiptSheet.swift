#if canImport(SwiftUI)
import SwiftUI

// MARK: - SplitExpenseReceiptSheet
//
// The bill, held in your hand. Feed rows are Splitwise-lean; tapping one
// opens this page — the full thermal receipt: itemized per-person lines
// with dotted leaders, the payer, the TOTAL rule, and how it lands on you.
// Creators get Edit / Delete in the pinned dock.
struct SplitExpenseReceiptSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showDeleteConfirmation = false

    let moment: SplitExpenseMomentPresentation
    var context: String? = nil
    var canEdit: Bool = false
    var onEdit: () -> Void = {}
    var onDelete: () -> Void = {}

    var body: some View {
        // Pushed as the expense's own page — back returns to the feed.
        Group {
            ScrollView(.vertical, showsIndicators: false) {
                receiptPaper
                    .padding(.horizontal, SpendWiseSpacing.xl)
                    .padding(.top, SpendWiseSpacing.lg)
                    .padding(.bottom, SpendWiseSpacing.xxl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Receipt")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if canEdit {
                    actionDock
                }
            }
        }
    }

    // MARK: - The paper

    private var receiptPaper: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            // Header: the place, the stamp.
            HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
                MerchantLogoView(merchant: title, category: "other", size: 42)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(SpendWiseFont.title2)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(2)
                    Text("\(moment.paidByName) paid · \(moment.date.formatted(date: .abbreviated, time: .omitted))")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }

                Spacer(minLength: 0)

                Text("BILL")
                    .font(SpendWiseFont.scaled(size: 11, weight: .heavy, design: .rounded))
                    .tracking(1.35)
                    .foregroundStyle(SpendWiseColors.accentBlue)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(SpendWiseColors.accentBlue.opacity(0.42), lineWidth: 1)
                    )
                    .rotationEffect(.degrees(3))
                    .accessibilityHidden(true)
            }

            dashedRule

            // Every share, itemized — the page has room the feed didn't.
            VStack(spacing: SpendWiseSpacing.sm) {
                ForEach(moment.shareLines) { line in
                    HStack(spacing: 6) {
                        Text(line.isYou ? "You" : line.name)
                            .font(line.isYou
                                  ? SpendWiseFont.callout.weight(.semibold)
                                  : SpendWiseFont.callout)
                            .foregroundStyle(line.isYou ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
                            .lineLimit(1)

                        if line.isPayer {
                            Text("paid")
                                .font(SpendWiseFont.scaled(size: 10, weight: .bold))
                                .foregroundStyle(SpendWiseColors.accentGreen)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(SpendWiseColors.accentGreen.opacity(0.12))
                                .clipShape(Capsule())
                        }

                        DottedLeader()

                        Text(CurrencyFormatter.format(line.amount, currencyCode: moment.currencyCode))
                            .font(SpendWiseFont.moneyCallout.monospacedDigit())
                            .foregroundStyle(line.isYou ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                }
            }
            .padding(.vertical, SpendWiseSpacing.xs)

            dashedRule

            // TOTAL — the bill's bottom line.
            HStack(alignment: .firstTextBaseline) {
                Text("TOTAL")
                    .font(SpendWiseFont.scaled(size: 11, weight: .bold))
                    .tracking(1.4)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Spacer(minLength: SpendWiseSpacing.md)
                Text(CurrencyFormatter.format(moment.amount, currencyCode: moment.currencyCode))
                    .font(SpendWiseFont.sectionAmount)
                    .foregroundStyle(SpendWiseColors.textPrimary)
            }

            if let detail = moment.detail, !detail.isEmpty {
                Text(detail)
                    .font(SpendWiseFont.caption.weight(.semibold))
                    .foregroundStyle(detailColor)
            }

            if let context, !context.isEmpty {
                Text(context)
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.top, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.xl + 6)
        .background(
            LinearGradient(
                colors: [SpendWiseColors.surfaceHover, SpendWiseColors.surface],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .clipShape(ReceiptEdgeShape(toothWidth: 12, toothHeight: 6))
        .overlay(
            ReceiptEdgeShape(toothWidth: 12, toothHeight: 6)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.6)
        )
        .shadow(color: SpendWiseColors.floatingShadow, radius: 14, y: 7)
        .accessibilityElement(children: .contain)
    }

    private var dashedRule: some View {
        Line()
            .stroke(style: StrokeStyle(lineWidth: 0.8, dash: [3, 3.5]))
            .foregroundStyle(SpendWiseColors.separator)
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    private var actionDock: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Button {
                HapticFeedback.light()
                // Destroying a shared bill is permanent and touches everyone's
                // balance — one bare tap next to "Edit Bill" was too cheap.
                showDeleteConfirmation = true
            } label: {
                Text("Delete")
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.accentRed)
                    .padding(.horizontal, SpendWiseSpacing.xl)
                    .padding(.vertical, 14)
                    .background(SpendWiseColors.accentRed.opacity(0.1))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.spendWiseTappable)
            .confirmationDialog(
                "Delete this bill?",
                isPresented: $showDeleteConfirmation,
                titleVisibility: .visible
            ) {
                Button("Delete bill", role: .destructive) {
                    dismiss()
                    onDelete()
                }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("It disappears from everyone's ledger and balances recalculate. This can't be undone.")
            }

            Button {
                HapticFeedback.light()
                dismiss()
                onEdit()
            } label: {
                Text("Edit Bill")
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(SpendWiseColors.buttonBlue)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.spendWiseTappable)
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.vertical, SpendWiseSpacing.md)
        .background(
            SpendWiseColors.background.opacity(0.97).ignoresSafeArea()
        )
    }

    private var title: String {
        moment.title.isEmpty ? "Shared bill" : moment.title
    }

    private var detailColor: Color {
        switch moment.detailTone {
        case .neutral: return SpendWiseColors.textTertiary
        case .positive: return SpendWiseColors.accentGreen
        case .warning: return SpendWiseColors.accentOrange
        }
    }
}
#endif

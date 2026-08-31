#if canImport(SwiftUI)
import SwiftUI

struct BalanceExplanationPresentation: Identifiable {
    let id = UUID()
    let friendName: String
    let question: String
    let subtitle: String
    let total: Decimal
    let currencyCode: String
    let lines: [SplitViewModel.BalanceExplanationLine]
    /// Overrides the default pairwise footer note. Simplified groups explain
    /// a NET position, where "+/- toward [friend]" would be the wrong story.
    var note: String? = nil
}

struct BalanceExplanationSheet: View {
    @Environment(\.dismiss) private var dismiss

    let presentation: BalanceExplanationPresentation

    private var isPositive: Bool { presentation.total > 0 }
    private var totalTint: Color {
        isPositive ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    SheetHero(
                        icon: "text.magnifyingglass",
                        tint: totalTint,
                        title: "Explain Balance",
                        subtitle: presentation.question
                    )

                    totalCard

                    VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                        SectionHeader("What created this balance", trailing: .count(presentation.lines.count))

                        if presentation.lines.isEmpty {
                            EmptyStateView(
                                icon: "tray",
                                iconTint: SpendWiseColors.textTertiary,
                                title: "No line items found",
                                message: "This balance may come from legacy data or a currency that was not stamped on older split records."
                            )
                        } else {
                            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.md) {
                                VStack(spacing: 0) {
                                    ForEach(Array(presentation.lines.enumerated()), id: \.element.id) { index, line in
                                        if index > 0 {
                                            Divider().overlay(SpendWiseColors.separator)
                                                .background(SpendWiseColors.separator)
                                                .padding(.leading, 44)
                                        }
                                        explanationRow(line)
                                    }
                                }
                            }
                        }
                    }

                    noteCard
                }
                .padding(SpendWiseSpacing.xl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("Explain Balance")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
            }
        }
    }

    private var totalCard: some View {
        GlassCard(cornerRadius: SpendWiseRadius.xl, padding: SpendWiseSpacing.lg, elevation: .raised) {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
                    SpendWiseIconContainer(size: 48, accent: totalTint, style: .category) {
                        Image(systemName: isPositive ? "arrow.down.left.circle.fill" : "arrow.up.right.circle.fill")
                            .font(SpendWiseFont.scaled(size: 18, weight: .bold))
                            .foregroundStyle(totalTint)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(presentation.subtitle)
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .textCase(.uppercase)
                            .tracking(0.8)

                        Text(CurrencyFormatter.format(abs(presentation.total), currencyCode: presentation.currencyCode))
                            .font(SpendWiseFont.heroAmountCompact)
                            .foregroundStyle(totalTint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .contentTransition(.numericText())
                    }

                    Spacer(minLength: 0)
                }

                signedEquation
            }
        }
    }

    private var signedEquation: some View {
        let positiveTotal = presentation.lines.filter { $0.amount > 0 }.reduce(Decimal(0)) { $0 + $1.amount }
        let negativeTotal = presentation.lines.filter { $0.amount < 0 }.reduce(Decimal(0)) { $0 + abs($1.amount) }

        return HStack(spacing: SpendWiseSpacing.sm) {
            equationChip(
                label: "Toward you",
                value: positiveTotal,
                tint: SpendWiseColors.accentGreen
            )
            equationChip(
                label: "Toward them",
                value: negativeTotal,
                tint: SpendWiseColors.accentOrange
            )
        }
    }

    private func equationChip(label: String, value: Decimal, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .textCase(.uppercase)
                .tracking(0.6)
            Text(CurrencyFormatter.format(value, currencyCode: presentation.currencyCode))
                .font(SpendWiseFont.amount)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SpendWiseSpacing.md)
        .padding(.vertical, SpendWiseSpacing.sm)
        .background(tint.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 0.7)
        )
    }

    private func explanationRow(_ line: SplitViewModel.BalanceExplanationLine) -> some View {
        let positive = line.amount > 0
        let tint = positive ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange

        return HStack(alignment: .center, spacing: SpendWiseSpacing.md) {
            // Each line wears what it actually was: a known brand shows its
            // logo, everything else shows its inferred category icon. A rent
            // line with a fork-and-knife made the math feel less trustworthy.
            if line.kind == .expense {
                MerchantLogoView(
                    merchant: line.title,
                    category: SplitCategoryInference.categoryKey(for: line.title),
                    size: 34
                )
            } else {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.12))
                    // A settlement wears a receipt; a simplified group's
                    // net edge wears its people — it is a room, not a doc.
                    Image(systemName: line.kind == .netEdge ? "person.3.fill" : "receipt.fill")
                        .font(SpendWiseFont.scaled(size: line.kind == .netEdge ? 13 : 15, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(tint.opacity(0.24), lineWidth: 0.7))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(line.title)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text("\(line.context) · \(line.date.formatted(date: .abbreviated, time: .omitted))")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Text("\(positive ? "+" : "-")\(CurrencyFormatter.format(abs(line.amount), currencyCode: presentation.currencyCode))")
                .font(SpendWiseFont.amount)
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private var noteCard: some View {
        HStack(alignment: .top, spacing: SpendWiseSpacing.sm) {
            Image(systemName: "info.circle.fill")
                .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                .foregroundStyle(SpendWiseColors.accentBlue)
                .padding(.top, 2)
            Text(presentation.note
                 ?? "+ moves the relationship toward \(presentation.friendName) owing you. - moves it toward you owing \(presentation.friendName).")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(SpendWiseSpacing.md)
        .background(SpendWiseColors.surfaceHover)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
        )
    }
}
#endif

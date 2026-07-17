#if canImport(SwiftUI)
import Foundation
import SwiftUI

enum SplitExpenseMomentTone: Equatable {
    case neutral
    case positive
    case warning
}

struct SplitExpenseMomentPresentation: Identifiable, Equatable {
    struct ShareLine: Equatable, Identifiable {
        let id: String
        let name: String
        let amount: Decimal
        let isPayer: Bool
        let isYou: Bool
    }

    let id = UUID()
    let title: String
    let paidByName: String
    let amount: Decimal
    let currencyCode: String
    let participantCount: Int
    let date: Date
    var context: String?
    var detail: String? = nil
    var detailTone: SplitExpenseMomentTone = .neutral
    /// Itemized per-person shares — rendered on the receipt page.
    var shareLines: [ShareLine] = []
    /// The lean feed row's right column: "you owe" / "you get back" + amount.
    var statusLabel: String = ""
    var statusAmount: Decimal? = nil
}

struct SplitExpenseMomentOverlay: View {
    let moment: SplitExpenseMomentPresentation

    var body: some View {
        ZStack {
            Color.black.opacity(0.26)
                .ignoresSafeArea()
                .transition(.opacity)

            SplitExpenseMomentCard(moment: moment, animated: true)
                .padding(.horizontal, SpendWiseSpacing.xl)
                .transition(.scale(scale: 0.88).combined(with: .opacity))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// How the moment card renders.
/// - `ticket`: the celebratory receipt (stamp, perforations, glow) shown as a
///   confirmation overlay right after adding an expense.
/// - `feed`: a compact chat bubble for the activity feed — one card per
///   expense, read dozens at a time, so decoration yields to scannability.
enum SplitExpenseMomentStyle {
    case ticket
    case feed
}

/// The "expense added" counterpart to `SettlementReceiptCard`: a small,
/// celebratory split ticket that confirms the expense is now in the group.
struct SplitExpenseMomentCard: View {
    let moment: SplitExpenseMomentPresentation
    var animated: Bool = false
    var style: SplitExpenseMomentStyle = .ticket

    @AppStorage(MerchantLogoView.preferenceKey) private var showLogos = true

    @State private var isPresented = false
    @State private var accentSweep = false
    @State private var ticketScale: CGFloat = 0.9

    var body: some View {
        switch style {
        case .ticket: ticketBody
        case .feed: feedBody
        }
    }

    // MARK: - Feed bubble — the long restaurant bill
    //
    // Thermal paper, itemized lines with dotted leaders, a TOTAL rule, and
    // a torn scalloped bottom edge. Reads like the bill the table actually
    // passed around — because that's what it is.

    private var feedBody: some View {
        HStack(alignment: .center, spacing: SpendWiseSpacing.md) {
            if hasBrandLogo {
                MerchantLogoView(merchant: billTitle, category: "other", size: 34)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(billTitle)
                    .font(SpendWiseFont.callout.weight(.semibold))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text("\(moment.paidByName) paid \(CurrencyFormatter.format(moment.amount, currencyCode: moment.currencyCode)) · \(SplitActivityRow.relativeDate(moment.date))")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Spacer(minLength: SpendWiseSpacing.md)

            MoneyStatusColumn(
                label: moment.statusLabel.isEmpty ? "split \(moment.participantCount) ways" : moment.statusLabel,
                amount: moment.statusAmount,
                currencyCode: moment.currencyCode,
                tint: detailColor
            )
        }
        .padding(.horizontal, SpendWiseSpacing.lg)
        .padding(.top, SpendWiseSpacing.md)
        .padding(.bottom, SpendWiseSpacing.md + 5)
        .frame(maxWidth: 320, alignment: .leading)
        .background(
            LinearGradient(
                colors: [SpendWiseColors.surfaceHover, SpendWiseColors.surface],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .clipShape(ReceiptEdgeShape(toothWidth: 9, toothHeight: 4))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
        .accessibilityHint("Opens the receipt")
    }

    /// The fine dashed rule a thermal printer leaves between bill sections.
    /// The fine dashed rule a thermal printer leaves between bill sections.
    private var perforation: some View {
        Line()
            .stroke(style: StrokeStyle(lineWidth: 0.8, dash: [3, 3.5]))
            .foregroundStyle(SpendWiseColors.separator)
            .frame(height: 1)
            .padding(.vertical, 1)
            .accessibilityHidden(true)
    }

    /// Only show the logo chip when a real brand resolves — the generic
    /// "other" fallback renders an ellipsis circle that reads as a button.
    private var hasBrandLogo: Bool {
        showLogos && MerchantIdentityResolver.identity(
            forMerchant: billTitle, category: "other"
        )?.logoURL != nil
    }

    private var accessibilitySummary: String {
        var summary = "\(moment.paidByName) paid \(CurrencyFormatter.format(moment.amount, currencyCode: moment.currencyCode)) for \(billTitle), split \(moment.participantCount) ways."
        if let detail = moment.detail, !detail.isEmpty {
            summary += " \(detail)."
        }
        return summary
    }

    // MARK: - Ticket (confirmation overlay)

    private var ticketBody: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            billHeader
            billDivider
            billTotal
            splitDetails
            billDivider
            billFooter
        }
        .padding(SpendWiseSpacing.lg)
        .frame(maxWidth: 356, alignment: .leading)
        .background(billPaperBackground)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
        .overlay(billBorder)
        .overlay(alignment: .leading) { billEdgeDots.offset(x: -3) }
        .overlay(alignment: .trailing) { billEdgeDots.offset(x: 3) }
        .overlay(alignment: .topTrailing) { billStamp }
        .overlay(alignment: .bottomLeading) { accentGlow }
        .shadow(color: SpendWiseColors.floatingShadow, radius: animated ? 24 : 11, y: animated ? 13 : 5)
        .scaleEffect(animated ? ticketScale : 1)
        .opacity(animated ? (isPresented ? 1 : 0) : 1)
        .rotationEffect(.degrees(animated ? (isPresented ? 0 : 1.25) : 0))
        .onAppear {
            guard animated else { return }
            withAnimation(SpendWiseAnimation.spring) {
                isPresented = true
                ticketScale = 1
            }
            withAnimation(.easeInOut(duration: 1.05).repeatCount(2, autoreverses: true)) {
                accentSweep = true
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(headerLabel). \(moment.paidByName) paid \(CurrencyFormatter.format(moment.amount, currencyCode: moment.currencyCode)) for \(moment.title).")
    }

    private var billHeader: some View {
        HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
            VStack(alignment: .leading, spacing: 5) {
                Text(headerLabel)
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .textCase(.uppercase)
                    .tracking(1.1)

                Text(billTitle)
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            MerchantLogoView(
                merchant: billTitle,
                category: "other",
                size: 38
            )
        }
        .padding(.trailing, 54)
    }

    private var billTotal: some View {
        HStack(alignment: .lastTextBaseline) {
            Text("Total")
                .font(SpendWiseFont.caption.weight(.semibold))
                .foregroundStyle(SpendWiseColors.textSecondary)
                .textCase(.uppercase)
                .tracking(0.8)

            Spacer(minLength: 0)

            Text(CurrencyFormatter.format(moment.amount, currencyCode: moment.currencyCode))
                .font(SpendWiseFont.sectionAmount)
                .foregroundStyle(SpendWiseColors.accentBlue)
                .contentTransition(.numericText())
        }
        .padding(.vertical, 2)
    }

    private var splitDetails: some View {
        VStack(spacing: SpendWiseSpacing.sm) {
            billDetailRow(label: "Paid by", value: moment.paidByName, tint: SpendWiseColors.textPrimary)
            billDetailRow(label: "Split", value: "\(moment.participantCount)-way bill", tint: SpendWiseColors.accentCyan)

            if let detail = moment.detail, !detail.isEmpty {
                billDetailRow(label: "Your side", value: detail, tint: detailColor)
            }

            billDetailRow(
                label: "Ledger",
                value: moment.context ?? "Saved to Split",
                tint: SpendWiseColors.textSecondary
            )
        }
        .padding(SpendWiseSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                .fill(SpendWiseColors.surfaceActive)
        )
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                .strokeBorder(SpendWiseColors.accentBlue.opacity(0.14), lineWidth: 0.7)
        )
    }

    private func billDetailRow(label: String, value: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: SpendWiseSpacing.md) {
            Text(label)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .frame(width: 64, alignment: .leading)

            Spacer(minLength: 0)

            Text(value)
                .font(SpendWiseFont.caption.weight(.semibold))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.78)
                .multilineTextAlignment(.trailing)
        }
    }

    private var billDivider: some View {
        HStack(spacing: 5) {
            ForEach(0..<28, id: \.self) { index in
                Capsule()
                    .fill(index.isMultiple(of: 2) ? SpendWiseColors.accentBlue.opacity(0.22) : SpendWiseColors.separator)
                    .frame(width: 4, height: 2.5)
                    .opacity(animated && accentSweep && index.isMultiple(of: 3) ? 1 : 0.68)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
    }

    private var billFooter: some View {
        HStack {
            Label("Split details saved", systemImage: "person.2.wave.2.fill")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .lineLimit(1)

            Spacer(minLength: 0)

            Text(SplitActivityRow.relativeDate(moment.date))
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
    }

    private var billPaperBackground: some ShapeStyle {
        AnyShapeStyle(
            LinearGradient(
                colors: [
                    SpendWiseColors.surfaceHover,
                    SpendWiseColors.surface,
                    SpendWiseColors.accentBlue.opacity(0.10),
                    SpendWiseColors.accentCyan.opacity(0.05)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private var billTitle: String {
        moment.title.isEmpty ? "Shared bill" : moment.title
    }

    private var headerLabel: String {
        animated ? "Bill added" : "Split bill"
    }

    private var detailColor: Color {
        switch moment.detailTone {
        case .neutral:
            return SpendWiseColors.textTertiary
        case .positive:
            return SpendWiseColors.accentGreen
        case .warning:
            return SpendWiseColors.accentOrange
        }
    }

    private var billBorder: some View {
        RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: [
                        SpendWiseColors.accentBlue.opacity(0.44),
                        SpendWiseColors.surfaceBorder,
                        SpendWiseColors.accentCyan.opacity(0.26)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 0.8
            )
    }

    private var billStamp: some View {
        Text("BILL")
            .font(SpendWiseFont.scaled(size: 11, weight: .black, design: .rounded))
            .tracking(1.35)
            .foregroundStyle(SpendWiseColors.accentBlue)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(SpendWiseColors.accentBlue.opacity(0.10))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(SpendWiseColors.accentBlue.opacity(0.42), lineWidth: 1)
            )
            .rotationEffect(.degrees(3))
            .padding(.top, 12)
            .padding(.trailing, 12)
            .scaleEffect(animated && accentSweep ? 1.04 : 1)
            .accessibilityHidden(true)
    }

    private var billEdgeDots: some View {
        VStack(spacing: 11) {
            ForEach(0..<8, id: \.self) { _ in
                Circle()
                    .fill(SpendWiseColors.background)
                    .frame(width: 6, height: 6)
                    .overlay(Circle().strokeBorder(SpendWiseColors.surfaceBorder.opacity(0.7), lineWidth: 0.4))
            }
        }
        .padding(.vertical, SpendWiseSpacing.md)
        .allowsHitTesting(false)
    }

    private var accentGlow: some View {
        Circle()
            .fill(SpendWiseColors.accentCyan.opacity(animated && accentSweep ? 0.18 : 0.08))
            .frame(width: 86, height: 86)
            .blur(radius: 20)
            .offset(x: -28, y: 30)
            .allowsHitTesting(false)
    }
}

// MARK: - Receipt paper primitives (shared by bill + receipt feed cards)

/// A card with rounded top corners and a torn, scalloped bottom edge —
/// the silhouette of a bill ripped off the printer roll.
struct ReceiptEdgeShape: InsettableShape {
    var cornerRadius: CGFloat = 14
    var toothWidth: CGFloat = 10
    var toothHeight: CGFloat = 5
    var insetAmount: CGFloat = 0

    func inset(by amount: CGFloat) -> ReceiptEdgeShape {
        var shape = self
        shape.insetAmount += amount
        return shape
    }

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: insetAmount, dy: insetAmount)
        var p = Path()
        let bodyBottom = rect.maxY - toothHeight

        p.move(to: CGPoint(x: rect.minX, y: rect.minY + cornerRadius))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + cornerRadius, y: rect.minY),
            control: CGPoint(x: rect.minX, y: rect.minY)
        )
        p.addLine(to: CGPoint(x: rect.maxX - cornerRadius, y: rect.minY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY + cornerRadius),
            control: CGPoint(x: rect.maxX, y: rect.minY)
        )
        p.addLine(to: CGPoint(x: rect.maxX, y: bodyBottom))

        // Teeth, right to left.
        let teeth = max(4, Int(rect.width / toothWidth))
        let tw = rect.width / CGFloat(teeth)
        var x = rect.maxX
        for _ in 0..<teeth {
            p.addLine(to: CGPoint(x: x - tw / 2, y: rect.maxY))
            p.addLine(to: CGPoint(x: x - tw, y: bodyBottom))
            x -= tw
        }
        p.closeSubpath()
        return p
    }
}

/// A horizontal line for dashed strokes.
struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// The "………" between a bill line's name and its amount.
struct DottedLeader: View {
    var body: some View {
        Line()
            .stroke(style: StrokeStyle(lineWidth: 1, dash: [1, 3]))
            .foregroundStyle(SpendWiseColors.separator)
            .frame(height: 2)
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}
#endif

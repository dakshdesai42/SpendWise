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
    /// The payer's face — identity belongs ON the card, not around it.
    var paidByPhotoURL: String? = nil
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

    // MARK: - Feed bubble — payer first
    //
    // GROUND-UP REBUILD, from tester feedback: "it's not clear who paid
    // who." The old card led with the bill's title and whispered the payer
    // in the smallest type on the card; the money column said "you owe
    // $350" but never to whom. This card answers the two questions a group
    // feed exists to answer, in order:
    //
    //   1. WHO PAID — the payer's face and name ARE the headline, with the
    //      amount beside them: "Daksh paid $1,400".
    //   2. WHAT IT MEANS FOR ME — a footer in the money's direction and
    //      color, WITH the other person's name: "You owe Daksh $350" /
    //      "Dhruvil owes you $350". Absent entirely when none of your
    //      money moved — silence is the signal that you can scroll on.
    //
    // Still thermal paper with the torn edge: the drawer of receipts is the
    // group's identity. The card is self-contained — face, name, amount,
    // impact — so the feed needs no scaffolding around it.

    private var feedBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: SpendWiseSpacing.md) {
                SplitAvatarView(
                    name: moment.paidByName,
                    photoURL: moment.paidByPhotoURL,
                    size: 34
                )

                VStack(alignment: .leading, spacing: 2) {
                    // WHO PAID — one sentence, headline type, amount in ink.
                    (
                        Text("\(moment.paidByName) paid ")
                            .font(SpendWiseFont.callout.weight(.semibold))
                            .foregroundStyle(SpendWiseColors.textPrimary)
                        + Text(CurrencyFormatter.format(moment.amount, currencyCode: moment.currencyCode))
                            .font(SpendWiseFont.moneyCallout)
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    )
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                    HStack(spacing: 5) {
                        if hasBrandLogo {
                            MerchantLogoView(merchant: billTitle, category: "other", size: 14)
                        }
                        Text("\(billTitle) · split \(moment.participantCount) ways")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                }

                Spacer(minLength: SpendWiseSpacing.sm)

                // Splitwise's date leaf: month over day, stacked like a
                // calendar page. Each bill wears its own date, so a long
                // scroll reads as a timeline without any counting back.
                ReceiptDateLeaf(date: moment.date)
            }

            // WHAT IT MEANS FOR ME — named, colored, or absent.
            if let impact = personalImpactLine {
                HStack(spacing: 5) {
                    Image(systemName: sideSymbol)
                        .font(SpendWiseFont.scaled(size: 11, weight: .bold))
                    Text(impact)
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(detailColor)
                .padding(.top, SpendWiseSpacing.sm)
                .padding(.leading, 34 + SpendWiseSpacing.md)   // aligns under the headline
            }
        }
        .padding(.horizontal, SpendWiseSpacing.lg)
        .padding(.top, SpendWiseSpacing.md)
        .padding(.bottom, SpendWiseSpacing.md + 5)
        .frame(maxWidth: 330, alignment: .leading)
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

    /// The viewer's side of the bill, standalone-capitalized ("you owe
    /// Daksh $350" → "You owe Daksh $350"). Neutral tones return nil: if
    /// none of your money moved, the card doesn't manufacture a line.
    private var personalImpactLine: String? {
        guard moment.detailTone != .neutral,
              let detail = moment.detail, !detail.isEmpty else { return nil }
        return detail.prefix(1).uppercased() + detail.dropFirst()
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
    //
    // The moment's artifact, printed properly: store-style centered header,
    // itemized share lines with dotted leaders, a ruled TOTAL, your side of
    // the bill, then barcode + date — on paper torn off the roll.

    private var ticketBody: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            receiptHeader
            ReceiptPerforation()
            shareItemLines
            ReceiptPerforation()
            totalBlock
            ReceiptPerforation()
            receiptFooter
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.top, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.lg + 6)
        .frame(maxWidth: 344)
        .background(receiptPaper)
        .clipShape(ReceiptEdgeShape(cornerRadius: SpendWiseRadius.md, toothWidth: 11, toothHeight: 5))
        .overlay(
            ReceiptEdgeShape(cornerRadius: SpendWiseRadius.md, toothWidth: 11, toothHeight: 5)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.7)
        )
        .overlay(alignment: .topTrailing) { addedStamp }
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
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6).delay(0.22)) {
                accentSweep = true
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilitySummary)
    }

    /// Centered like a printed header: the house mark, the bill's name,
    /// where it was filed.
    private var receiptHeader: some View {
        VStack(spacing: 6) {
            Text("SPENDWISE")
                .font(SpendWiseFont.scaled(size: 10, weight: .black, design: .rounded))
                .tracking(3.4)
                .foregroundStyle(SpendWiseColors.textTertiary)

            if hasBrandLogo {
                MerchantLogoView(merchant: billTitle, category: "other", size: 40)
                    .padding(.top, 2)
            }

            Text(billTitle)
                .font(SpendWiseFont.scaled(size: 18, weight: .semibold, design: .rounded))
                .foregroundStyle(SpendWiseColors.textPrimary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, SpendWiseSpacing.xl)

            Text(moment.context ?? "Saved between friends")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    /// The itemization — what makes it a receipt. Payer first with a PAID
    /// chip, everyone's share on its own dotted-leader line.
    private var shareItemLines: some View {
        VStack(spacing: 8) {
            if visibleShares.isEmpty {
                leaderLine(label: "Paid by", value: moment.paidByName)
                leaderLine(label: "Split", value: "\(moment.participantCount) ways")
            } else {
                ForEach(visibleShares) { line in
                    HStack(alignment: .center, spacing: 6) {
                        Text(line.name)
                            .font(SpendWiseFont.caption.weight(line.isYou ? .semibold : .regular))
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)

                        if line.isPayer {
                            Text("PAID")
                                .font(SpendWiseFont.scaled(size: 8, weight: .black, design: .rounded))
                                .tracking(0.8)
                                .foregroundStyle(SpendWiseColors.accentBlue)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(SpendWiseColors.accentBlue.opacity(0.12)))
                        }

                        DottedLeader()

                        Text(CurrencyFormatter.format(line.amount, currencyCode: moment.currencyCode))
                            .font(SpendWiseFont.moneyCaption)
                            .foregroundStyle(line.isYou ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
                    }
                }
                if hiddenShareCount > 0 {
                    Text("+ \(hiddenShareCount) more")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func leaderLine(label: String, value: String) -> some View {
        HStack(alignment: .center, spacing: 6) {
            Text(label)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
            DottedLeader()
            Text(value)
                .font(SpendWiseFont.caption.weight(.semibold))
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)
        }
    }

    private var visibleShares: [SplitExpenseMomentPresentation.ShareLine] {
        Array(moment.shareLines.prefix(6))
    }

    private var hiddenShareCount: Int {
        max(0, moment.shareLines.count - 6)
    }

    /// TOTAL, then your side of it in the money-direction tone.
    private var totalBlock: some View {
        VStack(spacing: 7) {
            HStack(alignment: .lastTextBaseline) {
                Text("TOTAL")
                    .font(SpendWiseFont.label)
                    .tracking(1.3)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                Spacer(minLength: 0)
                Text(CurrencyFormatter.format(moment.amount, currencyCode: moment.currencyCode))
                    .font(SpendWiseFont.sectionAmount)
                    .foregroundStyle(SpendWiseColors.accentBlue)
                    .contentTransition(.numericText())
            }

            if let detail = moment.detail, !detail.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: sideSymbol)
                        .font(SpendWiseFont.scaled(size: 11, weight: .bold))
                    Text(detail)
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(detailColor)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var sideSymbol: String {
        switch moment.detailTone {
        case .positive: return "arrow.down.left.circle.fill"
        case .warning: return "arrow.up.right.circle.fill"
        case .neutral: return "person.2.fill"
        }
    }

    /// Barcode + timestamp — the little authenticity details real receipts
    /// carry at the bottom.
    private var receiptFooter: some View {
        VStack(spacing: 7) {
            ReceiptBarcode()
            Text("\(moment.date.formatted(date: .abbreviated, time: .shortened))  ·  split \(moment.participantCount) ways")
                .font(SpendWiseFont.scaled(size: 10, weight: .medium))
                .tracking(0.4)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    /// Clean thermal paper — the ink does the talking, not the background.
    private var receiptPaper: some ShapeStyle {
        AnyShapeStyle(
            LinearGradient(
                colors: [SpendWiseColors.surfaceHover, SpendWiseColors.surface],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    private var billTitle: String {
        moment.title.isEmpty ? "Shared bill" : moment.title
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

    /// Rubber-stamped confirmation: double ring, slight tilt, pops in a
    /// beat after the paper lands.
    private var addedStamp: some View {
        Text("ADDED")
            .font(SpendWiseFont.scaled(size: 10, weight: .black, design: .rounded))
            .tracking(1.6)
            .foregroundStyle(SpendWiseColors.accentBlue)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(SpendWiseColors.accentBlue.opacity(0.55), lineWidth: 1.3)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(SpendWiseColors.accentBlue.opacity(0.2), lineWidth: 1)
                    .padding(-3)
            )
            .rotationEffect(.degrees(7))
            .scaleEffect(animated ? (accentSweep ? 1 : 1.5) : 1)
            .opacity(animated ? (accentSweep ? 1 : 0) : 1)
            .padding(.top, 14)
            .padding(.trailing, 16)
            .accessibilityHidden(true)
    }
}

/// A tiny calendar page, borrowed with thanks from Splitwise's feed: the
/// month in small caps over the day number. Quiet enough to sit in the
/// card's corner, strong enough that a month of history scans by leaf
/// alone.
struct ReceiptDateLeaf: View {
    let date: Date

    var body: some View {
        VStack(spacing: 0) {
            Text(date.formatted(.dateTime.month(.abbreviated)).uppercased())
                .font(SpendWiseFont.scaled(size: 9, weight: .bold, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text(date.formatted(.dateTime.day()))
                .font(SpendWiseFont.scaled(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(SpendWiseColors.textSecondary)
                .monospacedDigit()
        }
        .frame(minWidth: 30)
        .accessibilityLabel(date.formatted(date: .abbreviated, time: .omitted))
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

/// The fine dashed rule a thermal printer leaves between receipt sections.
struct ReceiptPerforation: View {
    var body: some View {
        Line()
            .stroke(style: StrokeStyle(lineWidth: 0.8, dash: [3, 3.5]))
            .foregroundStyle(SpendWiseColors.separator)
            .frame(height: 1)
            .padding(.vertical, 2)
            .accessibilityHidden(true)
    }
}

/// A quiet decorative barcode — fixed widths, so it prints identically
/// every time like a real one would.
struct ReceiptBarcode: View {
    private static let widths: [CGFloat] = [
        2, 1, 3, 1, 1, 2, 3, 1, 2, 1, 1, 3, 2, 1,
        2, 3, 1, 1, 2, 1, 3, 2, 1, 1, 3, 1, 2, 1
    ]

    var body: some View {
        HStack(spacing: 1.6) {
            ForEach(Array(Self.widths.enumerated()), id: \.offset) { _, width in
                RoundedRectangle(cornerRadius: 0.5)
                    .fill(SpendWiseColors.textTertiary)
                    .frame(width: width)
            }
        }
        .frame(height: 14)
        .opacity(0.45)
        .accessibilityHidden(true)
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

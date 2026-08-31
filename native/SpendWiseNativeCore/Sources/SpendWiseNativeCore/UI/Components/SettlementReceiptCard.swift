#if canImport(SwiftUI)
import Foundation
import SwiftUI

struct SettlementReceiptPresentation: Identifiable, Equatable {
    let id = UUID()
    let fromName: String
    let toName: String
    var fromPhotoURL: String?
    var toPhotoURL: String?
    let amount: Decimal
    let currencyCode: String
    let date: Date
    var context: String?
    /// Resulting state after this payment ("You're now settled up", "₹200 still
    /// owed"). nil → not shown (e.g. in historical rows where it'd be stale).
    var outcome: String?
    /// True when this payment only partially clears the balance.
    var isPartial: Bool = false
}

struct SettlementReceiptOverlay: View {
    let receipt: SettlementReceiptPresentation

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .transition(.opacity)

            SettlementReceiptCard(
                fromName: receipt.fromName,
                toName: receipt.toName,
                fromPhotoURL: receipt.fromPhotoURL,
                toPhotoURL: receipt.toPhotoURL,
                amount: receipt.amount,
                currencyCode: receipt.currencyCode,
                date: receipt.date,
                context: receipt.context,
                outcome: receipt.outcome,
                isPartial: receipt.isPartial,
                isMine: true,
                animated: true
            )
            .padding(.horizontal, SpendWiseSpacing.xl)
            .transition(.scale(scale: 0.86).combined(with: .opacity))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// How the settlement card renders.
/// - `receipt`: the celebratory stamped receipt, shown once as the instant
///   settlement confirmation overlay.
/// - `feed`: a compact "money moved" bubble for activity history — read in
///   bulk, so ceremony yields to clarity.
enum SettlementReceiptStyle {
    case receipt
    case feed
}

/// A polished receipt for Split payments. Used both as the instant settlement
/// confirmation and as the saved payment artifact in friend/group history.
struct SettlementReceiptCard: View {
    let fromName: String
    let toName: String
    var fromPhotoURL: String?
    var toPhotoURL: String?
    let amount: Decimal
    let currencyCode: String
    let date: Date
    var context: String?
    /// Resulting state after this payment; nil hides the line.
    var outcome: String?
    var isPartial: Bool = false
    var isMine: Bool = false
    var animated: Bool = false
    var style: SettlementReceiptStyle = .receipt

    @State private var isPresented = false
    @State private var stampScale: CGFloat = 0.72
    @State private var sparklePhase = false

    var body: some View {
        switch style {
        case .receipt: receiptBody
        case .feed: feedBody
        }
    }

    // MARK: - Feed bubble (compact)

    /// One payment as a feed bubble: the pair of faces, one sentence, the
    /// amount. A payment is a resolution — it should read as one calm,
    /// settled line, not a full receipt.
    private var feedBody: some View {
        HStack(alignment: .center, spacing: SpendWiseSpacing.md) {
            avatarPair

            VStack(alignment: .leading, spacing: 2) {
                // THE WHOLE SENTENCE, never truncated: "Daksh paid Shreyank
                // $1,333". The old layout gave a huge trailing amount the
                // right half of the card, so the payee — the answer to "paid
                // WHO?" — was the first thing cut ("Daksh paid S…"). Fold
                // the amount into the sentence and let it wrap instead:
                // names outrank typographic ceremony.
                (
                    Text("\(fromName) paid \(toName) ")
                        .font(SpendWiseFont.callout.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    + Text(CurrencyFormatter.format(amount, currencyCode: currencyCode))
                        .font(SpendWiseFont.moneyCallout)
                        .foregroundStyle(accentColor)
                )
                .lineLimit(2)
                .minimumScaleFactor(0.9)

                HStack(spacing: 4) {
                    Image(systemName: isPartial ? "hourglass" : "checkmark.seal.fill")
                        .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                        .foregroundStyle(accentColor)
                    Text(feedStatusText)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .lineLimit(1)
                }
            }

            // Reserved lane for the PAID stamp so a long first line never
            // runs beneath it.
            Spacer(minLength: 44)
        }
        .padding(.horizontal, SpendWiseSpacing.lg)
        .padding(.top, SpendWiseSpacing.md)
        .padding(.bottom, SpendWiseSpacing.md + 6)
        .frame(maxWidth: 320, alignment: .leading)
        .background(feedBackground)
        // Receipt paper: same torn bottom edge as the bill cards, so the
        // whole timeline reads as one drawer of paper.
        .clipShape(ReceiptEdgeShape(toothWidth: 9, toothHeight: 4))
        .overlay(
            ReceiptEdgeShape(toothWidth: 9, toothHeight: 4)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.6)
        )
        // A quiet seal, only once the debt is actually gone.
        .overlay(alignment: .topTrailing) {
            if !isPartial {
                Text("PAID")
                    .font(SpendWiseFont.scaled(size: 8, weight: .black, design: .rounded))
                    .tracking(1.1)
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.55), lineWidth: 1)
                    )
                    .rotationEffect(.degrees(6))
                    .padding(.top, 7)
                    .padding(.trailing, 9)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    /// Payer flowing into payee: overlapped avatars joined by a small
    /// accent arrow badge — the whole story in one glyph.
    private var avatarPair: some View {
        ZStack(alignment: .bottomTrailing) {
            HStack(spacing: -10) {
                SplitAvatarView(name: fromName, photoURL: fromPhotoURL, size: 30)
                SplitAvatarView(name: toName, photoURL: toPhotoURL, size: 30)
                    .overlay(Circle().strokeBorder(SpendWiseColors.surface, lineWidth: 1.5))
            }

            Image(systemName: "arrow.right")
                .font(SpendWiseFont.scaled(size: 8, weight: .black))
                .foregroundStyle(Color.white)
                .frame(width: 15, height: 15)
                .background(Circle().fill(accentColor))
                .overlay(Circle().strokeBorder(SpendWiseColors.surface, lineWidth: 1.5))
                .offset(x: 4, y: 3)
        }
        .accessibilityHidden(true)
    }

    /// "Settled · 10 min ago", "Cleared in Goa · Yesterday",
    /// "Partial payment · Mon".
    private var feedStatusText: String {
        let lead: String
        if let context, !context.isEmpty {
            lead = context
        } else {
            lead = isPartial ? "Partial payment" : "Settled"
        }
        return "\(lead) · \(SplitActivityRow.relativeDate(date))"
    }

    /// A whisper of green along the trailing edge — enough to read
    /// "money resolved" at a glance without shouting.
    private var feedBackground: some ShapeStyle {
        AnyShapeStyle(
            LinearGradient(
                colors: [
                    SpendWiseColors.surface,
                    SpendWiseColors.surface,
                    accentColor.opacity(0.06)
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        )
    }

    // MARK: - Receipt (confirmation overlay)
    //
    // The payment, printed: centered header, the two people joined by an
    // arrow, the amount in lights, the outcome sealed, barcode + timestamp
    // at the bottom of paper torn off the roll.

    private var receiptBody: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            VStack(spacing: 6) {
                Text("SPENDWISE")
                    .font(SpendWiseFont.scaled(size: 10, weight: .black, design: .rounded))
                    .tracking(3.4)
                    .foregroundStyle(SpendWiseColors.textTertiary)

                Text("Payment receipt")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            heroAvatarPair
                .padding(.top, 2)

            VStack(spacing: 4) {
                Text("\(fromName) paid \(toName)")
                    .font(SpendWiseFont.scaled(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)

                if let context, !context.isEmpty {
                    Text(context)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .lineLimit(1)
                }
            }

            Text(CurrencyFormatter.format(amount, currencyCode: currencyCode))
                .font(SpendWiseFont.sectionAmount)
                .foregroundStyle(accentColor)
                .contentTransition(.numericText())

            // The line that makes a receipt trustworthy: does this clear
            // the debt, or is there still a balance?
            if let outcome, !outcome.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: isPartial ? "hourglass" : "checkmark.seal.fill")
                        .font(SpendWiseFont.scaled(size: 11, weight: .bold))
                        .scaleEffect(animated && sparklePhase ? 1.12 : 1)
                    Text(outcome)
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(accentColor)
                .padding(.horizontal, SpendWiseSpacing.md)
                .padding(.vertical, 6)
                .background(Capsule().fill(accentColor.opacity(0.1)))
            }

            ReceiptPerforation()
                .padding(.top, 2)

            VStack(spacing: 7) {
                ReceiptBarcode()
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(SpendWiseFont.scaled(size: 10, weight: .medium))
                    .tracking(0.4)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.top, SpendWiseSpacing.xl)
        .padding(.bottom, SpendWiseSpacing.lg + 6)
        .frame(width: animated ? 300 : 268)
        .background(receiptPaper)
        .clipShape(ReceiptEdgeShape(cornerRadius: SpendWiseRadius.md, toothWidth: 11, toothHeight: 5))
        .overlay(
            ReceiptEdgeShape(cornerRadius: SpendWiseRadius.md, toothWidth: 11, toothHeight: 5)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.7)
        )
        .overlay(alignment: .topTrailing) { paidStamp }
        .shadow(color: SpendWiseColors.floatingShadow, radius: animated ? 22 : 10, y: animated ? 12 : 5)
        .scaleEffect(animated ? (isPresented ? 1 : 0.92) : 1)
        .opacity(animated ? (isPresented ? 1 : 0) : 1)
        .rotationEffect(.degrees(animated ? (isPresented ? 0 : -2.5) : 0))
        .onAppear {
            guard animated else { return }
            withAnimation(SpendWiseAnimation.spring) {
                isPresented = true
            }
            withAnimation(.spring(response: 0.48, dampingFraction: 0.62).delay(0.18)) {
                stampScale = 1
            }
            withAnimation(.easeInOut(duration: 0.95).repeatCount(2, autoreverses: true)) {
                sparklePhase = true
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var accentColor: Color {
        isPartial ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen
    }

    private var accessibilityText: String {
        var parts = ["Payment receipt.", "\(fromName) paid \(toName) \(CurrencyFormatter.format(amount, currencyCode: currencyCode))."]
        if isPartial { parts.append("Partial payment.") }
        if let outcome, !outcome.isEmpty { parts.append(outcome + ".") }
        return parts.joined(separator: " ")
    }

    /// The feed glyph, grown up for the ceremony: bigger faces, the arrow
    /// badge carrying the money's direction.
    private var heroAvatarPair: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: -12) {
                SplitAvatarView(name: fromName, photoURL: fromPhotoURL, size: 44)
                SplitAvatarView(name: toName, photoURL: toPhotoURL, size: 44)
                    .overlay(Circle().strokeBorder(SpendWiseColors.surface, lineWidth: 2))
            }

            Image(systemName: "arrow.right")
                .font(SpendWiseFont.scaled(size: 10, weight: .black))
                .foregroundStyle(Color.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(accentColor))
                .overlay(Circle().strokeBorder(SpendWiseColors.surface, lineWidth: 2))
                .offset(y: 6)
                .scaleEffect(animated && sparklePhase ? 1.1 : 1)
        }
        .accessibilityHidden(true)
    }

    /// Clean thermal paper, matching the expense ticket.
    private var receiptPaper: some ShapeStyle {
        AnyShapeStyle(
            LinearGradient(
                colors: [SpendWiseColors.surfaceHover, SpendWiseColors.surface],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    /// Rubber-stamped verdict: double ring, tilt, pops in after the paper.
    private var paidStamp: some View {
        Text(isPartial ? "PARTIAL" : "PAID")
            .font(SpendWiseFont.scaled(size: 10, weight: .black, design: .rounded))
            .tracking(1.6)
            .foregroundStyle(accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(accentColor.opacity(0.55), lineWidth: 1.3)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(accentColor.opacity(0.2), lineWidth: 1)
                    .padding(-3)
            )
            .rotationEffect(.degrees(-8))
            .scaleEffect(animated ? stampScale : 1)
            .padding(.top, 14)
            .padding(.trailing, 16)
            .accessibilityHidden(true)
    }
}
#endif

#if canImport(SwiftUI)
import SwiftUI

// MARK: - CloseTripSheet
//
// A trip deserves an ending. Three beats:
//   1. The gate — everyone must be settled (per member, per currency).
//   2. The recap — the trip's story as one beautiful, shareable card.
//   3. The close — the group archives, its receipts and memories intact.
struct CloseTripSheet: View {
    @Environment(\.dismiss) private var dismiss

    let viewModel: SplitViewModel
    let group: SplitGroup
    let userId: String
    let currencyCode: String
    var onClosed: () -> Void = {}

    @State private var isClosing = false
    @State private var renderedRecap: Image?

    private var summary: GroupSummary {
        GroupSummaryCalculator.summarize(
            group: group, expenses: viewModel.expenses, fallbackCurrency: currencyCode
        )
    }

    /// Settled = nobody's paid-vs-share net exceeds a rounding penny.
    private var unsettled: [GroupMemberContribution] {
        summary.perMember.filter { abs(NSDecimalNumber(decimal: $0.paid - $0.share).doubleValue) >= 0.01 }
    }

    private var closeLabel: String {
        group.kind == .trip ? "Close Trip" : "Close Group"
    }

    var body: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    if unsettled.isEmpty {
                        recapCard
                        shareRow
                        Text("Closing archives \(group.name) from your active groups. Every bill, receipt, and photo stays — you can browse it anytime, and reopen it if the story continues.")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        settlementGate
                    }
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, SpendWiseSpacing.xxl)
            }
            .spendWiseScreenBackground()
            .navigationTitle(closeLabel)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                dock
            }
            .task {
                // Let the sheet's slide-in finish before the (main-thread)
                // ImageRenderer pass — otherwise the open animation hitches.
                try? await Task.sleep(nanoseconds: 450_000_000)
                renderRecapImage()
            }
        }
    }

    // MARK: - Gate

    private var settlementGate: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack(spacing: SpendWiseSpacing.sm) {
                Image(systemName: "hourglass")
                    .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentOrange)
                Text("Not everyone is settled yet")
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
            }

            Text("A trip closes clean — settle these balances first, then come back for the ending.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 0) {
                ForEach(Array(unsettled.enumerated()), id: \.element.memberUid) { index, contribution in
                    if index > 0 {
                        Divider().overlay(SpendWiseColors.separator)
                    }
                    let net = contribution.paid - contribution.share
                    HStack(spacing: SpendWiseSpacing.md) {
                        SplitAvatarView(
                            name: viewModel.displayName(for: contribution.memberUid, currentUserId: userId),
                            photoURL: viewModel.photoURL(for: contribution.memberUid),
                            size: 28
                        )
                        Text(contribution.memberUid == userId
                             ? "You"
                             : viewModel.displayName(for: contribution.memberUid, currentUserId: userId))
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)
                        Spacer(minLength: SpendWiseSpacing.md)
                        MoneyStatusColumn(
                            label: net > 0 ? "gets back" : "owes",
                            amount: abs(net),
                            currencyCode: summary.currencyCode,
                            tint: net > 0 ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange
                        )
                    }
                    .padding(.vertical, SpendWiseSpacing.sm)
                }
            }
        }
    }

    // MARK: - Recap card (the shareable ending)

    private var recapCard: some View {
        TripRecapCard(
            group: group,
            summary: summary,
            billCount: viewModel.groupExpenses(group).count,
            settlementCount: viewModel.groupSettlements(group).count,
            memberName: { uid in
                uid == userId ? "You" : viewModel.displayName(for: uid, currentUserId: userId)
            },
            photoURL: { viewModel.photoURL(for: $0) }
        )
    }

    @ViewBuilder
    private var shareRow: some View {
        if let renderedRecap {
            ShareLink(
                item: renderedRecap,
                preview: SharePreview("\(group.name) recap", image: renderedRecap)
            ) {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up")
                        .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                    Text("Share the recap")
                        .font(SpendWiseFont.callout)
                }
                .foregroundStyle(SpendWiseColors.accentBlue)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(SpendWiseColors.blueSelectedSurface)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    @MainActor
    private func renderRecapImage() {
        let renderer = ImageRenderer(
            content: recapCard
                .frame(width: 420)
                .padding(SpendWiseSpacing.xl)
                .background(SpendWiseColors.background)
                .environment(\.colorScheme, .dark)
        )
        renderer.scale = 3
        #if canImport(UIKit)
        if let uiImage = renderer.uiImage {
            withAnimation(SpendWiseAnimation.standard) {
                renderedRecap = Image(uiImage: uiImage)
            }
        }
        #endif
    }

    // MARK: - Dock

    private var dock: some View {
        VStack(spacing: 0) {
            Button {
                guard !isClosing, unsettled.isEmpty else { return }
                isClosing = true
                HapticFeedback.medium()
                Task {
                    let closed = await viewModel.closeGroup(userId: userId, groupId: group.id)
                    isClosing = false
                    if closed {
                        HapticFeedback.success()
                        dismiss()
                        onClosed()
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if isClosing {
                        ProgressView().tint(.white).controlSize(.small)
                    } else {
                        Image(systemName: "flag.checkered")
                            .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                    }
                    Text(closeLabel)
                        .font(SpendWiseFont.subheadline)
                }
                .foregroundStyle(unsettled.isEmpty ? .white : SpendWiseColors.textTertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(unsettled.isEmpty ? SpendWiseColors.buttonBlue : SpendWiseColors.surfaceActive)
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(!unsettled.isEmpty || isClosing)
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.vertical, SpendWiseSpacing.md)
        }
        .background(SpendWiseColors.background.opacity(0.97).ignoresSafeArea())
    }
}

// MARK: - TripRecapCard
//
// The trip, framed: cover photo, dates, the total, the people, the counts.
// Lives on screen AND renders to a shareable image — one source of truth.
struct TripRecapCard: View {
    let group: SplitGroup
    let summary: GroupSummary
    let billCount: Int
    let settlementCount: Int
    let memberName: (String) -> String
    let photoURL: (String) -> String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Cover strip
            ZStack(alignment: .bottomLeading) {
                if let coverURL = group.coverPhotoURL.flatMap(URL.init(string:)) {
                    CachedImage(url: coverURL, targetSize: 640) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        SpendWiseColors.surfaceHover
                    }
                    .frame(height: 140)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .overlay(
                        LinearGradient(
                            colors: [.black.opacity(0.05), .black.opacity(0.55)],
                            startPoint: .top, endPoint: .bottom
                        )
                    )
                } else {
                    SpendWiseColors.surfaceHover.frame(height: 100)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: group.kind.symbol)
                            .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                        Text(group.name)
                            .font(SpendWiseFont.title2)
                    }
                    .foregroundStyle(group.coverPhotoURL == nil ? SpendWiseColors.textPrimary : .white)
                    .shadow(color: .black.opacity(group.coverPhotoURL == nil ? 0 : 0.4), radius: 4, y: 1)

                    Text(dateRangeText)
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(group.coverPhotoURL == nil ? SpendWiseColors.textTertiary : .white.opacity(0.85))
                }
                .padding(SpendWiseSpacing.lg)
            }

            // The numbers
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                HStack(alignment: .firstTextBaseline) {
                    Text("TOTAL SPENT")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .tracking(1.2)
                    Spacer()
                    Text(CurrencyFormatter.format(summary.totalSpent, currencyCode: summary.currencyCode))
                        .font(SpendWiseFont.sectionAmount)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                }

                Divider().overlay(SpendWiseColors.separator)

                ForEach(summary.perMember.sorted(by: { $0.paid > $1.paid }), id: \.memberUid) { contribution in
                    HStack(spacing: SpendWiseSpacing.md) {
                        SplitAvatarView(
                            name: memberName(contribution.memberUid),
                            photoURL: photoURL(contribution.memberUid),
                            size: 24
                        )
                        Text(memberName(contribution.memberUid))
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .lineLimit(1)
                        Spacer(minLength: SpendWiseSpacing.md)
                        Text("paid \(CurrencyFormatter.format(contribution.paid, currencyCode: summary.currencyCode))")
                            .font(SpendWiseFont.moneyCaption)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                    }
                }

                Divider().overlay(SpendWiseColors.separator)

                HStack(spacing: 6) {
                    Text("\(billCount) \(billCount == 1 ? "bill" : "bills") · \(settlementCount) \(settlementCount == 1 ? "payment" : "payments") · all settled ✓")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.accentGreen)
                    Spacer(minLength: 0)
                    Text("SpendWise")
                        .font(SpendWiseFont.scaled(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .tracking(0.8)
                }
            }
            .padding(SpendWiseSpacing.lg)
            .background(SpendWiseColors.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.xl, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private var dateRangeText: String {
        let start = group.createdAt.formatted(.dateTime.month(.abbreviated).day())
        let end = (group.closedAt ?? Date()).formatted(.dateTime.month(.abbreviated).day().year())
        return "\(start) – \(end)"
    }
}
#endif

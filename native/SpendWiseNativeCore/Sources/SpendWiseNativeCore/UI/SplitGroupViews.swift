#if canImport(SwiftUI)
import SwiftUI
#if canImport(PhotosUI)
import PhotosUI
#endif
#if canImport(UIKit)
import UIKit
#endif

// MARK: - CreateGroupSheet
//
// Name + member picker (from your friends). The creator is always a member.

struct CreateGroupSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: SplitViewModel
    let userId: String
    var defaultCurrency: String = "USD"
    var onCreated: () -> Void = {}

    @State private var name = ""
    @State private var selectedFriends: Set<String> = []
    @State private var selectedCurrency: String?
    @State private var selectedKind: SplitGroupKind = .other
    @State private var isSubmitting = false

    private var currency: String { selectedCurrency ?? defaultCurrency }

    private var currencyMenuLabel: String {
        if let item = SupportedCurrencies.all.first(where: { $0.code == currency }) {
            return "\(item.flag) \(item.code) — \(item.name)"
        }
        return currency
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    SheetHero(
                        icon: "person.3.fill",
                        tint: SpendWiseColors.accentBlue,
                        title: "New Group",
                        subtitle: "A shared space for rent, trips, and any crew that splits costs."
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        SheetSectionLabel("What Kind Of Group?")

                        // The kind tailors the group's stats (a trip gets
                        // per-day burn, a home gets the monthly cycle).
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: SpendWiseSpacing.sm) {
                                ForEach(SplitGroupKind.allCases) { kind in
                                    kindChip(kind)
                                }
                            }
                            .padding(.vertical, 2)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        SheetSectionLabel("Group Name")

                        TextField(selectedKind.namePlaceholder, text: $name)
                            .font(SpendWiseFont.body)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .tint(SpendWiseColors.accentBlue)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(SpendWiseColors.surface)
                            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                                    .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                            )
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        SheetSectionLabel("Members")

                        if viewModel.acceptedFriends.isEmpty {
                            Text("Add friends first — group members come from friends who accepted your request.")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        } else {
                            SplitFriendChips(friends: viewModel.acceptedFriends, selected: $selectedFriends)
                            Text("You're in the group automatically.")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        SheetSectionLabel("Currency")

                        Menu {
                            ForEach(SupportedCurrencies.all) { item in
                                Button {
                                    selectedCurrency = item.code
                                } label: {
                                    if item.code == currency {
                                        Label("\(item.flag) \(item.code) — \(item.name)", systemImage: "checkmark")
                                    } else {
                                        Text("\(item.flag) \(item.code) — \(item.name)")
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                Text(currencyMenuLabel)
                                    .font(SpendWiseFont.body)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)
                            .background(SpendWiseColors.surface)
                            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous)
                                    .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                            )
                        }

                        Text("Every expense in this group defaults to this currency.")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }

                    if let error = viewModel.errorMessage {
                        ScreenErrorBanner(error)
                    }

                    PrimaryButton(
                        "Create Group",
                        icon: "person.3",
                        isLoading: isSubmitting,
                        isEnabled: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !selectedFriends.isEmpty
                    ) {
                        isSubmitting = true
                        Task {
                            let success = await viewModel.createGroup(
                                userId: userId,
                                name: name,
                                memberUids: Array(selectedFriends),
                                currency: currency,
                                kind: selectedKind
                            )
                            isSubmitting = false
                            if success {
                                HapticFeedback.success()
                                onCreated()
                                dismiss()
                            }
                        }
                    }
                }
                .padding(SpendWiseSpacing.xl)
            }
            .spendWiseScreenBackground()
            .navigationTitle("New Group")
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
        }
    }
}

extension CreateGroupSheet {
    /// One selectable kind pill: icon + label, accent ring when chosen.
    fileprivate func kindChip(_ kind: SplitGroupKind) -> some View {
        let isOn = selectedKind == kind
        return Button {
            HapticFeedback.selection()
            withAnimation(SpendWiseAnimation.spring) { selectedKind = kind }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: kind.symbol)
                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                Text(kind.label)
                    .font(SpendWiseFont.caption.weight(.semibold))
            }
            .foregroundStyle(isOn ? SpendWiseColors.accentBlue : SpendWiseColors.textSecondary)
            .padding(.horizontal, SpendWiseSpacing.md)
            .padding(.vertical, 8)
            .background(isOn ? SpendWiseColors.accentBlue.opacity(0.12) : SpendWiseColors.surface)
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isOn ? SpendWiseColors.accentBlue.opacity(0.5) : SpendWiseColors.surfaceBorder,
                    lineWidth: isOn ? 1.2 : 0.5
                )
            )
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("\(kind.label)\(isOn ? ", selected" : "")")
        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
    }
}

/// Selectable friend chips (shared by group creation).
struct SplitFriendChips: View {
    let friends: [SplitFriend]
    @Binding var selected: Set<String>

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: SpendWiseSpacing.sm)], spacing: SpendWiseSpacing.sm) {
            ForEach(friends) { friend in
                let isSelected = selected.contains(friend.friendUid)
                Button {
                    HapticFeedback.selection()
                    if isSelected {
                        selected.remove(friend.friendUid)
                    } else {
                        selected.insert(friend.friendUid)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(isSelected ? SpendWiseColors.accentGreen : SpendWiseColors.textTertiary)
                        Text(friend.displayName)
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(isSelected ? SpendWiseColors.accentGreen.opacity(0.1) : SpendWiseColors.surface)
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().strokeBorder(
                            isSelected ? SpendWiseColors.accentGreen.opacity(0.4) : SpendWiseColors.surfaceBorder,
                            lineWidth: isSelected ? 1.5 : 0.5
                        )
                    )
                }
                .buttonStyle(.spendWiseTappable)
            }
        }
    }
}

// MARK: - SplitGroupDetailView
//
// One group's world: member balances (your perspective), settle-up
// suggestions, expense history, and adding group-scoped expenses.

struct SplitGroupDetailView: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: SplitViewModel
    let group: SplitGroup
    let userId: String
    let currencyCode: String
    var toastManager: ToastManager?
    /// Optional uploader (groupId, jpegData → remote URL). When provided, group
    /// settings offers a "Choose photo" picker.
    var onUploadGroupPhoto: ((String, Data) async throws -> String)? = nil

    @State private var showAddExpense = false
    @State private var composerGhostIndex = 0
    @State private var expandedMemberUid: String?
    /// HIERARCHY: members are metadata — the roster appears on demand.
    @State private var showMembersSection = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Set to open the split composer in edit mode for this expense.
    @State private var editingSplitExpense: SplitExpense? = nil
    @State private var showGroupSettings = false
    /// Counterpart UID with a settlement in flight — blocks double-taps.
    @State private var settlingUid: String?
    /// Balance row tapped → settle sheet scoped to this group.
    @State private var settleTarget: FriendBalance?
    @State private var explanationTarget: BalanceExplanationPresentation?
    @State private var settlementReceipt: SettlementReceiptPresentation?
    @State private var hasSeededActivityMotion = false
    @State private var knownActivityIDs: Set<String> = []
    @State private var landingActivityID: String?
    /// Non-nil → the "Settle up first" alert explaining why delete/leave
    /// is blocked while balances are open.
    @State private var settleFirstMessage: String?
    @State private var showCloseTrip = false

    /// Everything inside the group renders in the group's currency;
    /// legacy groups (no stored currency) fall back to the viewer's.
    private var groupCurrency: String { liveGroup.currency ?? currencyCode }

    /// Freshest copy of the group — balances/settlements may have changed
    /// while this screen was open.
    private var liveGroup: SplitGroup {
        viewModel.groups.first(where: { $0.id == group.id }) ?? group
    }

    var body: some View {
        ZStack {
            // Pushed onto the tab's stack — no inner NavigationStack, no
            // "Done"; the back button is the way home.
            Group {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                        hero

                        // Kind-aware vital signs: a trip shows per-day burn,
                        // a home shows the monthly cycle. Empty groups show
                        // the roster instead.
                        let pulse = GroupPulseCalculator.pulse(
                            group: liveGroup,
                            expenses: viewModel.expenses,
                            fallbackCurrency: currencyCode
                        )
                        if pulse.isEmpty {
                            memberAvatarRow
                        } else {
                            pulseSection(pulse)
                        }

                        let balances = viewModel.groupBalances(liveGroup, currentUid: userId)
                        let activity = viewModel.groupActivity(liveGroup)
                        if balances.count == 1, let only = balances.first {
                            // DE-DUP: with one counterpart the hero above IS
                            // the balance — repeating "THB 197.50" in a card
                            // adds nothing. One action row: who, why, settle.
                            singleCounterpartRow(only)
                        } else if !balances.isEmpty {
                            // One card answers "who owes who, and what do I do
                            // about it" — balances and settle actions together.
                            whoOwesWhoSection(balances)
                        } else if !activity.isEmpty {
                            // Splitwise moment: history exists and nothing is
                            // owed — say so instead of just hiding sections.
                            allSettledBanner
                        }

                        groupSummarySection

                        if !activity.isEmpty {
                            activitySection(activity)
                        } else {
                            EmptyStateView(
                                icon: "person.3",
                                iconTint: SpendWiseColors.accentBlue,
                                title: "No expenses yet",
                                message: "Split your first expense with \(liveGroup.name) and balances appear here."
                            )
                            .padding(.top, SpendWiseSpacing.lg)
                        }

                        Spacer(minLength: 96)
                    }
                    .padding(.horizontal, SpendWiseSpacing.xl)
                    .padding(.top, SpendWiseSpacing.lg)
                }
                .spendWiseScreenBackground()
                // Chat-style composer bar: always within thumb's reach, reads
                // like a message input — because adding an expense IS the way
                // you "say something" in this group.
                .safeAreaInset(edge: .bottom) {
                    if liveGroup.isClosed {
                        closedBar
                    } else {
                        composerBar
                    }
                }
                .navigationTitle(liveGroup.name)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
                #endif
                .toolbar {
                    ToolbarItem(placement: .destructiveAction) {
                        Menu {
                            if liveGroup.createdBy == userId {
                                Button {
                                    showGroupSettings = true
                                } label: {
                                    Label("Group Settings", systemImage: "gearshape")
                                }
                                if !liveGroup.isClosed {
                                    Button {
                                        showCloseTrip = true
                                    } label: {
                                        Label(liveGroup.kind == .trip ? "Close Trip" : "Close Group", systemImage: "flag.checkered")
                                    }
                                }
                                Button(role: .destructive) {
                                    // Deleting the group destroys its ledger —
                                    // every balance must be zero first.
                                    guard viewModel.isGroupSettled(liveGroup) else {
                                        settleFirstMessage = "Balances are still open in \(liveGroup.name). Settle everything up, then you can delete the group."
                                        return
                                    }
                                    Task {
                                        if await viewModel.deleteGroup(userId: userId, groupId: liveGroup.id) {
                                            dismiss()
                                        }
                                    }
                                } label: {
                                    Label("Delete Group", systemImage: "trash")
                                }
                            } else {
                                Button(role: .destructive) {
                                    // Leaving with an open balance would
                                    // silently drop a debt — settle first.
                                    guard !viewModel.memberHasOpenBalanceInGroup(userId, group: liveGroup) else {
                                        settleFirstMessage = "You still have an open balance in \(liveGroup.name). Settle up, then you can leave."
                                        return
                                    }
                                    Task {
                                        if await viewModel.removeMember(groupId: liveGroup.id, memberUid: userId) {
                                            dismiss()
                                        }
                                    }
                                } label: {
                                    Label("Leave Group", systemImage: "rectangle.portrait.and.arrow.right")
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .foregroundStyle(SpendWiseColors.textSecondary)
                        }
                    }
                }
                .alert(
                    "Settle up first",
                    isPresented: Binding(
                        get: { settleFirstMessage != nil },
                        set: { if !$0 { settleFirstMessage = nil } }
                    )
                ) {
                    Button("OK", role: .cancel) { settleFirstMessage = nil }
                } message: {
                    Text(settleFirstMessage ?? "")
                }
                .sheet(isPresented: $showGroupSettings) {
                    GroupSettingsSheet(
                        viewModel: viewModel,
                        group: liveGroup,
                        userId: userId,
                        currencyCode: groupCurrency,
                        onUploadGroupPhoto: onUploadGroupPhoto
                    )
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
                .sheet(isPresented: $showAddExpense) {
                    AddSplitExpenseSheet(
                        viewModel: viewModel,
                        userId: userId,
                        currencyCode: groupCurrency,
                        group: liveGroup
                    ) {
                        toastManager?.show("Added to \(liveGroup.name)", style: .success)
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                }
                .sheet(item: $editingSplitExpense) { expense in
                    AddSplitExpenseSheet(
                        viewModel: viewModel,
                        userId: userId,
                        currencyCode: groupCurrency,
                        group: liveGroup,
                        editingExpense: expense
                    ) {
                        toastManager?.show("Expense updated", style: .success)
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                }
                .sheet(item: $settleTarget) { balance in
                    SettleUpSheet(
                        viewModel: viewModel,
                        userId: userId,
                        balance: balance,
                        currencyCode: groupCurrency,
                        groupId: liveGroup.id
                    ) {
                        toastManager?.show("Settlement recorded", style: .success)
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                }
                .sheet(isPresented: $showCloseTrip) {
                    CloseTripSheet(
                        viewModel: viewModel,
                        group: liveGroup,
                        userId: userId,
                        currencyCode: groupCurrency
                    )
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                }
                .sheet(item: $explanationTarget) { presentation in
                    BalanceExplanationSheet(presentation: presentation)
                        .presentationDetents([.large])
                        .presentationDragIndicator(.hidden)
                }
                .task {
                    viewModel.startObservingGroup(userId: userId, group: liveGroup)
                    // Pull payments between OTHER members too — the whole group
                    // sees its payment history, same as Splitwise — and member
                    // profiles so the feed shows real faces and fresh names.
                    // The live subscription replaces this once available; the
                    // fetch keeps previews/fallback services correct.
                    async let settlements: Void = viewModel.refreshGroupSettlements(userId: userId, group: liveGroup)
                    async let profiles: Void = viewModel.loadMemberProfiles(for: liveGroup)
                    _ = await (settlements, profiles)
                }
                .onDisappear {
                    viewModel.stopObservingGroup(groupId: liveGroup.id)
                }
                .onAppear {
                    seedActivityMotionStateIfNeeded()
                }
                .onChange(of: groupActivityIDs) { _, ids in
                    handleActivityIDsChanged(ids)
                }
            }

            if let settlementReceipt {
                SettlementReceiptOverlay(receipt: settlementReceipt)
                    .zIndex(20)
            }
        }
    }

    /// The room's headline. With a cover photo the group opens like a
    /// place, not a page: the photo runs full-bleed with the group's NAME
    /// and its people living on the image (bottom-weighted scrim keeps
    /// them legible over any photo), then melts into the canvas where the
    /// money statement waits — identity on the photo, money on the night.
    @ViewBuilder
    private var hero: some View {
        if let coverURL = liveGroup.coverPhotoURL.flatMap(URL.init(string:)) {
            VStack(spacing: SpendWiseSpacing.lg) {
                ZStack(alignment: .bottom) {
                    CachedImage(url: coverURL, targetSize: 640) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        SpendWiseColors.surface
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 264)
                    .clipped()
                    // Bottom-weighted scrim: the photo stays vivid up top,
                    // and darkens exactly where the words live.
                    .overlay(
                        LinearGradient(
                            stops: [
                                .init(color: .black.opacity(0.10), location: 0),
                                .init(color: .black.opacity(0.05), location: 0.45),
                                .init(color: .black.opacity(0.55), location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    // Melt into the canvas so the photo reads as the room's
                    // far wall, not a pasted rectangle.
                    .overlay(
                        LinearGradient(
                            colors: [Color.clear, SpendWiseColors.background],
                            startPoint: .init(x: 0.5, y: 0.72),
                            endPoint: .bottom
                        )
                    )

                    // Identity row: the name owns the image; the people
                    // float at its shore.
                    HStack(alignment: .bottom, spacing: SpendWiseSpacing.md) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(liveGroup.name)
                                .font(SpendWiseFont.scaled(size: 30, weight: .bold, design: .rounded, relativeTo: .title))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.45), radius: 6, y: 1)
                                .lineLimit(2)
                                .minimumScaleFactor(0.6)

                            HStack(spacing: 5) {
                                Image(systemName: liveGroup.kind.symbol)
                                    .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                                Text("\(liveGroup.kind.label) · \(liveGroup.memberUids.count) members")
                                    .font(SpendWiseFont.caption)
                            }
                            .foregroundStyle(.white.opacity(0.85))
                            .shadow(color: .black.opacity(0.4), radius: 4, y: 1)
                        }

                        Spacer(minLength: 0)

                        heroAvatarStack
                    }
                    .padding(.horizontal, SpendWiseSpacing.xl)
                    .padding(.bottom, SpendWiseSpacing.md)
                }
                .frame(height: 264)
                // Full bleed: escape the scroll content's gutters AND its top
                // inset — the photo meets the navigation bar with no seam.
                .padding(.horizontal, -SpendWiseSpacing.xl)
                .padding(.top, -SpendWiseSpacing.lg)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(liveGroup.name), \(liveGroup.kind.label), \(liveGroup.memberUids.count) members")

                // The money statement lands on the canvas, right where the
                // photo melts away — one surface, two voices.
                heroContent(onPhoto: false, showsIdentity: false)
                    .accessibilityElement(children: .combine)
            }
        } else {
            VStack(spacing: 6) {
                GroupIconView(group: liveGroup, size: 56)
                    .padding(.bottom, 2)
                heroContent(onPhoto: false)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.md)
            .accessibilityElement(children: .combine)
        }
    }

    /// The members, overlapping like a group photo taken at the bottom of
    /// the cover — canvas-colored rings cut each face out of the image.
    private var heroAvatarStack: some View {
        let members = Array(liveGroup.memberUids.prefix(5))
        let overflow = liveGroup.memberUids.count - members.count

        return HStack(spacing: -10) {
            ForEach(members, id: \.self) { uid in
                SplitAvatarView(
                    name: groupMemberName(uid),
                    photoURL: viewModel.photoURL(for: uid),
                    size: 32
                )
                .overlay(
                    Circle().strokeBorder(SpendWiseColors.background, lineWidth: 2)
                )
            }
            if overflow > 0 {
                Text("+\(overflow)")
                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
                    .overlay(
                        Circle().strokeBorder(SpendWiseColors.background, lineWidth: 2)
                    )
            }
        }
        .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
        .accessibilityHidden(true)
    }

    /// The hero's money statement — shared between the photo and plain
    /// variants. `showsIdentity` is false when the cover photo already
    /// carries the group's name and member count.
    private func heroContent(onPhoto: Bool, showsIdentity: Bool = true) -> some View {
        let net = viewModel.groupNet(liveGroup, currentUid: userId)
        let headline = net > 0 ? "You're owed" : (net < 0 ? "You owe" : "All settled")
        let tint: Color = net > 0
            ? SpendWiseColors.accentGreen
            : (net < 0
               ? SpendWiseColors.accentOrange
               : (onPhoto ? .white : SpendWiseColors.textPrimary))

        return VStack(spacing: 6) {
            Text(headline)
                .font(SpendWiseFont.label)
                .foregroundStyle(onPhoto ? .white.opacity(0.78) : SpendWiseColors.textTertiary)

            Text(net == 0 ? "✓" : CurrencyFormatter.format(abs(net), currencyCode: groupCurrency))
                .font(SpendWiseFont.heroAmountCompact)
                .foregroundStyle(tint)
                // Midnight Blue signature: money glows on the navy night
                // (clear in light mode; the settled ✓ stays quiet).
                .spendWiseAccentGlow(
                    net > 0
                        ? SpendWiseColors.moneyGlowPositive
                        : (net < 0 ? SpendWiseColors.moneyGlowNegative : Color.clear),
                    radius: 18,
                    opacity: 1
                )
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .lineLimit(1)

            if showsIdentity {
                // The group's identity line: what kind of group, how many
                // people. (On a cover photo the image carries this.)
                HStack(spacing: 5) {
                    Image(systemName: liveGroup.kind.symbol)
                        .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                    Text("\(liveGroup.kind.label) · \(liveGroup.memberUids.count) members")
                        .font(SpendWiseFont.caption)
                }
                .foregroundStyle(onPhoto ? .white.opacity(0.82) : SpendWiseColors.textSecondary)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Pulse

    /// Horizontal strip of the group's vital signs, tailored to its kind.
    private func pulseSection(_ pulse: GroupPulse) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SpendWiseSpacing.xl) {
                ForEach(pulse.stats) { stat in
                    pulseTile(stat, currencyCode: pulse.currencyCode)
                }
                // Trailing breath so the last stat never kisses the edge.
                Color.clear.frame(width: SpendWiseSpacing.sm)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.vertical, 2)
        }
        // Bleed the rail to the screen edge: a fixed tile width + full-bleed
        // viewport means the next stat visibly peeks — the scroll invites
        // itself instead of clipping.
        .padding(.horizontal, -SpendWiseSpacing.xl)
        .accessibilityLabel("Group stats")
    }

    private func pulseTile(_ stat: GroupPulseStat, currencyCode: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(stat.title)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)

            Text(CurrencyFormatter.format(stat.amount, currencyCode: currencyCode))
                .font(SpendWiseFont.moneyCallout.monospacedDigit().weight(.bold))
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)
                .contentTransition(.numericText())

            if let caption = stat.caption {
                Text(caption)
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .lineLimit(1)
            }
        }
        // Quiet metadata: no card chrome — the screen keeps ONE primary
        // card (Who Owes Who). Fixed width makes the edge peek deliberate.
        .frame(width: 132, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(stat.title): \(CurrencyFormatter.format(stat.amount, currencyCode: currencyCode))\(stat.caption.map { ", \($0)" } ?? "")")
    }

    // MARK: - Members

    /// Budget progress plus who paid vs. who consumed, per member. The
    /// headline total lives in the Pulse now, so this card is purely the
    /// people view of the money.
    @ViewBuilder
    private var groupSummarySection: some View {
        let summary = GroupSummaryCalculator.summarize(
            group: liveGroup, expenses: viewModel.expenses, fallbackCurrency: currencyCode
        )
        if !summary.isEmpty, summary.perMember.count > 2 {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                // HIERARCHY: metadata, on demand — and only when it adds
                // anything: a 1:1 roster is already on the hero.
                Button {
                    HapticFeedback.light()
                    withAnimation(SpendWiseAnimation.snappy) {
                        showMembersSection.toggle()
                    }
                } label: {
                    HStack(spacing: SpendWiseSpacing.sm) {
                        Text("Members")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Text("\(summary.perMember.count)")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(SpendWiseFont.scaled(size: 9, weight: .bold))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                            .rotationEffect(.degrees(showMembersSection ? 180 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Members, \(summary.perMember.count)")
                .accessibilityHint(showMembersSection ? "Hides the member list" : "Shows each member's balance")

                if showMembersSection {
                    VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                        if let progress = summary.budgetProgress, let budget = summary.budget {
                            groupBudgetBar(progress: progress, budget: budget, spent: summary.totalSpent)
                        }

                        ForEach(summary.perMember) { contribution in
                            memberContributionRow(contribution, currency: summary.currencyCode)
                        }
                    }
                    .padding(.horizontal, SpendWiseSpacing.xs)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func groupBudgetBar(progress: Double, budget: Decimal, spent: Decimal) -> some View {
        let clamped = min(1.0, max(0, progress))
        let over = progress > 1.0
        let tint: Color = over
            ? SpendWiseColors.accentOrange
            : (progress < 0.85 ? SpendWiseColors.accentGreen : SpendWiseColors.accentYellow)
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3).fill(SpendWiseColors.progressTrack).frame(height: 6)
                    RoundedRectangle(cornerRadius: 3).fill(tint).frame(width: geo.size.width * CGFloat(clamped), height: 6)
                }
            }
            .frame(height: 6)
            HStack {
                Text("\(Int((progress * 100).rounded()))% of \(CurrencyFormatter.format(budget, currencyCode: groupCurrency))")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Spacer()
                if over {
                    Text("Over by \(CurrencyFormatter.format(spent - budget, currencyCode: groupCurrency))")
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                }
            }
        }
    }

    /// FUSION lean row: identity + one net position. Tap unfolds the
    /// paid/share arithmetic — self-explanatory numbers, one at a time.
    private func memberContributionRow(_ contribution: GroupMemberContribution, currency: String) -> some View {
        let net = contribution.paid - contribution.share
        let isExpanded = expandedMemberUid == contribution.memberUid

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Button {
                HapticFeedback.light()
                withAnimation(SpendWiseAnimation.snappy) {
                    expandedMemberUid = isExpanded ? nil : contribution.memberUid
                }
            } label: {
                HStack(spacing: SpendWiseSpacing.md) {
                    SplitAvatarView(
                        name: groupMemberName(contribution.memberUid),
                        photoURL: viewModel.photoURL(for: contribution.memberUid),
                        size: 26
                    )
                    Text(contribution.memberUid == userId ? "You" : groupMemberName(contribution.memberUid))
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(1)
                    Spacer()
                    MoneyStatusColumn(
                        label: net > 0 ? "gets back" : (net < 0 ? "owes" : "settled"),
                        amount: net == 0 ? nil : abs(net),
                        currencyCode: currency,
                        tint: net > 0 ? SpendWiseColors.accentGreen : (net < 0 ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                    )
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityHint(isExpanded ? "Hides the breakdown" : "Shows paid and share amounts")

            if isExpanded {
                HStack(spacing: SpendWiseSpacing.lg) {
                    Text("paid \(CurrencyFormatter.format(contribution.paid, currencyCode: currency))")
                    Text("·")
                    Text("share \(CurrencyFormatter.format(contribution.share, currencyCode: currency))")
                }
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .padding(.leading, 26 + SpendWiseSpacing.md)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    /// Balances and settle actions, merged. One row per counterpart: who,
    /// which way the money flows, how much, and the button that clears it —
    /// no separate "Settle Up" section restating the same facts. When the
    /// math can route fewer payments than there are balances, a "Simplest
    /// path" footer offers the consolidated transfers.
    /// The 1:1 group's action row: no amount (the hero owns it) — just
    /// the person (tap = why), and the one Settle action.
    private func singleCounterpartRow(_ balance: FriendBalance) -> some View {
        HStack(spacing: SpendWiseSpacing.sm) {
            Button {
                HapticFeedback.light()
                presentGroupExplanation(for: balance)
            } label: {
                HStack(spacing: SpendWiseSpacing.md) {
                    SplitAvatarView(
                        name: balance.displayName,
                        photoURL: viewModel.photoURL(for: balance.friendUid),
                        size: 32
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(balance.displayName)
                            .font(SpendWiseFont.callout)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)
                        Text("Why this number?")
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, SpendWiseSpacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Explains the balance with \(balance.displayName)")

            Button {
                HapticFeedback.light()
                settleTarget = balance
            } label: {
                Text("Settle")
                    .font(SpendWiseFont.caption.weight(.semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)
                    .padding(.horizontal, SpendWiseSpacing.md)
                    .padding(.vertical, 6)
                    .background(SpendWiseColors.blueSelectedSurface)
                    .clipShape(Capsule())
                    .minTouchTarget()
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("Settle with \(balance.displayName)")
        }
    }

    private func whoOwesWhoSection(_ balances: [FriendBalance]) -> some View {
        let suggestions = viewModel.groupSuggestedSettlements(liveGroup, currentUid: userId)
        let showSimplestPath = !suggestions.isEmpty && suggestions.count < balances.count

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader("Who Owes Who")

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 2) {
                    ForEach(Array(balances.enumerated()), id: \.element.id) { index, balance in
                        if index > 0 {
                            Divider().overlay(SpendWiseColors.separator)
                        }
                        balanceRow(balance)
                    }

                    if showSimplestPath {
                        Divider().overlay(SpendWiseColors.separator)
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.triangle.branch")
                                .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.accentCyan)
                            Text(suggestions.count == 1
                                 ? "Simplest path — one payment clears everything"
                                 : "Simplest path — \(suggestions.count) payments clear everything")
                                .font(SpendWiseFont.label)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                            Spacer(minLength: 0)
                        }
                        .padding(.top, SpendWiseSpacing.sm)

                        ForEach(Array(suggestions.enumerated()), id: \.offset) { _, transfer in
                            settleRow(transfer)
                        }
                    }
                }
            }
        }
    }

    private func balanceRow(_ balance: FriendBalance) -> some View {
        let theyOwe = balance.netBalance > 0
        let color = theyOwe ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange
        let amount = balance.netBalance > 0 ? balance.netBalance : -balance.netBalance

        // TWO targets, two jobs: the person/amount answers "why?", the one
        // visible Settle button acts. No duplicate settle path, no extra
        // question mark competing for the row.
        return HStack(spacing: SpendWiseSpacing.sm) {
            Button {
                HapticFeedback.light()
                presentGroupExplanation(for: balance)
            } label: {
                HStack(spacing: SpendWiseSpacing.md) {
                    SplitAvatarView(
                        name: balance.displayName,
                        photoURL: viewModel.photoURL(for: balance.friendUid),
                        size: 32
                    )
                    Text(balance.displayName)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    MoneyStatusColumn(
                        label: theyOwe ? "owes you" : "you owe",
                        amount: amount,
                        currencyCode: groupCurrency,
                        tint: color
                    )
                }
                .padding(.vertical, SpendWiseSpacing.sm)
                .contentShape(Rectangle())
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Explains this balance with \(balance.displayName)")

            Button {
                HapticFeedback.light()
                settleTarget = balance
            } label: {
                Text("Settle")
                    .font(SpendWiseFont.caption.weight(.semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)
                    .padding(.horizontal, SpendWiseSpacing.md)
                    .padding(.vertical, 6)
                    .background(SpendWiseColors.blueSelectedSurface)
                    .clipShape(Capsule())
                    .minTouchTarget()
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityLabel("Settle with \(balance.displayName)")
        }
    }

    private func presentGroupExplanation(for balance: FriendBalance) {
        let code = balance.currency.isEmpty ? groupCurrency : balance.currency
        let amount = CurrencyFormatter.format(abs(balance.netBalance), currencyCode: code)
        let friendName = balance.displayName
        let question = balance.netBalance > 0
            ? "Why does \(friendName) owe you \(amount) in \(liveGroup.name)?"
            : "Why do you owe \(friendName) \(amount) in \(liveGroup.name)?"
        let subtitle = balance.netBalance > 0
            ? "\(friendName) owes you"
            : "You owe \(friendName)"

        explanationTarget = BalanceExplanationPresentation(
            friendName: friendName,
            question: question,
            subtitle: subtitle,
            total: balance.netBalance,
            currencyCode: code,
            lines: viewModel.balanceExplanation(
                with: balance.friendUid,
                currentUid: userId,
                currency: code,
                scope: liveGroup.id,
                includeAllScopes: false
            )
        )
    }

    private func settleRow(_ transfer: SuggestedTransfer) -> some View {
        let youPay = transfer.fromUid == userId
        let counterpart = youPay ? transfer.toUid : transfer.fromUid
        let name = groupMemberName(counterpart)

        return HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: youPay ? "arrow.up.right.circle.fill" : "arrow.down.left.circle.fill")
                .font(SpendWiseFont.scaled(size: 20, weight: .semibold))
                .foregroundStyle(youPay ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen)

            Text(youPay ? "Pay \(name)" : "\(name) pays you")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)

            Spacer()

            Text(CurrencyFormatter.format(transfer.amount, currencyCode: groupCurrency))
                .font(SpendWiseFont.amount)
                .foregroundStyle(SpendWiseColors.textPrimary)

            SecondaryButton(settlingUid == counterpart ? "Settling…" : "Settle", size: .compact) {
                guard settlingUid == nil else { return }
                settlingUid = counterpart
                Task {
                    // Group-scoped payment: tagged with the group id so this
                    // ledger AND the overall balance zero out together.
                    let success = await viewModel.recordSettlement(
                        userId: userId,
                        fromUid: transfer.fromUid,
                        toUid: transfer.toUid,
                        amount: transfer.amount,
                        currency: groupCurrency,
                        groupId: liveGroup.id
                    )
                    settlingUid = nil
                    if success {
                        HapticFeedback.success()
                        presentSettlementReceipt(
                            fromName: youPay ? "You" : name,
                            toName: youPay ? name : "you",
                            fromPhotoURL: viewModel.photoURL(for: transfer.fromUid),
                            toPhotoURL: viewModel.photoURL(for: transfer.toUid),
                            amount: transfer.amount,
                            currencyCode: groupCurrency,
                            context: "Cleared in \(liveGroup.name)",
                            outcome: "You're now settled up"
                        )
                    }
                }
            }
            .disabled(settlingUid != nil)
        }
    }

    private func presentSettlementReceipt(
        fromName: String,
        toName: String,
        fromPhotoURL: String? = nil,
        toPhotoURL: String? = nil,
        amount: Decimal,
        currencyCode: String,
        context: String?,
        outcome: String? = nil,
        isPartial: Bool = false
    ) {
        let receipt = SettlementReceiptPresentation(
            fromName: fromName,
            toName: toName,
            fromPhotoURL: fromPhotoURL,
            toPhotoURL: toPhotoURL,
            amount: amount,
            currencyCode: currencyCode,
            date: Date(),
            context: context,
            outcome: outcome,
            isPartial: isPartial
        )
        withAnimation(SpendWiseAnimation.spring) {
            settlementReceipt = receipt
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_650_000_000)
            await MainActor.run {
                guard settlementReceipt?.id == receipt.id else { return }
                withAnimation(SpendWiseAnimation.standard) {
                    settlementReceipt = nil
                }
            }
        }
    }

    /// The "message input" of the group — the most-touched object on the
    /// screen, dressed accordingly: glass capsule, the group's own glyph,
    /// rotating in-context ghost examples, and a proper currency chip.
    private var composerBar: some View {
        Button {
            HapticFeedback.light()
            showAddExpense = true
        } label: {
            HStack(spacing: SpendWiseSpacing.md) {
                Image(systemName: "plus.circle.fill")
                    .font(SpendWiseFont.scaled(size: 24, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)

                HStack(spacing: 6) {
                    Image(systemName: liveGroup.kind.symbol)
                        .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    Text(composerGhost)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .id(composerGhostIndex)
                        .transition(.opacity)
                }

                Spacer(minLength: 0)

                Text(groupCurrency)
                    .font(SpendWiseFont.scaled(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(SpendWiseColors.surfaceActive)
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .glassEffect(.regular.interactive(), in: .capsule)
            .contentShape(Capsule())
        }
        .buttonStyle(.spendWiseTappable)
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.top, SpendWiseSpacing.md)
        .padding(.bottom, SpendWiseSpacing.sm)
        // Content dissolves under the bar instead of colliding with it.
        .background(
            LinearGradient(
                colors: [
                    SpendWiseColors.background.opacity(0),
                    SpendWiseColors.background.opacity(0.9),
                    SpendWiseColors.background
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
        .accessibilityLabel("Add an expense to \(liveGroup.name)")
        .task(id: liveGroup.kind) {
            // Rotate the ghost example while the screen is visible.
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_400_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(SpendWiseAnimation.standard) {
                    composerGhostIndex += 1
                }
            }
        }
    }

    private var composerGhost: String {
        let examples = Self.composerExamples(for: liveGroup.kind)
        return "\(examples[composerGhostIndex % examples.count])…"
    }

    private static func composerExamples(for kind: SplitGroupKind) -> [String] {
        switch kind {
        case .trip: return ["Dinner 1,200", "Taxi 350", "Hotel 4,500"]
        case .home: return ["Groceries 800", "Wifi 999", "Electricity 1,450"]
        case .couple: return ["Dinner 1,200", "Movie 500", "Groceries 700"]
        case .event: return ["Tickets 750", "Decorations 900", "Cake 450"]
        case .other: return ["Dinner 1,200", "Cab 300", "Snacks 250"]
        }
    }

    // MARK: - Members

    /// The group's faces: overlapping avatars + names, like a chat header.
    private var memberAvatarRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SpendWiseSpacing.lg) {
                ForEach(liveGroup.memberUids, id: \.self) { uid in
                    let isMe = uid == userId
                    let name = groupMemberName(uid)
                    VStack(spacing: 4) {
                        SplitAvatarView(
                            name: name,
                            photoURL: viewModel.photoURL(for: uid),
                            size: 44
                        )
                        Text(isMe ? "You" : firstName(name))
                            .font(SpendWiseFont.caption)
                            .foregroundStyle(isMe ? SpendWiseColors.textPrimary : SpendWiseColors.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(minWidth: 52)
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityLabel("\(liveGroup.memberUids.count) members")
    }

    private func groupMemberName(_ uid: String) -> String {
        viewModel.displayName(for: uid, currentUserId: userId)
    }

    private func firstName(_ name: String) -> String {
        name.split(separator: " ").first.map(String.init) ?? name
    }

    // MARK: - Activity Feed

    /// The group's story: a chapter opening, paper cards filed on a thin
    /// timeline spine, and — at the very bottom — the moment it all began.
    private func activitySection(_ items: [SplitViewModel.GroupActivityItem]) -> some View {
        let bills = items.filter { if case .expense = $0 { return true } else { return false } }.count
        let payments = items.count - bills

        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            // Chapter opening — same voice as YOU OWE and the pulse tiles.
            VStack(alignment: .leading, spacing: 3) {
                Text("THE STORY")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .tracking(1.2)
                Text(storySubtitle(bills: bills, payments: payments))
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            }
            .accessibilityElement(children: .combine)

            VStack(spacing: SpendWiseSpacing.md) {
                ForEach(SplitActivityRow.groupByDay(Array(items.prefix(40)))) { day in
                    SplitActivityDaySeparator(label: day.label)
                    ForEach(day.items) { item in
                        SplitActivityRow(
                            item: item,
                            userId: userId,
                            viewModel: viewModel,
                            showGroupContext: false,
                            onDeleteExpense: { expense in
                                Task {
                                    _ = await viewModel.deleteExpense(userId: userId, expenseId: expense.id)
                                }
                            },
                            onEditExpense: { expense in
                                editingSplitExpense = expense
                            },
                            isLanding: landingActivityID == item.id
                        )
                        .id(item.id)
                        // Motion grammar: bills FOLD in, settlements STAMP in.
                        .transition(NativeSplitView.momentTransition(for: item))
                    }
                }
            }
            // The spine: one faint thread down the middle; day chips sit on
            // it like knots. Files the paper cards in order.
            .background(alignment: .center) {
                Rectangle()
                    .fill(SpendWiseColors.separator.opacity(0.55))
                    .frame(width: 1)
                    .padding(.vertical, SpendWiseSpacing.md)
                    .accessibilityHidden(true)
            }
            .animation(SpendWiseAnimation.spring, value: groupActivityIDs)
        }
    }

    private func storySubtitle(bills: Int, payments: Int) -> String {
        var parts: [String] = []
        if bills > 0 { parts.append("\(bills) \(bills == 1 ? "bill" : "bills")") }
        if payments > 0 { parts.append("\(payments) \(payments == 1 ? "payment" : "payments")") }
        parts.append("since \(liveGroup.createdAt.formatted(.dateTime.month(.abbreviated).day()))")
        return parts.joined(separator: " · ")
    }

    private var groupActivityIDs: [String] {
        viewModel.groupActivity(liveGroup).map(\.id)
    }

    private func seedActivityMotionStateIfNeeded() {
        guard !hasSeededActivityMotion, !groupActivityIDs.isEmpty else { return }
        knownActivityIDs = Set(groupActivityIDs)
        hasSeededActivityMotion = true
    }

    private func handleActivityIDsChanged(_ ids: [String]) {
        guard !ids.isEmpty else {
            landingActivityID = nil
            return
        }

        guard hasSeededActivityMotion else {
            knownActivityIDs = Set(ids)
            hasSeededActivityMotion = true
            return
        }

        let incoming = ids.filter { !knownActivityIDs.contains($0) }
        knownActivityIDs = Set(ids)
        guard let newest = incoming.first else { return }

        withAnimation(SpendWiseAnimation.spring) {
            landingActivityID = newest
        }

        Task {
            try? await Task.sleep(nanoseconds: 1_150_000_000)
            await MainActor.run {
                guard landingActivityID == newest else { return }
                withAnimation(SpendWiseAnimation.standard) {
                    landingActivityID = nil
                }
            }
        }
    }

    /// Shown when the group has history but every balance is zero.
    /// The finish line, treated like one: everyone square, everyone's faces
    /// together on the card. This is the emotional payoff of the whole
    /// feature — it should feel like a group photo, not a status row.
    private var allSettledBanner: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.xl) {
            VStack(spacing: SpendWiseSpacing.md) {
                Image(systemName: "checkmark.seal.fill")
                    .font(SpendWiseFont.scaled(size: 30, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentGreen)
                    .shadow(color: SpendWiseColors.accentGreen.opacity(0.35), radius: 10)

                Text("All square")
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(SpendWiseColors.textPrimary)

                Text("Nobody owes anything in \(liveGroup.name).")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .multilineTextAlignment(.center)

                // The group photo: everyone who's square with each other.
                HStack(spacing: -8) {
                    ForEach(Array(liveGroup.memberUids.prefix(6)), id: \.self) { uid in
                        SplitAvatarView(
                            name: groupMemberName(uid),
                            photoURL: viewModel.photoURL(for: uid),
                            size: 30
                        )
                        .overlay(Circle().strokeBorder(SpendWiseColors.surface, lineWidth: 1.5))
                    }
                    if liveGroup.memberUids.count > 6 {
                        Text("+\(liveGroup.memberUids.count - 6)")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(SpendWiseColors.surfaceActive))
                            .overlay(Circle().strokeBorder(SpendWiseColors.surface, lineWidth: 1.5))
                    }
                }
                .padding(.top, 2)

                // The finish line earns a finish: the creator can close the
                // story right where it resolves.
                if liveGroup.createdBy == userId, !liveGroup.isClosed {
                    Button {
                        HapticFeedback.light()
                        showCloseTrip = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "flag.checkered")
                                .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                            Text(liveGroup.kind == .trip ? "Close the trip" : "Close the group")
                                .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .padding(.horizontal, SpendWiseSpacing.lg)
                        .padding(.vertical, 9)
                        .background(SpendWiseColors.blueSelectedSurface)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.spendWiseTappable)
                    .padding(.top, SpendWiseSpacing.sm)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("All square. Nobody owes anything in \(liveGroup.name).")
    }

    // MARK: - Closed state

    /// Replaces the composer once the story has ended. Quiet, factual,
    /// reversible — the creator can reopen; everyone else just reads.
    private var closedBar: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "flag.checkered")
                .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textTertiary)

            VStack(alignment: .leading, spacing: 1) {
                Text(liveGroup.kind == .trip ? "Trip closed" : "Group closed")
                    .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                if let closedAt = liveGroup.closedAt {
                    Text(closedAt.formatted(date: .abbreviated, time: .omitted))
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }

            Spacer(minLength: 0)

            if liveGroup.createdBy == userId {
                Button {
                    HapticFeedback.light()
                    Task {
                        _ = await viewModel.reopenGroup(userId: userId, groupId: liveGroup.id)
                    }
                } label: {
                    Text("Reopen")
                        .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .padding(.horizontal, SpendWiseSpacing.lg)
                        .padding(.vertical, 7)
                        .background(SpendWiseColors.blueSelectedSurface)
                        .clipShape(Capsule())
                }
                .buttonStyle(.spendWiseTappable)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.top, SpendWiseSpacing.md)
        .padding(.bottom, SpendWiseSpacing.sm)
        .background(
            LinearGradient(
                colors: [
                    SpendWiseColors.background.opacity(0),
                    SpendWiseColors.background.opacity(0.9),
                    SpendWiseColors.background
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea(edges: .bottom)
        )
        .accessibilityElement(children: .combine)
    }

}

// MARK: - Group Settings sheet

/// Rename, set an emoji + budget, and manage the roster. Removing a member is
/// blocked by the view model while they still owe or are owed in the group.
struct GroupSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Bindable var viewModel: SplitViewModel
    let group: SplitGroup
    let userId: String
    let currencyCode: String
    var onUploadGroupPhoto: ((String, Data) async throws -> String)? = nil

    @State private var name = ""
    @State private var emoji = ""
    @State private var budgetText = ""
    @State private var isSaving = false
    @State private var busyMemberUid: String?
    @State private var photoItem: PhotosPickerItem?
    @State private var isUploadingPhoto = false

    /// Live preview group reflecting the in-progress name/emoji edits.
    private var previewGroup: SplitGroup {
        var preview = liveGroup
        preview.name = name.isEmpty ? liveGroup.name : name
        preview.coverEmoji = emoji.isEmpty ? nil : emoji
        return preview
    }

    /// The freshest copy — reflects add/remove the moment they persist.
    private var liveGroup: SplitGroup {
        viewModel.groups.first(where: { $0.id == group.id }) ?? group
    }

    private var candidateFriends: [SplitFriend] {
        let members = Set(liveGroup.memberUids)
        return viewModel.acceptedFriends.filter { !members.contains($0.friendUid) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.xl) {
                    identitySection
                    kindSection
                    budgetSection
                    membersSection
                    if let error = viewModel.errorMessage {
                        ScreenErrorBanner(error)
                    }
                }
                .padding(SpendWiseSpacing.xl)
            }
            .scrollDismissesKeyboard(.interactively)
            .spendWiseScreenBackground()
            .navigationTitle("Group Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving…" : "Save") { saveIdentity() }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .disabled(isSaving)
                }
            }
            .onAppear {
                name = liveGroup.name
                emoji = liveGroup.coverEmoji ?? ""
                budgetText = liveGroup.budget.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
            }
        }
    }

    private var identitySection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SheetSectionLabel("Name & Icon")

            HStack(spacing: SpendWiseSpacing.md) {
                // Live preview of the resolved icon (photo > emoji > name).
                GroupIconView(group: previewGroup, size: 56)

                VStack(spacing: SpendWiseSpacing.sm) {
                    TextField("Group name", text: $name)
                        .font(SpendWiseFont.body)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .background(SpendWiseColors.surface)
                        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))

                    HStack(spacing: SpendWiseSpacing.sm) {
                        TextField("🏝️", text: $emoji)
                            .multilineTextAlignment(.center)
                            .font(SpendWiseFont.scaled(size: 22))
                            .frame(width: 48, height: 40)
                            .background(SpendWiseColors.surface)
                            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
                            .onChange(of: emoji) { _, newValue in
                                if newValue.count > 1, let first = newValue.first { emoji = String(first) }
                            }

                        Button {
                            let basis = name.isEmpty ? liveGroup.name : name
                            if let suggested = GroupIconSuggester.suggestedEmoji(for: basis) {
                                emoji = suggested
                            }
                        } label: {
                            Label("Suggest", systemImage: "wand.and.stars")
                                .font(SpendWiseFont.caption.weight(.semibold))
                        }
                        .buttonStyle(.spendWiseTappable)
                        .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                }
            }

            // Photo controls — only when an uploader is wired in.
            if onUploadGroupPhoto != nil {
                HStack(spacing: SpendWiseSpacing.md) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Label(isUploadingPhoto ? "Uploading…" : "Choose photo", systemImage: "photo")
                            .font(SpendWiseFont.caption.weight(.semibold))
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                    .disabled(isUploadingPhoto)

                    if liveGroup.coverPhotoURL != nil {
                        Button("Remove photo", role: .destructive) {
                            Task { _ = await viewModel.setGroupPhotoURL(groupId: group.id, url: nil) }
                        }
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.accentOrange)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .onChange(of: photoItem) { _, item in
            guard let item, let onUploadGroupPhoto else { return }
            Task {
                isUploadingPhoto = true
                defer { isUploadingPhoto = false }
                guard let data = try? await item.loadTransferable(type: Data.self) else { return }
                #if canImport(UIKit)
                let prepared = UIImage(data: data)?
                    .spendWiseDownsampled(maxPixel: 512)
                    .jpegData(compressionQuality: 0.7) ?? data
                #else
                let prepared = data
                #endif
                if let url = try? await onUploadGroupPhoto(group.id, prepared) {
                    _ = await viewModel.setGroupPhotoURL(groupId: group.id, url: url)
                }
            }
        }
    }

    /// What the group is for — changing it re-tailors the Pulse instantly.
    /// Applies immediately (no Save needed): it's a classification, not a
    /// draft edit.
    private var kindSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            SheetSectionLabel("Group Type")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SpendWiseSpacing.sm) {
                    ForEach(SplitGroupKind.allCases) { kind in
                        let isOn = liveGroup.kind == kind
                        Button {
                            HapticFeedback.selection()
                            Task { await viewModel.setGroupKind(groupId: group.id, kind: kind) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: kind.symbol)
                                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                                Text(kind.label)
                                    .font(SpendWiseFont.caption.weight(.semibold))
                            }
                            .foregroundStyle(isOn ? SpendWiseColors.accentBlue : SpendWiseColors.textSecondary)
                            .padding(.horizontal, SpendWiseSpacing.md)
                            .padding(.vertical, 8)
                            .background(isOn ? SpendWiseColors.accentBlue.opacity(0.12) : SpendWiseColors.surface)
                            .clipShape(Capsule())
                            .overlay(
                                Capsule().strokeBorder(
                                    isOn ? SpendWiseColors.accentBlue.opacity(0.5) : SpendWiseColors.surfaceBorder,
                                    lineWidth: isOn ? 1.2 : 0.5
                                )
                            )
                        }
                        .buttonStyle(.spendWiseTappable)
                        .accessibilityLabel("\(kind.label)\(isOn ? ", selected" : "")")
                        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
                    }
                }
                .padding(.vertical, 2)
            }
            Text("Tailors the group's stats — trips get per-day burn, homes get the monthly rhythm.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var budgetSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            SheetSectionLabel("Budget (optional)")
            HStack(spacing: SpendWiseSpacing.sm) {
                Text(currencyCode)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                TextField("No budget", text: $budgetText)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background(SpendWiseColors.surface)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            Text("Track the group's spend against a target, like a trip budget. Leave blank for none.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var membersSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            SheetSectionLabel("Members")
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.md) {
                VStack(spacing: 2) {
                    ForEach(liveGroup.memberUids, id: \.self) { uid in
                        memberRow(uid)
                    }
                }
            }

            if !candidateFriends.isEmpty {
                SheetSectionLabel("Add friends")
                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.md) {
                    VStack(spacing: 2) {
                        ForEach(candidateFriends) { friend in
                            addFriendRow(friend)
                        }
                    }
                }
            }
        }
    }

    private func memberRow(_ uid: String) -> some View {
        let memberName = uid == userId ? "You" : viewModel.displayName(for: uid)
        let isOwner = uid == liveGroup.createdBy
        let canRemove = uid != userId && !isOwner
        return HStack(spacing: SpendWiseSpacing.md) {
            SplitAvatarView(name: memberName, photoURL: viewModel.photoURL(for: uid), size: 30)
            Text(memberName)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)
            Spacer()
            if isOwner {
                Text("Owner")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            } else if canRemove {
                Button {
                    busyMemberUid = uid
                    Task {
                        _ = await viewModel.removeMember(groupId: group.id, memberUid: uid)
                        busyMemberUid = nil
                    }
                } label: {
                    Image(systemName: busyMemberUid == uid ? "hourglass" : "minus.circle.fill")
                        .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentOrange)
                }
                .buttonStyle(.spendWiseTappable)
                .disabled(busyMemberUid != nil)
            }
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private func addFriendRow(_ friend: SplitFriend) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            SplitAvatarView(name: friend.displayName, photoURL: friend.photoURL, size: 30)
            Text(friend.displayName)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(1)
            Spacer()
            Button {
                busyMemberUid = friend.friendUid
                Task {
                    _ = await viewModel.addMembers(groupId: group.id, memberUids: [friend.friendUid])
                    busyMemberUid = nil
                }
            } label: {
                Image(systemName: busyMemberUid == friend.friendUid ? "hourglass" : "plus.circle.fill")
                    .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(busyMemberUid != nil)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private func saveIdentity() {
        guard !isSaving else { return }
        isSaving = true
        Task {
            _ = await viewModel.renameGroup(groupId: group.id, name: name)
            _ = await viewModel.setGroupEmoji(groupId: group.id, emoji: emoji)
            let cleaned = budgetText
                .replacingOccurrences(of: ",", with: "")
                .trimmingCharacters(in: .whitespaces)
            _ = await viewModel.setGroupBudget(groupId: group.id, budget: Decimal(string: cleaned))
            isSaving = false
            if viewModel.errorMessage == nil { dismiss() }
        }
    }
}
#endif

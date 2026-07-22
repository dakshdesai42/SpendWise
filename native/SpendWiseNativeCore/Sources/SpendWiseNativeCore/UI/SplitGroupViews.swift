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
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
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
    @Environment(\.scenePhase) private var scenePhase

    @Bindable var viewModel: SplitViewModel
    let group: SplitGroup
    let userId: String
    let currencyCode: String
    var toastManager: ToastManager?
    /// Optional uploader (groupId, jpegData → remote URL). When provided, group
    /// settings offers a "Choose photo" picker.
    var onUploadGroupPhoto: ((String, Data) async throws -> String)? = nil

    @State private var showAddExpense = false
    @State private var expandedMemberUid: String?
    /// HIERARCHY: members are metadata — the roster appears on demand.
    @State private var showMembersSection = false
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
    /// Debt between two OTHER members awaiting "mark as paid" confirmation.
    @State private var confirmingOthersDebt: SplitViewModel.OpenGroupDebt?
    /// How much of the story is rendered; grows as the reader scrolls so
    /// imported multi-month histories are fully reachable.
    @State private var visibleActivityCount = 40
    /// Hardened button contract for this screen's fallible mutations.
    @State private var actions = SplitActionRunner()
    @State private var showCloseTrip = false
    // The all-square moment plays its entrance exactly once per appearance.
    @State private var squareSealIn = false
    @State private var squareBurst = false
    @State private var squareFacesIn = false
    /// Receipt push for feed rows — owned here, outside the lazy stack.
    @State private var feedReceiptExpense: SplitExpense?
    /// Planned cost being turned into a real expense (prefills the composer).
    @State private var loggingPlannedCost: GroupPlannedCost?
    @State private var showPlannedForm = false
    @State private var plannedName = ""
    @State private var plannedAmount = ""
    @State private var plannedHasDue = false
    @State private var plannedDue = Date()
    /// The group's derived truths, rebuilt once per ledger mutation
    /// (`.task(id: viewModel.ledgerRevision)`) — never during body passes.
    @State private var cachedLedger: SplitViewModel.GroupLedgerSnapshot?
    /// Fingerprint of THIS group's ledger slice at last rebuild. Lets a
    /// global ledgerRevision bump (a change in another group) skip the
    /// rebuild when our own slice is untouched.
    @State private var cachedLedgerFingerprint: Int?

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

                        // Failed writes (settle, mark-as-paid) surface HERE,
                        // on the screen where the tap happened — the toast is
                        // a courtesy, this banner is the guarantee.
                        if let error = viewModel.errorMessage {
                            ScreenErrorBanner(error)
                        }

                        // PERFORMANCE LAW: everything below renders ONE
                        // prepared snapshot. Derivations (pulse, balances,
                        // activity, debts, statement) run once per ledger
                        // mutation via .task(id: ledgerRevision) — never
                        // inside body evaluation. First pass computes inline
                        // so there is no empty flash.
                        let ledger = cachedLedger ?? viewModel.groupLedgerSnapshot(
                            for: liveGroup, currentUid: userId, fallbackCurrency: currencyCode
                        )

                        // Kind-aware vital signs: a trip shows per-day burn,
                        // a home shows the monthly cycle. Empty groups show
                        // the roster instead.
                        if ledger.pulse.isEmpty {
                            memberAvatarRow
                        } else {
                            pulseSection(ledger.pulse)
                        }

                        let balances = ledger.balances
                        let activity = ledger.activity
                        if balances.count == 1, let only = balances.first {
                            // DE-DUP: with one counterpart the hero above IS
                            // the balance — repeating "THB 197.50" in a card
                            // adds nothing. One action row: who, why, settle.
                            singleCounterpartRow(only)
                        } else if !balances.isEmpty {
                            // One card answers "who owes who, and what do I do
                            // about it" — balances and settle actions together.
                            whoOwesWhoSection(balances)
                        } else if !activity.isEmpty, ledger.isSettled {
                            // Splitwise moment: history exists and nothing is
                            // owed by ANYONE — only then is "all square" true.
                            allSettledBanner
                        }

                        // Debts the viewer's own list can't show: between two
                        // OTHER members. Without these on screen, the group
                        // reads "square" while delete/close stay blocked.
                        if !ledger.othersDebts.isEmpty {
                            othersOweSection(ledger.othersDebts, viewerIsSquare: balances.isEmpty)
                        }

                        groupStatementSection(ledger.statement)
                        plannedCostsSection

                        groupSummarySection(ledger.summary)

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
                // Rebuild the cached snapshot on appear and after every
                // ledger mutation (revision bumps on any array change).
                .task(id: viewModel.ledgerRevision) {
                    // Per-group guard: only rebuild when OUR slice moved.
                    let fingerprint = viewModel.groupLedgerFingerprint(for: liveGroup.id)
                    guard fingerprint != cachedLedgerFingerprint || cachedLedger == nil else { return }
                    cachedLedgerFingerprint = fingerprint
                    cachedLedger = viewModel.groupLedgerSnapshot(
                        for: liveGroup, currentUid: userId, fallbackCurrency: currencyCode
                    )
                }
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
                .navigationDestination(item: $feedReceiptExpense) { expense in
                    SplitActivityRow.receiptDestination(
                        for: expense,
                        userId: userId,
                        viewModel: viewModel,
                        onEditExpense: { editingSplitExpense = $0 },
                        onDeleteExpense: { expense in
                            actions.run(
                                key: "delete-expense-\(expense.id)",
                                toast: toastManager,
                                successToast: "Bill deleted",
                                failureFallback: "Couldn't delete that bill — try again.",
                                work: { await viewModel.deleteExpense(userId: userId, expenseId: expense.id) },
                                viewModelError: { viewModel.errorMessage }
                            )
                        }
                    )
                }
                .navigationTitle(liveGroup.name)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.visible, for: .navigationBar)
                .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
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
                                if liveGroup.kind == .trip, !liveGroup.isClosed {
                                    Button {
                                        toggleTripMode()
                                    } label: {
                                        Label(
                                            TripModeStore.shared.isActive(liveGroup.id)
                                                ? "End Trip Mode"
                                                : "Start Trip Mode",
                                            systemImage: TripModeStore.shared.isActive(liveGroup.id)
                                                ? "airplane.arrival" : "airplane.departure"
                                        )
                                    }
                                }
                                #if canImport(ActivityKit)
                                if liveGroup.kind == .trip, !liveGroup.isClosed, TripLiveActivityController.isSupported {
                                    Button {
                                        toggleTripLiveActivity()
                                    } label: {
                                        Label(
                                            TripLiveActivityController.isActive(groupId: liveGroup.id)
                                                ? "Remove from Lock Screen"
                                                : "Show on Lock Screen",
                                            systemImage: "lock.iphone"
                                        )
                                    }
                                }
                                #endif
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
                .sheet(item: $loggingPlannedCost) { cost in
                    AddSplitExpenseSheet(
                        viewModel: viewModel,
                        userId: userId,
                        currencyCode: groupCurrency,
                        group: liveGroup,
                        prefill: SplitPrefill(
                            description: cost.name,
                            amount: cost.amount,
                            currency: groupCurrency
                        )
                    ) {
                        // Logged for real — the plan item retires.
                        Task { _ = await viewModel.removePlannedCost(groupId: liveGroup.id, costId: cost.id) }
                        toastManager?.show("Added to \(liveGroup.name)", style: .success)
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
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
                    // Self-heal: a group whose history shows net-wise
                    // settling (square by nets, open by pairs) adopts
                    // simplification on its own — after the settlement
                    // fetch above, so the check sees the whole history.
                    await viewModel.adoptNetSettlementIfSquare(userId: userId, groupId: liveGroup.id)
                }
                .onDisappear {
                    viewModel.stopObservingGroup(groupId: liveGroup.id)
                }
                // Detach the live Firestore listener when the app backgrounds —
                // a backgrounded screen holding an open listener burns quota
                // and battery for updates nobody's watching. Re-attach (and
                // catch up via refresh) on return to the foreground.
                .onChange(of: scenePhase) { _, phase in
                    switch phase {
                    case .background:
                        viewModel.stopObservingGroup(groupId: liveGroup.id)
                    case .active:
                        viewModel.startObservingGroup(userId: userId, group: liveGroup)
                        Task { await viewModel.refreshGroupSettlements(userId: userId, group: liveGroup) }
                    default:
                        break
                    }
                }
                .onAppear {
                    seedActivityMotionStateIfNeeded()
                }
                .onChange(of: groupActivityIDs) { _, ids in
                    handleActivityIDsChanged(ids)
                    #if canImport(ActivityKit)
                    TripLiveActivityController.syncIfActive(
                        groupId: liveGroup.id,
                        snapshot: tripActivitySnapshot()
                    )
                    #endif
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
        // ONE ENGINE, PER CURRENCY: the viewer's nets from the same debt
        // view the rows and the settled badge use. The old cross-currency
        // `groupNet` sum added ฿ and $ into one number stamped with the
        // group's currency — and judged simplified groups pairwise.
        let nets = viewModel.groupNetsByCurrency(liveGroup, currentUid: userId)

        return VStack(spacing: 6) {
            if nets.isEmpty {
                Text("All settled")
                    .font(SpendWiseFont.label)
                    .foregroundStyle(onPhoto ? .white.opacity(0.78) : SpendWiseColors.textTertiary)

                Text("✓")
                    .font(SpendWiseFont.heroAmountCompact)
                    .foregroundStyle(onPhoto ? .white : SpendWiseColors.textPrimary)
                    .contentTransition(.numericText())
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            } else {
                // Every currency gets equal hero treatment — never summed.
                ForEach(nets, id: \.currency) { entry in
                    let owed = entry.net > 0
                    let tint: Color = owed ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange
                    let code = entry.currency.isEmpty ? groupCurrency : entry.currency

                    Text(owed ? "You're owed" : "You owe")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(onPhoto ? .white.opacity(0.78) : SpendWiseColors.textTertiary)

                    Text(CurrencyFormatter.format(abs(entry.net), currencyCode: code))
                        .font(SpendWiseFont.heroAmountCompact)
                        .foregroundStyle(tint)
                        // Midnight Blue signature: money glows on the navy
                        // night (clear in light mode).
                        .spendWiseAccentGlow(
                            owed ? SpendWiseColors.moneyGlowPositive : SpendWiseColors.moneyGlowNegative,
                            radius: 18,
                            opacity: 1
                        )
                        .contentTransition(.numericText())
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                }
            }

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
    private func groupSummarySection(_ summary: GroupSummary) -> some View {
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
        let clamped = progress.sanitizedFraction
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
        // The row's OWN currency — a ฿ balance in a $ group must render as ฿.
        let rowCode = balance.currency.isEmpty ? groupCurrency : balance.currency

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
                        currencyCode: rowCode,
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

        // SIMPLIFIED GROUPS EXPLAIN THE NET. The row is an edge of the net
        // graph — "you owe \(friendName)" can exist purely because you owe
        // someone ELSE pairwise — so listing the docs between just you two
        // produces lines that don't sum to the number on screen: math that
        // reads as a bug. The honest explanation is your net position in
        // the room, which these lines reconcile to exactly.
        if liveGroup.simplifyDebts == true {
            let lines = viewModel.groupNetExplanation(
                in: liveGroup, currentUid: userId, currency: code
            )
            let net = lines.reduce(Decimal(0)) { $0 + $1.amount }
            explanationTarget = BalanceExplanationPresentation(
                friendName: friendName,
                question: question,
                subtitle: net >= 0
                    ? "Your net — the group owes you"
                    : "Your net — you owe the group",
                total: net,
                currencyCode: code,
                lines: lines,
                note: "This group simplifies debts: everyone settles their overall net with the fewest payments, so you pay (or are paid by) whoever clears the room fastest — here, \(friendName). + moves your net toward being owed; - toward owing."
            )
            return
        }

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
        // Settle in the TRANSFER's currency: suggestions are per-currency
        // rows now, and a ฿ suggestion recorded as $ would clear the wrong
        // ledger (or none) while inventing a new debt.
        let transferCode = transfer.currency.isEmpty ? groupCurrency : transfer.currency

        return HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: youPay ? "arrow.up.right.circle.fill" : "arrow.down.left.circle.fill")
                .font(SpendWiseFont.scaled(size: 20, weight: .semibold))
                .foregroundStyle(youPay ? SpendWiseColors.accentOrange : SpendWiseColors.accentGreen)

            Text(youPay ? "Pay \(name)" : "\(name) pays you")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)

            Spacer()

            Text(CurrencyFormatter.format(transfer.amount, currencyCode: transferCode))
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
                        currency: transferCode,
                        groupId: liveGroup.id
                    )
                    settlingUid = nil
                    if success {
                        HapticFeedback.success()
                        // POST-WRITE TRUTH: read what's still open between
                        // these two from the recomputed ledger — the balance
                        // may have shifted (live listener, concurrent bill)
                        // between tap and write, so "settled up" must be
                        // observed, never asserted. Same-currency only: an
                        // open ฿ line must not veto "settled up" for the $
                        // payment that just cleared.
                        let residual = viewModel.openDebts(in: liveGroup).first {
                            $0.currency == transferCode
                                && (($0.fromUid == transfer.fromUid && $0.toUid == transfer.toUid)
                                    || ($0.fromUid == transfer.toUid && $0.toUid == transfer.fromUid))
                        }
                        let outcome: String
                        if let residual {
                            let residualText = CurrencyFormatter.format(residual.amount, currencyCode: residual.currency)
                            outcome = residual.fromUid == userId
                                ? "You still owe \(residualText)"
                                : "\(name) still owes you \(residualText)"
                        } else {
                            outcome = "You're now settled up"
                        }
                        presentSettlementReceipt(
                            fromName: youPay ? "You" : name,
                            toName: youPay ? name : "you",
                            fromPhotoURL: viewModel.photoURL(for: transfer.fromUid),
                            toPhotoURL: viewModel.photoURL(for: transfer.toUid),
                            amount: transfer.amount,
                            currencyCode: transferCode,
                            context: "Cleared in \(liveGroup.name)",
                            outcome: outcome,
                            isPartial: residual != nil
                        )
                    } else {
                        // SILENCE IS A LIE: a failed settle must say so where
                        // the tap happened, not vanish into a spinner reset.
                        HapticFeedback.error()
                        toastManager?.show(
                            viewModel.errorMessage ?? "Couldn't record that payment. Try again.",
                            style: .error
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

                // Isolated ticker: only this tiny view re-renders on each
                // rotation — the 3.4s timer used to invalidate the WHOLE
                // group screen (all 40 feed cards + the balance math).
                ComposerGhostText(kind: liveGroup.kind)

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
            .glassEffect(.regular, in: .capsule)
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

            // LAZY: 40 paper cards built up-front was the stutter — now
            // each card renders only as it scrolls into view.
            LazyVStack(spacing: SpendWiseSpacing.md) {
                // One date voice: every card wears its own date leaf, so the
                // old day-chip separators had become the same date said twice.
                ForEach(Array(items.prefix(visibleActivityCount))) { item in
                    SplitActivityRow(
                        item: item,
                        userId: userId,
                        viewModel: viewModel,
                        showGroupContext: false,
                        onDeleteExpense: { expense in
                            actions.run(
                                key: "delete-expense-\(expense.id)",
                                toast: toastManager,
                                successToast: "Bill deleted",
                                failureFallback: "Couldn't delete that bill — try again.",
                                work: { await viewModel.deleteExpense(userId: userId, expenseId: expense.id) },
                                viewModelError: { viewModel.errorMessage }
                            )
                        },
                        onEditExpense: { expense in
                            editingSplitExpense = expense
                        },
                        isLanding: landingActivityID == item.id,
                        onOpenReceipt: { feedReceiptExpense = $0 },
                        onDeletePayment: { payment in
                            actions.run(
                                key: "delete-payment-\(payment.id)",
                                toast: toastManager,
                                successToast: "Payment removed",
                                failureFallback: "Couldn't remove that payment — try again.",
                                work: { await viewModel.deleteSettlement(userId: userId, settlementId: payment.id) },
                                viewModelError: { viewModel.errorMessage }
                            )
                        }
                    )
                    .id(item.id)
                    // Motion grammar: bills FOLD in, settlements STAMP in.
                    .transition(NativeSplitView.momentTransition(for: item))
                }

                // THE WHOLE STORY, not the first chapter: an imported trip
                // carries months of history, and a hard cap of 40 made it
                // look like the import stopped at a certain date. Reaching
                // the last rendered card quietly unlocks the next page —
                // still lazy, so long histories never cost a slow first frame.
                if items.count > visibleActivityCount {
                    Color.clear
                        .frame(height: 1)
                        .onAppear {
                            visibleActivityCount = min(items.count, visibleActivityCount + 40)
                        }
                    Text("Loading earlier…")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, SpendWiseSpacing.sm)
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
    /// Open debts between two OTHER members — with a scribe's "mark paid"
    /// so anyone can record the cash that changed hands and finish the group.
    private func othersOweSection(
        _ debts: [SplitViewModel.OpenGroupDebt],
        viewerIsSquare: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text("Between others")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .padding(.leading, 4)

            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(spacing: 0) {
                    ForEach(debts) { debt in
                        HStack(spacing: SpendWiseSpacing.md) {
                            SplitAvatarView(
                                name: viewModel.displayName(for: debt.fromUid, currentUserId: userId),
                                photoURL: viewModel.photoURL(for: debt.fromUid),
                                size: 30
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(firstName(viewModel.displayName(for: debt.fromUid, currentUserId: userId))) owes \(firstName(viewModel.displayName(for: debt.toUid, currentUserId: userId)))")
                                    .font(SpendWiseFont.callout)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Text(CurrencyFormatter.format(debt.amount, currencyCode: debt.currency))
                                    .font(SpendWiseFont.moneyCaption)
                                    .foregroundStyle(SpendWiseColors.accentOrange)
                            }
                            Spacer(minLength: SpendWiseSpacing.md)
                            Button("Mark paid") {
                                HapticFeedback.light()
                                confirmingOthersDebt = debt
                            }
                            .font(SpendWiseFont.caption.weight(.semibold))
                            .foregroundStyle(SpendWiseColors.accentBlue)
                            .buttonStyle(.spendWiseTappable)
                        }
                        .padding(.vertical, SpendWiseSpacing.sm)
                        if debt.id != debts.last?.id {
                            Divider().overlay(SpendWiseColors.separator).padding(.leading, 42)
                        }
                    }
                }
            }

            Text(viewerIsSquare
                ? "Your side is square — the group can close once these hit zero."
                : "The group can close once every line hits zero.")
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textTertiary)
        }
        .alert(
            "Record this payment?",
            isPresented: Binding(
                get: { confirmingOthersDebt != nil },
                set: { if !$0 { confirmingOthersDebt = nil } }
            ),
            presenting: confirmingOthersDebt
        ) { debt in
            Button("Mark as paid") {
                let recorded = debt
                confirmingOthersDebt = nil
                Task {
                    // Re-derive at record time: another member may have
                    // settled (or partially settled) this while the alert
                    // was up. Record the CURRENT amount, or nothing.
                    guard let fresh = viewModel.openDebts(in: liveGroup)
                        .first(where: { $0.id == recorded.id }) else {
                        viewModel.presentGuardMessage("That balance is already settled.")
                        return
                    }
                    let success = await viewModel.recordSettlement(
                        userId: userId,
                        fromUid: fresh.fromUid,
                        toUid: fresh.toUid,
                        amount: fresh.amount,
                        currency: fresh.currency,
                        groupId: liveGroup.id
                    )
                    // SILENCE IS A LIE: a rejected "mark as paid" must say
                    // so — otherwise the row just sits there, still owed.
                    if !success {
                        HapticFeedback.error()
                        toastManager?.show(
                            viewModel.errorMessage ?? "Couldn't record that payment. Try again.",
                            style: .error
                        )
                    }
                }
            }
            Button("Cancel", role: .cancel) { confirmingOthersDebt = nil }
        } message: { debt in
            Text("This records that \(firstName(viewModel.displayName(for: debt.fromUid, currentUserId: userId))) paid \(firstName(viewModel.displayName(for: debt.toUid, currentUserId: userId))) \(CurrencyFormatter.format(debt.amount, currencyCode: debt.currency)) outside the app. Both will see it in the feed.")
        }
    }

    private var allSettledBanner: some View {
        GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.xl) {
            VStack(spacing: SpendWiseSpacing.md) {
                // The seal, stamped: a single soft burst blooms behind it as
                // it springs in — the emotional payoff, played once, calmly.
                ZStack {
                    Circle()
                        .fill(SpendWiseColors.accentGreen.opacity(0.18))
                        .frame(width: 64, height: 64)
                        .scaleEffect(squareBurst ? 1.9 : 0.5)
                        .opacity(squareBurst ? 0 : 0.9)
                    Image(systemName: "checkmark.seal.fill")
                        .font(SpendWiseFont.scaled(size: 34, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.accentGreen)
                        .shadow(color: SpendWiseColors.accentGreen.opacity(0.35), radius: 10)
                        .scaleEffect(squareSealIn ? 1 : 0.4)
                        .rotationEffect(.degrees(squareSealIn ? 0 : -18))
                }

                Text("All square")
                    .font(SpendWiseFont.subheadline)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .opacity(squareSealIn ? 1 : 0)

                Text("Nobody owes anything in \(liveGroup.name).")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .opacity(squareSealIn ? 1 : 0)

                // The group photo: everyone who's square with each other,
                // sliding together as the moment lands.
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
                .scaleEffect(squareFacesIn ? 1 : 0.85)
                .opacity(squareFacesIn ? 1 : 0)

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
        .onAppear { playSquareCelebration() }
        .onDisappear {
            squareSealIn = false; squareBurst = false; squareFacesIn = false
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("All square. Nobody owes anything in \(liveGroup.name).")
    }

    /// The finish-line entrance: seal springs, a single burst blooms, faces
    /// slide together, one success haptic. Respects Reduce Motion (shows the
    /// end state instantly). Plays once per appearance.
    private func playSquareCelebration() {
        guard !squareSealIn else { return }
        #if canImport(UIKit)
        if UIAccessibility.isReduceMotionEnabled {
            squareSealIn = true; squareFacesIn = true
            return
        }
        #endif
        HapticFeedback.success()
        withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) {
            squareSealIn = true
        }
        withAnimation(.easeOut(duration: 0.7)) {
            squareBurst = true
        }
        withAnimation(.spring(response: 0.55, dampingFraction: 0.7).delay(0.12)) {
            squareFacesIn = true
        }
    }

    // MARK: - Trip Mode

    /// One switch, the whole experience: Home grows the trip pulse, the add
    /// flow offers this group first, and the Lock Screen card starts
    /// automatically. Ending reverses all of it.
    private func toggleTripMode() {
        HapticFeedback.medium()
        if TripModeStore.shared.isActive(liveGroup.id) {
            TripModeStore.shared.setActive(nil)
            #if canImport(ActivityKit)
            TripLiveActivityController.end(groupId: liveGroup.id)
            #endif
            toastManager?.show("Trip Mode ended", style: .info)
        } else {
            TripModeStore.shared.setActive(liveGroup.id)
            #if canImport(ActivityKit)
            if TripLiveActivityController.isSupported {
                TripLiveActivityController.start(
                    groupId: liveGroup.id,
                    groupName: liveGroup.name,
                    coverEmoji: liveGroup.coverEmoji,
                    kindSymbol: liveGroup.kind.symbol,
                    snapshot: tripActivitySnapshot()
                )
            }
            #endif
            toastManager?.show("Trip Mode on — \(liveGroup.name) is front and center", style: .success)
        }
    }

    // MARK: - Trip Live Activity

    #if canImport(ActivityKit)
    private func tripActivitySnapshot() -> TripLiveActivityController.Snapshot {
        let summary = GroupSummaryCalculator.summarize(
            group: liveGroup, expenses: viewModel.expenses, fallbackCurrency: currencyCode
        )
        // The Lock Screen card speaks ONE currency (the group's). Your net
        // is that currency's bucket from the ONE engine — never a
        // cross-currency sum beside a group-currency total.
        let yourNet = viewModel.groupNetsByCurrency(liveGroup, currentUid: userId)
            .first { $0.currency == summary.currencyCode }?.net ?? 0
        return TripLiveActivityController.Snapshot(
            totalSpent: summary.totalSpent,
            yourNet: yourNet,
            currencyCode: summary.currencyCode,
            billCount: viewModel.groupExpenses(liveGroup).count
        )
    }

    private func toggleTripLiveActivity() {
        HapticFeedback.light()
        if TripLiveActivityController.isActive(groupId: liveGroup.id) {
            TripLiveActivityController.end(groupId: liveGroup.id)
            toastManager?.show("Removed from Lock Screen", style: .info)
        } else {
            TripLiveActivityController.start(
                groupId: liveGroup.id,
                groupName: liveGroup.name,
                coverEmoji: liveGroup.coverEmoji,
                kindSymbol: liveGroup.kind.symbol,
                snapshot: tripActivitySnapshot()
            )
            toastManager?.show("Trip pinned to your Lock Screen", style: .success)
        }
    }
    #endif

    // MARK: - The statement (operating picture)

    /// Five ledger lines that tell the group where it stands: budget,
    /// committed, paid, still expected, unsettled. Receipt language —
    /// dotted leaders, money right — because this IS the group's receipt.
    @ViewBuilder
    private func groupStatementSection(_ statement: GroupStatement) -> some View {
        if statement.paid > 0 || statement.stillExpected > 0 || statement.budget != nil {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                SectionHeader("The Statement")

                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: SpendWiseSpacing.sm) {
                        if let budget = statement.budget {
                            statementLine("Budget", amount: budget, code: statement.currencyCode)
                        }
                        if statement.stillExpected > 0 {
                            statementLine("Committed", amount: statement.committed, code: statement.currencyCode,
                                          tint: statementCommittedTint(statement))
                        }
                        statementLine("Paid", amount: statement.paid, code: statement.currencyCode)
                        if statement.stillExpected > 0 {
                            statementLine("Still expected", amount: statement.stillExpected, code: statement.currencyCode,
                                          tint: SpendWiseColors.textSecondary)
                        }
                        if statement.unsettled > 0 {
                            Divider().overlay(SpendWiseColors.separator)
                            statementLine("Unsettled between members", amount: statement.unsettled,
                                          code: statement.currencyCode, tint: SpendWiseColors.accentOrange)
                        }
                        if let headroom = statement.budgetHeadroom {
                            Divider().overlay(SpendWiseColors.separator)
                            statementLine(
                                headroom >= 0 ? "Headroom" : "Over plan",
                                amount: abs(headroom),
                                code: statement.currencyCode,
                                tint: headroom >= 0 ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange
                            )
                        }
                    }
                }
            }
        }
    }

    private func statementLine(
        _ label: String,
        amount: Decimal,
        code: String,
        tint: Color = SpendWiseColors.textPrimary
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: SpendWiseSpacing.sm) {
            Text(label)
                .font(SpendWiseFont.caption)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .lineLimit(1)
            DottedLeader()
            Text(CurrencyFormatter.format(amount, currencyCode: code))
                .font(SpendWiseFont.moneyCallout)
                .foregroundStyle(tint)
                .lineLimit(1)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }

    private func statementCommittedTint(_ statement: GroupStatement) -> Color {
        guard let budget = statement.budget else { return SpendWiseColors.textPrimary }
        return statement.committed > budget ? SpendWiseColors.accentOrange : SpendWiseColors.textPrimary
    }

    // MARK: - Planned costs

    /// Costs the group knows are coming. "Log" converts one into a real
    /// shared expense with the composer prefilled; the plan item retires
    /// when it saves.
    @ViewBuilder
    private var plannedCostsSection: some View {
        let costs = (liveGroup.plannedCosts ?? []).sorted {
            ($0.dueDate ?? .distantFuture) < ($1.dueDate ?? .distantFuture)
        }
        if !costs.isEmpty || showPlannedForm || !liveGroup.isClosed {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
                HStack(spacing: SpendWiseSpacing.sm) {
                    Text("Planned")
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    if !costs.isEmpty {
                        Text("\(costs.count)")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                    Spacer(minLength: 0)
                    if !liveGroup.isClosed {
                        Button {
                            HapticFeedback.light()
                            withAnimation(SpendWiseAnimation.snappy) { showPlannedForm.toggle() }
                        } label: {
                            Image(systemName: showPlannedForm ? "xmark.circle.fill" : "plus.circle.fill")
                                .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.accentBlue)
                                .minTouchTarget()
                        }
                        .buttonStyle(.spendWiseTappable)
                        .accessibilityLabel(showPlannedForm ? "Close planned cost form" : "Add planned cost")
                    }
                }

                if costs.isEmpty, !showPlannedForm {
                    Text("Hotel balance, the boat day — costs you know are coming shape the statement before they're paid.")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(costs.enumerated()), id: \.element.id) { index, cost in
                            if index > 0 {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                            plannedRow(cost)
                        }
                    }
                }

                if showPlannedForm {
                    plannedForm
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
    }

    private func plannedRow(_ cost: GroupPlannedCost) -> some View {
        let overdue = cost.dueDate.map { $0 < Calendar.current.startOfDay(for: Date()) } ?? false
        return HStack(spacing: SpendWiseSpacing.md) {
            VStack(alignment: .leading, spacing: 1) {
                Text(cost.name)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                if let due = cost.dueDate {
                    Text(overdue ? "was due \(due.formatted(.dateTime.month(.abbreviated).day()))"
                                 : "due \(due.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(overdue ? SpendWiseColors.accentOrange : SpendWiseColors.textTertiary)
                }
            }

            Spacer(minLength: SpendWiseSpacing.md)

            Text(CurrencyFormatter.format(cost.amount, currencyCode: groupCurrency))
                .font(SpendWiseFont.moneyCaption)
                .foregroundStyle(SpendWiseColors.textPrimary)

            if !liveGroup.isClosed {
                Button {
                    HapticFeedback.light()
                    loggingPlannedCost = cost
                } label: {
                    Text("Log")
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .padding(.horizontal, SpendWiseSpacing.md)
                        .padding(.vertical, 5)
                        .background(SpendWiseColors.blueSelectedSurface)
                        .clipShape(Capsule())
                        .minTouchTarget()
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Log \(cost.name) as an expense")

                Button {
                    HapticFeedback.light()
                    actions.run(
                        key: "remove-planned-\(cost.id)",
                        toast: toastManager,
                        successToast: "Planned cost removed",
                        failureFallback: "Couldn't remove that planned cost — try again.",
                        work: { await viewModel.removePlannedCost(groupId: liveGroup.id, costId: cost.id) },
                        viewModelError: { viewModel.errorMessage }
                    )
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(SpendWiseFont.scaled(size: 15))
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .minTouchTarget()
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Remove \(cost.name)")
            }
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private var plannedForm: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            HStack(spacing: SpendWiseSpacing.md) {
                TextField("Name — e.g. Hotel balance", text: $plannedName)
                    .font(SpendWiseFont.body)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(SpendWiseColors.accentBlue)

                TextField("0", text: $plannedAmount)
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .tint(SpendWiseColors.accentBlue)
                    .frame(width: 92)
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, 12)
            .background(SpendWiseColors.surface)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))

            HStack(spacing: SpendWiseSpacing.md) {
                Toggle(isOn: $plannedHasDue.animation(SpendWiseAnimation.snappy)) {
                    Text("Due date")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                .toggleStyle(.switch)
                .tint(SpendWiseColors.buttonBlue)
                .fixedSize()

                if plannedHasDue {
                    DatePicker("", selection: $plannedDue, in: Date()..., displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .labelsHidden()
                        .tint(SpendWiseColors.accentBlue)
                }

                Spacer(minLength: 0)

                Button {
                    addPlannedDraft()
                } label: {
                    Text("Add")
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .foregroundStyle(canAddPlanned ? .white : SpendWiseColors.textTertiary)
                        .padding(.horizontal, SpendWiseSpacing.lg)
                        .padding(.vertical, 8)
                        .background(canAddPlanned ? SpendWiseColors.buttonBlue : SpendWiseColors.surfaceActive)
                        .clipShape(Capsule())
                        .minTouchTarget()
                }
                .buttonStyle(.spendWiseTappable)
                .disabled(!canAddPlanned)
                .accessibilityLabel("Add planned cost")
            }
        }
    }

    private var canAddPlanned: Bool {
        !plannedName.trimmingCharacters(in: .whitespaces).isEmpty
            && (Decimal(moneyInput: plannedAmount) ?? 0) > 0
    }

    private func addPlannedDraft() {
        guard let amount = Decimal(moneyInput: plannedAmount), amount > 0 else { return }
        HapticFeedback.success()
        let due = plannedHasDue ? plannedDue : nil
        Task {
            _ = await viewModel.addPlannedCost(
                userId: userId, groupId: liveGroup.id,
                name: plannedName, amount: amount, dueDate: due
            )
        }
        plannedName = ""
        plannedAmount = ""
        plannedHasDue = false
        withAnimation(SpendWiseAnimation.snappy) { showPlannedForm = false }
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
                    actions.run(
                        key: "reopen-\(liveGroup.id)",
                        toast: toastManager,
                        successToast: "Trip reopened",
                        failureFallback: "Couldn't reopen the trip — try again.",
                        work: { await viewModel.reopenGroup(userId: userId, groupId: liveGroup.id) },
                        viewModelError: { viewModel.errorMessage }
                    )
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

// MARK: - Composer ghost ticker
//
// The rotating "Dinner 1,200…" example, isolated so its timer invalidates
// ONLY this label — never the group screen around it.
private struct ComposerGhostText: View {
    let kind: SplitGroupKind
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0

    private var examples: [String] {
        switch kind {
        case .trip: return ["Dinner 1,200", "Taxi 350", "Hotel 4,500"]
        case .home: return ["Groceries 800", "Wifi 999", "Electricity 1,450"]
        case .couple: return ["Dinner 1,200", "Movie 500", "Groceries 700"]
        case .event: return ["Tickets 750", "Decorations 900", "Cake 450"]
        case .other: return ["Dinner 1,200", "Cab 300", "Snacks 250"]
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: kind.symbol)
                .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text("\(examples[index % examples.count])…")
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .lineLimit(1)
                .id(index)
                .transition(.opacity)
        }
        .task(id: kind) {
            guard !reduceMotion,
                  !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
            // A placeholder hint doesn't need to cycle forever — a few
            // rotations shows the idea, then it rests. An infinite idle
            // timer is pure background heat for a decorative touch.
            var cycles = 0
            while !Task.isCancelled, cycles < examples.count * 2 {
                try? await Task.sleep(nanoseconds: 3_400_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(SpendWiseAnimation.standard) {
                    index += 1
                }
                cycles += 1
            }
        }
    }
}

// MARK: - Group Settings sheet

/// Rename, set an emoji + budget, and manage the roster. Removing a member is
/// blocked by the view model while they still owe or are owed in the group.
struct GroupSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss

    // Plain `let`, not `@Bindable`: this sheet never uses `$viewModel.x`
    // (all bindings are manual Binding(get:set:)). @Observable still drives
    // re-renders on read. Dropping @Bindable also removes the dynamicMember
    // subscript whose ambiguity was collapsing the type-checker across the
    // whole sheet ("unable to type-check in reasonable time").
    let viewModel: SplitViewModel
    let group: SplitGroup
    let userId: String
    let currencyCode: String
    var onUploadGroupPhoto: ((String, Data) async throws -> String)? = nil

    @State private var name = ""
    @State private var emoji = ""
    @State private var budgetText = ""
    @State private var hasTripDates = false
    @State private var tripStart = Date()
    @State private var tripEnd = Date()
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

    // Inline editors fold open beneath their rows.
    @State private var editingBudget = false
    @State private var editingDates = false
    @FocusState private var nameFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: SpendWiseLayout.sectionGap) {
                    identityHero
                    planCard
                    preferencesCard
                    membersSection
                    if let error = viewModel.errorMessage {
                        ScreenErrorBanner(error)
                    }
                }
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.md)
                .padding(.bottom, SpendWiseSpacing.xxl)
            }
            .scrollDismissesKeyboard(.interactively)
            .spendWiseScreenBackground()
            .navigationTitle("Group Settings")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Saving…" : "Done") {
                        saveIdentity()
                    }
                    .foregroundStyle(SpendWiseColors.accentBlue)
                    .disabled(isSaving)
                }
            }
            .onAppear {
                name = liveGroup.name
                emoji = liveGroup.coverEmoji ?? ""
                budgetText = liveGroup.budget.map { NSDecimalNumber(decimal: $0).stringValue } ?? ""
                hasTripDates = liveGroup.startDate != nil
                tripStart = liveGroup.startDate ?? Date()
                tripEnd = liveGroup.endDate ?? liveGroup.startDate ?? Date()
            }
        }
    }

    // MARK: - Identity hero
    //
    // The group as a person would appear: its face, its name, what it is.
    // One edit menu on the face; the name edits in place.

    // Split into typed sub-views: one 126-line VStack overwhelmed the
    // Swift type-checker ("unable to type-check in reasonable time").
    private var identityHero: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            heroIconMenu
            heroPhotoPicker
            heroNameBlock
            heroKindChips
        }
        .frame(maxWidth: .infinity)
        .onChange(of: photoItem) { _, item in
            handlePickedPhoto(item)
        }
    }

    private var heroIconMenu: some View {
        Menu {
            Button {
                let basis = name.isEmpty ? liveGroup.name : name
                if let suggested = GroupIconSuggester.suggestedEmoji(for: basis) {
                    emoji = suggested
                    HapticFeedback.selection()
                }
            } label: {
                Label("Suggest an emoji", systemImage: "wand.and.stars")
            }
            if liveGroup.coverPhotoURL != nil {
                Button(role: .destructive) {
                    Task { _ = await viewModel.setGroupPhotoURL(groupId: group.id, url: nil) }
                } label: {
                    Label("Remove photo", systemImage: "trash")
                }
            }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                GroupIconView(group: previewGroup, size: 84)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 5)

                // The edit badge — the universal "this is changeable".
                Image(systemName: "pencil")
                    .font(SpendWiseFont.scaled(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(SpendWiseColors.buttonBlue))
                    .overlay(Circle().strokeBorder(SpendWiseColors.background, lineWidth: 2))
                    .offset(x: 4, y: 4)
            }
        }
        .accessibilityLabel("Change group icon")
    }

    @ViewBuilder
    private var heroPhotoPicker: some View {
        // Photo picking rides the same hero (no separate row).
        if onUploadGroupPhoto != nil {
            PhotosPicker(selection: $photoItem, matching: .images) {
                Text(isUploadingPhoto ? "Uploading…" : "Choose photo")
                    .font(SpendWiseFont.caption.weight(.semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)
            }
            .disabled(isUploadingPhoto)
        }
    }

    private var heroNameBlock: some View {
        VStack(spacing: 4) {
            TextField("Group name", text: $name)
                .font(SpendWiseFont.title2)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .multilineTextAlignment(.center)
                .focused($nameFocused)
                .submitLabel(.done)
                .onSubmit { saveIdentity(stayOpen: true) }
                .tint(SpendWiseColors.accentBlue)

            HStack(spacing: 5) {
                TextField("emoji", text: $emoji, prompt: Text("＋ emoji").font(SpendWiseFont.label))
                    .multilineTextAlignment(.center)
                    .font(SpendWiseFont.scaled(size: 16))
                    .frame(width: 64)
                    .onChange(of: emoji) { _, newValue in
                        if newValue.count > 1, let first = newValue.first { emoji = String(first) }
                    }
                Text("·")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                Text(heroMetaLine)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
        }
    }

    private var heroMetaLine: String {
        let count = liveGroup.memberUids.count
        let since = liveGroup.createdAt.formatted(.dateTime.month(.abbreviated).year())
        return "\(count) members · since \(since)"
    }

    private var heroKindChips: some View {
        // Kind chips — centered, part of identity ("what this group IS").
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SpendWiseSpacing.sm) {
                ForEach(SplitGroupKind.allCases) { kind in
                    heroKindChip(kind)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 2)
        }
    }

    private func heroKindChip(_ kind: SplitGroupKind) -> some View {
        let isOn = liveGroup.kind == kind
        return Button {
            HapticFeedback.selection()
            Task { await viewModel.setGroupKind(groupId: group.id, kind: kind) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: kind.symbol)
                    .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                Text(kind.label)
                    .font(SpendWiseFont.caption.weight(.semibold))
            }
            .foregroundStyle(isOn ? Color.white : SpendWiseColors.textSecondary)
            .padding(.horizontal, SpendWiseSpacing.md)
            .padding(.vertical, 8)
            .background(isOn ? SpendWiseColors.buttonBlue : SpendWiseColors.surface)
            .clipShape(Capsule())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("\(kind.label)\(isOn ? ", selected" : "")")
        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
    }

    private func handlePickedPhoto(_ item: PhotosPickerItem?) {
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

    // MARK: - Plan card (budget + dates as rows)

    // Rows extracted into typed helpers: the generic settingsCard closure +
    // inline Binding(get:set:) + conditional editors together blew the Swift
    // type-checker's budget. Each piece now type-checks on its own.
    private var planCard: some View {
        settingsCard("Plan") {
            budgetRow
            budgetEditor
            Divider().overlay(SpendWiseColors.separator).padding(.leading, 44)
            datesRow
            datesEditor
        }
    }

    private var budgetValue: String {
        liveGroup.budget.map { CurrencyFormatter.format($0, currencyCode: currencyCode) } ?? "None"
    }

    private var budgetRow: some View {
        settingRow(
            icon: "chart.pie.fill",
            tint: SpendWiseColors.accentBlue,
            title: "Budget",
            value: budgetValue,
            isExpanded: editingBudget
        ) {
            withAnimation(SpendWiseAnimation.snappy) {
                if editingBudget { saveIdentity(stayOpen: true) }
                editingBudget.toggle()
            }
        }
    }

    @ViewBuilder
    private var budgetEditor: some View {
        if editingBudget {
            HStack(spacing: SpendWiseSpacing.sm) {
                Text(currencyCode)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                TextField("No budget", text: $budgetText)
                    #if os(iOS)
                    .keyboardType(.decimalPad)
                    #endif
                    .font(SpendWiseFont.moneyCallout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .tint(SpendWiseColors.accentBlue)
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, 10)
            .background(SpendWiseColors.surfaceHover)
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.sm, style: .continuous))
            .padding(.leading, 44)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private var datesValue: String {
        guard hasTripDates else { return "None" }
        let start = tripStart.formatted(.dateTime.month(.abbreviated).day())
        let end = tripEnd.formatted(.dateTime.month(.abbreviated).day())
        return "\(start) – \(end)"
    }

    private var datesRow: some View {
        settingRow(
            icon: "calendar",
            tint: SpendWiseColors.accentCyan,
            title: "Dates",
            value: datesValue,
            isExpanded: editingDates
        ) {
            withAnimation(SpendWiseAnimation.snappy) {
                if editingDates { saveIdentity(stayOpen: true) }
                editingDates.toggle()
            }
        }
    }

    @ViewBuilder
    private var datesEditor: some View {
        if editingDates {
            VStack(spacing: SpendWiseSpacing.sm) {
                Toggle(isOn: $hasTripDates.animation(SpendWiseAnimation.snappy)) {
                    Text("Set a start and end")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                .tint(SpendWiseColors.buttonBlue)

                if hasTripDates {
                    DatePicker("Start", selection: $tripStart, displayedComponents: .date)
                        .font(SpendWiseFont.caption)
                    DatePicker("End", selection: $tripEnd, in: tripStart..., displayedComponents: .date)
                        .font(SpendWiseFont.caption)
                }
            }
            .tint(SpendWiseColors.accentBlue)
            .padding(.leading, 44)
            .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    // MARK: - Preferences card

    private var preferencesCard: some View {
        settingsCard("Preferences") {
            simplifyRow
            Divider().overlay(SpendWiseColors.separator).padding(.leading, 44)
            muteRow
            Divider().overlay(SpendWiseColors.separator).padding(.leading, 44)
            inviteRow
        }
    }

    private var simplifyBinding: Binding<Bool> {
        Binding(
            get: { liveGroup.simplifyDebts == true },
            set: { enabled in
                HapticFeedback.selection()
                Task { _ = await viewModel.setSimplifyDebts(groupId: group.id, enabled: enabled) }
            }
        )
    }

    private var simplifyRow: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            settingIcon("arrow.triangle.branch", tint: SpendWiseColors.accentCyan)
            VStack(alignment: .leading, spacing: 1) {
                Text("Simplify group debts")
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text("Fewest payments settle everyone")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            Spacer(minLength: SpendWiseSpacing.md)
            Toggle("", isOn: simplifyBinding)
                .labelsHidden()
                .tint(SpendWiseColors.buttonBlue)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private var muteBinding: Binding<Bool> {
        Binding(
            get: { viewModel.isGroupMuted(group.id) },
            set: { muted in
                HapticFeedback.selection()
                Task { await viewModel.setGroupMuted(userId: userId, groupId: group.id, muted: muted) }
            }
        )
    }

    private var muteRow: some View {
        HStack(spacing: SpendWiseSpacing.md) {
            settingIcon("bell.slash.fill", tint: SpendWiseColors.accentOrange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Mute notifications")
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text("No pushes from this group")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            Spacer(minLength: SpendWiseSpacing.md)
            Toggle("", isOn: muteBinding)
                .labelsHidden()
                .tint(SpendWiseColors.buttonBlue)
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    private var inviteRow: some View {
        ShareLink(
            item: URL(string: "spendwise://add-friend/\(userId)")!,
            message: Text("Join me on SpendWise so we can split \(liveGroup.name) — tap the link with the app installed.")
        ) {
            HStack(spacing: SpendWiseSpacing.md) {
                settingIcon("link", tint: SpendWiseColors.accentGreen)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Invite via link")
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                    Text("Sends you a friend request first")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
                Spacer(minLength: SpendWiseSpacing.md)
                Image(systemName: "square.and.arrow.up")
                    .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .padding(.vertical, SpendWiseSpacing.sm)
            .contentShape(Rectangle())
        }
        .simultaneousGesture(TapGesture().onEnded { HapticFeedback.light() })
    }

    // MARK: - Card scaffolding (the mature settings grammar)

    private func settingsCard<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.sm) {
            Text(title)
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .padding(.leading, 4)
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: 0) {
                    content()
                }
            }
        }
    }

    private func settingIcon(_ symbol: String, tint: Color) -> some View {
        Image(systemName: symbol)
            .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(tint.opacity(0.13))
            .clipShape(Circle())
    }

    /// Value row that folds an editor open beneath it.
    private func settingRow(
        icon: String,
        tint: Color,
        title: String,
        value: String,
        isExpanded: Bool,
        onTap: @escaping () -> Void
    ) -> some View {
        Button {
            HapticFeedback.light()
            onTap()
        } label: {
            HStack(spacing: SpendWiseSpacing.md) {
                settingIcon(icon, tint: tint)
                Text(title)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Spacer(minLength: SpendWiseSpacing.md)
                Text(value)
                    .font(SpendWiseFont.moneyCaption)
                    .foregroundStyle(value == "None" ? SpendWiseColors.textTertiary : SpendWiseColors.textPrimary)
                Image(systemName: "chevron.down")
                    .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .rotationEffect(.degrees(isExpanded ? 180 : 0))
            }
            .padding(.vertical, SpendWiseSpacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityHint(isExpanded ? "Closes the editor" : "Opens the editor")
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

    private func saveIdentity(stayOpen: Bool = false) {
        guard !isSaving else { return }
        isSaving = true
        Task {
            _ = await viewModel.renameGroup(groupId: group.id, name: name)
            _ = await viewModel.setGroupEmoji(groupId: group.id, emoji: emoji)
            // Locale-aware: "12,50" is a decimal, not 1250.
            _ = await viewModel.setGroupBudget(groupId: group.id, budget: Decimal(moneyInput: budgetText))
            _ = await viewModel.updateTripDates(
                groupId: group.id,
                start: hasTripDates ? tripStart : nil,
                end: hasTripDates ? tripEnd : nil
            )
            isSaving = false
            if viewModel.errorMessage == nil, !stayOpen { dismiss() }
        }
    }
}
#endif

#if canImport(SwiftUI)
import SwiftUI

// MARK: - NativeSplitView
//
// Splitwise-style shared expenses: friends, balances, settle-up suggestions,
// and the shared-expense history. Reads/writes the same Firestore schema as
// the web app's Split page, so balances stay consistent across platforms.

public struct NativeSplitView: View {
    @Bindable private var viewModel: SplitViewModel
    private let userId: String
    private let currencyCode: String
    private let toastManager: ToastManager?
    /// Uploads a group cover photo (groupId, jpegData) → remote URL. nil hides
    /// the group photo picker.
    private let onUploadGroupPhoto: ((String, Data) async throws -> String)?

    /// One page, no lenses: status → what needs you → groups → friends →
    /// recent. The full activity feed is a pushed screen, not a tab.
    @State private var showAllActivity = false
    /// Rendered slice of the activity feed; grows on scroll so imported
    /// histories are fully reachable.
    @State private var visibleFeedCount = 30
    /// Duplicate-payment cluster awaiting removal confirmation.
    @State private var confirmingDuplicateCluster: SplitViewModel.DuplicatePaymentCluster?
    /// Hardened button contract: re-entry lockout, confirm-after-success,
    /// never-silent failure. Every fallible mutation on this screen routes
    /// through here so no tap resolves without a confirmation or an error.
    @State private var actions = SplitActionRunner()
    /// Top-left avatar cluster tapped → friends drawer.
    @State private var showFriendsList = false
    /// Which pane of the friends drawer is showing.
    enum FriendsDrawerTab: String, CaseIterable {
        case friends = "Friends"
        case requests = "Requests"
    }
    @State private var drawerTab: FriendsDrawerTab = .friends
    @State private var showAddExpense = false
    /// Set to open the split composer in edit mode for this expense.
    @State private var editingSplitExpense: SplitExpense? = nil
    @State private var showAddFriend = false
    @State private var showCreateGroup = false
    @State private var settleTarget: FriendBalance?
    /// "Why?" for a Settle Up row — where that balance comes from.
    @State private var explanationTarget: BalanceExplanationPresentation?
    @State private var selectedGroup: SplitGroup?
    @State private var showPastGroups = false
    /// Receipt push for feed rows — owned here, outside the lazy stack.
    @State private var feedReceiptExpense: SplitExpense?
    @State private var showSplitwiseImport = false
    // Drawer → next-surface handoffs, consumed in the drawer's onDismiss.
    @State private var pendingFriendFromDrawer: SplitFriend?
    @State private var pendingAddFriendFromDrawer = false
    /// Friend card tapped → their detail page (balance, remind, history).
    @State private var selectedFriend: SplitFriend?
    /// UID currently being accepted/declined — serializes request responses.
    @State private var respondingUid: String?
    /// Counterpart UID with a settlement in flight — blocks double-taps.
    @State private var settlingUid: String?
    @State private var settlementReceipt: SettlementReceiptPresentation?
    @State private var hasSeededActivityMotion = false
    @State private var knownActivityIDs: Set<String> = []
    @State private var landingActivityID: String?
    /// Zoom-transition namespace: the tapped group card morphs into the
    /// detail hero instead of the screen cross-fading.
    @Namespace private var groupZoom
    #if canImport(Network)
    @State private var networkMonitor = NetworkMonitor.shared
    #endif

    /// Deep-link request: "open this group as soon as you can". Consumed
    /// (set back to nil) once the group sheet is presented.
    @Binding private var openGroupIdRequest: String?

    public init(
        viewModel: SplitViewModel,
        userId: String,
        currencyCode: String = "USD",
        toastManager: ToastManager? = nil,
        openGroupIdRequest: Binding<String?> = .constant(nil),
        onUploadGroupPhoto: ((String, Data) async throws -> String)? = nil
    ) {
        self.viewModel = viewModel
        self.userId = userId
        self.currencyCode = currencyCode
        self.toastManager = toastManager
        self._openGroupIdRequest = openGroupIdRequest
        self.onUploadGroupPhoto = onUploadGroupPhoto
    }

    /// "As of 9:41 AM" for a snapshot saved today; adds the date once the
    /// snapshot is older — a stale Tuesday paint must not read as "today".
    static func asOfLabel(_ savedAt: Date) -> String {
        if Calendar.current.isDateInToday(savedAt) {
            return "As of \(savedAt.formatted(date: .omitted, time: .shortened))"
        }
        return "As of \(savedAt.formatted(date: .abbreviated, time: .shortened))"
    }

    /// Fulfils a pending open-group request once the roster is loaded.
    private func fulfilGroupRequestIfPossible() {
        guard let requested = openGroupIdRequest,
              let group = viewModel.groups.first(where: { $0.id == requested }) else { return }
        openGroupIdRequest = nil
        selectedGroup = group
    }

    public var body: some View {
        NavigationStack {
            ZStack(alignment: .bottomTrailing) {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                        statusStrip

                        // CACHE HONESTY: this frame is a disk snapshot the
                        // network hasn't reconfirmed yet. Say so — quietly,
                        // one caption line, gone the moment fresh data lands.
                        if let savedAt = viewModel.cachedPaintSavedAt {
                            Text(Self.asOfLabel(savedAt))
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }

                        // Cold load: a scaffold shaped like the real page, so
                        // content resolves in place instead of popping from a
                        // spinner. Only shows on a true empty cold open — the
                        // snapshot cache paints instantly whenever it can.
                        if viewModel.isLoading && viewModel.expenses.isEmpty && viewModel.friends.isEmpty && viewModel.groups.isEmpty {
                            SkeletonView.SplitScaffold()
                        } else if let error = viewModel.errorMessage {
                            ScreenErrorBanner(error)
                        }

                        if viewModel.friends.isEmpty && viewModel.expenses.isEmpty && viewModel.groups.isEmpty && !viewModel.isLoading {
                            EmptyStateView(
                                icon: "person.2",
                                iconTint: SpendWiseColors.accentBlue,
                                title: "Split bills with friends",
                                message: "Send a friend request, and once they accept you can log dinners, rent, and trips — SpendWise tracks who owes whom.",
                                action: .init(title: "Add Friend", icon: "person.badge.plus") {
                                    showAddFriend = true
                                }
                            )
                            .padding(.top, SpendWiseSpacing.xl)
                        } else {
                            // Everything on one page, urgency first: requests
                            // and settle-ups that need an answer, then the
                            // rooms (groups), then the story. People live
                            // behind the toolbar button — groups ARE the page.
                            attentionBlock
                            groupsBlock
                                .spendWisePrefetchImages(avatarPrefetchURLs, targetSize: 64)
                                .spendWisePrefetchImages(coverPrefetchURLs, targetSize: 640)
                            recentActivityPreview
                        }

                        Spacer(minLength: 100)
                    }
                    .padding(.horizontal, SpendWiseSpacing.xl)
                    .padding(.top, SpendWiseSpacing.sm)
                }
                .navigationDestination(isPresented: $showAllActivity) {
                    activityFeedScreen
                }
                .spendWiseScreenBackground()
                .refreshable {
                    await viewModel.load(userId: userId)
                }
                .task {
                    // Appear path: throttled — tab switches must not re-run
                    // the full fetch fan-out every time (CPU + radio heat).
                    await viewModel.load(userId: userId, force: false)
                }
                #if canImport(Network)
                // Signal returns → land everything parked offline, now.
                .onChange(of: networkMonitor.isConnected) { _, connected in
                    guard connected else { return }
                    Task { await viewModel.flushPendingWrites(userId: userId, force: true) }
                }
                #endif
                .onAppear {
                    seedActivityMotionStateIfNeeded()
                }
                .onChange(of: activityFeedIDs) { _, ids in
                    handleActivityIDsChanged(ids)
                }
                .sheet(isPresented: $showAddExpense) {
                    AddSplitExpenseSheet(viewModel: viewModel, userId: userId, currencyCode: currencyCode) {
                        toastManager?.show("Split expense added", style: .success)
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                }
                .sheet(item: $editingSplitExpense) { expense in
                    AddSplitExpenseSheet(
                        viewModel: viewModel,
                        userId: userId,
                        currencyCode: currencyCode,
                        editingExpense: expense
                    ) {
                        toastManager?.show("Expense updated", style: .success)
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                }
                .sheet(isPresented: $showAddFriend) {
                    AddFriendSheet(viewModel: viewModel, userId: userId)
                        .presentationDetents([.medium])
                        .presentationDragIndicator(.visible)
                }
                .sheet(isPresented: $showCreateGroup) {
                    CreateGroupSheet(viewModel: viewModel, userId: userId, defaultCurrency: currencyCode) {
                        toastManager?.show("Group created", style: .success)
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                }
                .onAppear { fulfilGroupRequestIfPossible() }
                .onChange(of: openGroupIdRequest) { _, _ in fulfilGroupRequestIfPossible() }
                .onChange(of: viewModel.groups) { _, _ in fulfilGroupRequestIfPossible() }
                // PERSISTENT OBJECT → PUSH. A group is a place you go, not
                // a task you perform; back swipes home, sheets stay for verbs.
                .navigationDestination(item: $selectedGroup) { group in
                    SplitGroupDetailView(
                        viewModel: viewModel,
                        group: group,
                        userId: userId,
                        currencyCode: currencyCode,
                        toastManager: toastManager,
                        onUploadGroupPhoto: onUploadGroupPhoto
                    )
                    .navigationTransition(.zoom(sourceID: group.id, in: groupZoom))
                }
                .sheet(item: $settleTarget) { balance in
                    SettleUpSheet(
                        viewModel: viewModel,
                        userId: userId,
                        balance: balance,
                        currencyCode: currencyCode
                    ) {
                        toastManager?.show("Settlement recorded", style: .success)
                    }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                }
                .sheet(item: $explanationTarget) { presentation in
                    BalanceExplanationSheet(presentation: presentation)
                        .presentationDetents([.large])
                        .presentationDragIndicator(.hidden)
                }
                .navigationDestination(item: $selectedFriend) { friend in
                    FriendDetailView(
                        viewModel: viewModel,
                        friend: friend,
                        userId: userId,
                        currencyCode: currencyCode,
                        toastManager: toastManager
                    )
                }
                .sheet(isPresented: $showSplitwiseImport) {
                    SplitwiseImportSheet(
                        viewModel: viewModel,
                        userId: userId,
                        onImported: { name in
                            toastManager?.show("\(name) imported from Splitwise", style: .success)
                        }
                    )
                    .presentationDetents([.large])
                    .presentationDragIndicator(.hidden)
                }
                .sheet(isPresented: $showFriendsList, onDismiss: {
                    if let friend = pendingFriendFromDrawer {
                        pendingFriendFromDrawer = nil
                        selectedFriend = friend
                    } else if pendingAddFriendFromDrawer {
                        pendingAddFriendFromDrawer = false
                        showAddFriend = true
                    }
                }) {
                    friendsDrawer
                        .presentationDetents([.large])
                        .presentationDragIndicator(.visible)
                }

                // The tab's one verb, reachable from every lens.
                IconButton("plus", size: .large, tint: .accent) {
                    showAddExpense = true
                }
                .padding(.trailing, SpendWiseLayout.screenMargin)
                .padding(.bottom, SpendWiseSpacing.xl)
                .accessibilityLabel("Split an expense")

                if let settlementReceipt {
                    SettlementReceiptOverlay(receipt: settlementReceipt)
                        .zIndex(20)
                }
            }
            .spendWiseLargeNavigationTitle("Split")
            .toolbar {
                #if os(iOS)
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Button {
                            HapticFeedback.light()
                            showSplitwiseImport = true
                        } label: {
                            Label("Import from Splitwise", systemImage: "square.and.arrow.down")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(SpendWiseColors.textSecondary)
                    }
                    .accessibilityLabel("More options")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    friendsNavButton
                }
                #else
                ToolbarItem(placement: .primaryAction) {
                    friendsNavButton
                }
                #endif
            }
        }
    }

    // MARK: - Top Bar

    /// Friends live top-right, but the button IS your people now: a capsule
    /// cluster of real faces wrapped in the brand's blue→teal hairline —
    /// not an anonymous gray silhouette. Falls back to the classic glyph
    /// only until the first friend accepts. Incoming requests wear a
    /// counted red badge instead of a mute dot: "2 people are waiting",
    /// not just "something happened".
    private var friendsNavButton: some View {
        let faces = Array(viewModel.acceptedFriends.prefix(3))

        return Button {
            HapticFeedback.light()
            showFriendsList = true
        } label: {
            ZStack(alignment: .topTrailing) {
                Group {
                    if faces.isEmpty {
                        ZStack {
                            Circle()
                                .fill(SpendWiseColors.surfaceActive)
                            Image(systemName: "person.2.fill")
                                .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.textSecondary)
                        }
                        .frame(width: 36, height: 36)
                        .overlay(Circle().strokeBorder(premiumHairline, lineWidth: 1))
                    } else {
                        HStack(spacing: -9) {
                            ForEach(faces) { friend in
                                SplitAvatarView(name: friend.displayName, photoURL: friend.photoURL, size: 27)
                                    .overlay(Circle().strokeBorder(SpendWiseColors.background, lineWidth: 1.6))
                            }
                        }
                        .padding(.horizontal, 5)
                        .frame(height: 36)
                        .background(Capsule().fill(SpendWiseColors.surfaceActive))
                        .overlay(Capsule().strokeBorder(premiumHairline, lineWidth: 1))
                        .shadow(color: SpendWiseColors.accentBlue.opacity(0.18), radius: 6, y: 2)
                    }
                }

                if !viewModel.incomingRequests.isEmpty {
                    Text("\(viewModel.incomingRequests.count)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(SpendWiseColors.accentRed))
                        .overlay(Capsule().strokeBorder(SpendWiseColors.background, lineWidth: 1.5))
                        .offset(x: 6, y: -5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("Friends")
        .accessibilityValue(viewModel.incomingRequests.isEmpty ? "" : "\(viewModel.incomingRequests.count) pending requests")
        .accessibilityHint("Opens your friends list")
    }

    /// The brand gradient at border weight — blue leading into teal, the
    /// same signature as the primary action, quiet enough for chrome.
    private var premiumHairline: LinearGradient {
        LinearGradient(
            colors: [
                SpendWiseColors.accentBlue.opacity(0.55),
                SpendWiseColors.accentCyan.opacity(0.28)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    /// Drawer pane picker — same capsule language as the main segments.
    private var drawerTabPicker: some View {
        HStack(spacing: 4) {
            ForEach(FriendsDrawerTab.allCases, id: \.self) { tab in
                let isSelected = drawerTab == tab
                Button {
                    HapticFeedback.selection()
                    withAnimation(SpendWiseAnimation.spring) { drawerTab = tab }
                } label: {
                    HStack(spacing: 4) {
                        Text(tab.rawValue)
                            .font(SpendWiseFont.caption.weight(.semibold))
                        if tab == .requests, !viewModel.incomingRequests.isEmpty {
                            Text("\(viewModel.incomingRequests.count)")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(SpendWiseColors.accentRed))
                        }
                    }
                    .foregroundStyle(isSelected ? .white : SpendWiseColors.textSecondary)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity)
                    .background(Capsule().fill(isSelected ? SpendWiseColors.accentBlue : Color.clear))
                    .contentShape(Capsule())
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            }
        }
        .padding(4)
        .background(SpendWiseColors.surface)
        .clipShape(Capsule())
    }

    /// The drawer's marquee: your circle at a glance — the faces, the
    /// count, and the three states a friendship can be in (they owe you,
    /// you owe them, all square). Hidden until the first friend exists;
    /// an empty hero celebrating nobody would be the old screen's sin.
    @ViewBuilder
    private var drawerHero: some View {
        let friends = viewModel.acceptedFriends
        if !friends.isEmpty {
            let owedUids = Set(viewModel.friendBalances.filter { $0.netBalance > 0 }.map(\.friendUid))
            let oweUids = Set(viewModel.friendBalances.filter { $0.netBalance < 0 }.map(\.friendUid))
            let squareCount = max(0, friends.count - owedUids.union(oweUids).count)

            GlassCard(cornerRadius: SpendWiseRadius.lg, elevation: .raised) {
                VStack(spacing: SpendWiseSpacing.md) {
                    // The mosaic: up to five faces shoulder-to-shoulder,
                    // the overflow folded into a "+N" coin.
                    HStack(spacing: -12) {
                        ForEach(Array(friends.prefix(5))) { friend in
                            SplitAvatarView(name: friend.displayName, photoURL: friend.photoURL, size: 46)
                                .overlay(Circle().strokeBorder(SpendWiseColors.surface, lineWidth: 2))
                        }
                        if friends.count > 5 {
                            ZStack {
                                Circle().fill(SpendWiseColors.surfaceActive)
                                Text("+\(friends.count - 5)")
                                    .font(SpendWiseFont.scaled(size: 13, weight: .semibold, design: .rounded))
                                    .foregroundStyle(SpendWiseColors.textSecondary)
                            }
                            .frame(width: 46, height: 46)
                            .overlay(Circle().strokeBorder(SpendWiseColors.surface, lineWidth: 2))
                        }
                    }
                    .frame(maxWidth: .infinity)

                    Text("\(friends.count) \(friends.count == 1 ? "friend" : "friends")")
                        .font(SpendWiseFont.title2)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .frame(maxWidth: .infinity)

                    HStack(spacing: SpendWiseSpacing.sm) {
                        heroStatChip("arrow.down.left", "\(owedUids.count) owe you", SpendWiseColors.accentGreen, dim: owedUids.isEmpty)
                        heroStatChip("arrow.up.right", "you owe \(oweUids.count)", SpendWiseColors.accentOrange, dim: oweUids.isEmpty)
                        heroStatChip("checkmark.seal.fill", "\(squareCount) square", SpendWiseColors.accentCyan, dim: squareCount == 0)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(friends.count) friends. \(owedUids.count) owe you, you owe \(oweUids.count), \(squareCount) settled up.")
        }
    }

    /// One relationship state as a tinted pill; dims to gray when the
    /// count is zero so live states carry the color.
    private func heroStatChip(_ icon: String, _ text: String, _ tint: Color, dim: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(SpendWiseFont.scaled(size: 10, weight: .bold))
            Text(text)
                .font(SpendWiseFont.label)
        }
        .foregroundStyle(dim ? SpendWiseColors.textTertiary : tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(dim ? SpendWiseColors.surfaceActive : tint.opacity(0.12)))
        .overlay(Capsule().strokeBorder(dim ? SpendWiseColors.surfaceBorder : tint.opacity(0.25), lineWidth: 0.8))
    }

    /// Requests pane: incoming (answer me) then sent (waiting on them).
    @ViewBuilder
    private var requestsPane: some View {
        if viewModel.incomingRequests.isEmpty && viewModel.outgoingRequests.isEmpty {
            EmptyStateView(
                icon: "envelope.open",
                iconTint: SpendWiseColors.accentBlue,
                title: "No requests",
                message: "Friend requests you send or receive land here."
            )
            .padding(.top, SpendWiseSpacing.lg)
        } else {
            if !viewModel.incomingRequests.isEmpty {
                friendRequestsSection
            }
            if !viewModel.outgoingRequests.isEmpty {
                pendingRequestsSection
            }
        }
    }

    /// The friends drawer: requests first, then every friend as a card.
    private var friendsDrawer: some View {
        NavigationStack {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                    drawerHero
                    drawerTabPicker

                    Group {
                        switch drawerTab {
                        case .friends: friendsSegment
                        case .requests: requestsPane
                        }
                    }
                    .animation(SpendWiseAnimation.standard, value: drawerTab)

                    Spacer(minLength: SpendWiseSpacing.xxl)
                }
                .padding(.horizontal, SpendWiseLayout.screenMargin)
                .padding(.top, SpendWiseSpacing.lg)
            }
            .onAppear {
                // Land on whatever needs attention.
                drawerTab = viewModel.incomingRequests.isEmpty ? .friends : .requests
            }
            .spendWiseScreenBackground()
            .navigationTitle("Friends")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { showFriendsList = false }
                        .foregroundStyle(SpendWiseColors.accentBlue)
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        HapticFeedback.light()
                        openAddFriendFromDrawer()
                    } label: {
                        Image(systemName: "plus")
                            .font(SpendWiseFont.scaled(size: 15, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.accentBlue)
                    }
                    .accessibilityLabel("Add Friend")
                }
            }
        }
    }

    // MARK: - Hero

    /// One human statement, not a balance sheet: "YOU'RE OWED $42 — from
    /// 2 people." The accounting detail only appears when both directions
    /// are non-zero, and even then as a quiet footnote.
    /// Net per settlement currency = owed − owe, largest magnitude first.
    /// Balances are never summed across currencies (no live cross-rate).
    private var heroNetsByCurrency: [(currency: String, net: Decimal)] {
        let currencies = Set(viewModel.owedByCurrency.keys).union(viewModel.oweByCurrency.keys)
        return currencies
            .map { currency in
                (currency, (viewModel.owedByCurrency[currency] ?? 0) - (viewModel.oweByCurrency[currency] ?? 0))
            }
            .filter { $0.net != 0 }
            .sorted { abs(($0.net as NSDecimalNumber).doubleValue) > abs(($1.net as NSDecimalNumber).doubleValue) }
    }

    /// Money on the table gets the hero treatment; "all square" gets one
    /// quiet line. A ~200pt celebration of nothing happening was the old
    /// screen's biggest cost.
    @ViewBuilder
    private var statusStrip: some View {
        let nets = heroNetsByCurrency
        // A RING IS NOT SQUARE. Per-currency nets sum owed − owe ACROSS
        // friends, so "Dhruvil owes you 1,055.68, you owe Abhi 800.68 and
        // Shreyank 255.00" nets to exactly zero — and the strip used to
        // stamp "All square" over three open balances listed right below
        // it. Square means NO open balance with anyone, not a zero sum.
        let openBalances = viewModel.friendBalances.filter { $0.netBalance != 0 }

        if nets.isEmpty && openBalances.isEmpty {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.seal.fill")
                    .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentGreen)
                Text("All square")
                    .font(SpendWiseFont.caption.weight(.semibold))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                if !viewModel.acceptedFriends.isEmpty {
                    Text("with \(viewModel.acceptedFriends.count) friends")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, 9)
            .background(SpendWiseColors.surface)
            .clipShape(Capsule())
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("All settled up")
        } else if nets.isEmpty {
            // Balanced overall, but money still needs to move — say exactly
            // that, and let the Settle Up plan below do the clearing.
            HStack(spacing: 7) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.accentBlue)
                Text("Balanced overall")
                    .font(SpendWiseFont.caption.weight(.semibold))
                    .foregroundStyle(SpendWiseColors.textPrimary)
                Text("\(openBalances.count) \(openBalances.count == 1 ? "balance" : "balances") to clear")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }
            .padding(.horizontal, SpendWiseSpacing.lg)
            .padding(.vertical, 9)
            .background(SpendWiseColors.surface)
            .clipShape(Capsule())
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Balanced overall, \(openBalances.count) open balances to clear")
        } else {
            // Every currency gets the SAME hero treatment — no currency is
            // "primary". A divider keeps each balance distinct (we never sum
            // across currencies without a live cross-rate).
            VStack(spacing: SpendWiseSpacing.sm) {
                ForEach(nets.indices, id: \.self) { index in
                    if index > 0 {
                        Divider().overlay(SpendWiseColors.separator)
                            .background(SpendWiseColors.separator)
                            .padding(.horizontal, SpendWiseSpacing.xxl)
                    }
                    heroCurrencyBlock(currency: nets[index].currency, net: nets[index].net, isOnlyCurrency: nets.count == 1)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, SpendWiseSpacing.md)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(heroAccessibilityLabel(nets))
        }
    }

    /// One currency's net, styled identically to every other currency's.
    @ViewBuilder
    private func heroCurrencyBlock(currency: String, net: Decimal, isOnlyCurrency: Bool) -> some View {
        let code = currency.isEmpty ? currencyCode : currency
        let owed = net > 0
        let tint = owed ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange

        VStack(spacing: 6) {
            Text(owed ? "You're owed" : "You owe")
                .font(SpendWiseFont.label)
                .foregroundStyle(SpendWiseColors.textTertiary)
                .textCase(.uppercase)
                .tracking(1)

            Text(CurrencyFormatter.format(abs(net), currencyCode: code))
                .font(SpendWiseFont.heroAmountCompact)
                .foregroundStyle(tint)
                // Midnight Blue signature: on the navy night, money is light
                // (token is clear in light mode).
                .spendWiseAccentGlow(
                    owed ? SpendWiseColors.moneyGlowPositive : SpendWiseColors.moneyGlowNegative,
                    radius: 18,
                    opacity: 1
                )
                .contentTransition(.numericText())
                .minimumScaleFactor(0.6)
                .lineLimit(1)

            // Single currency keeps the people count; with several, label each
            // block by its currency so they read as equal, distinct balances.
            if isOnlyCurrency {
                let owedCount = viewModel.friendBalances.filter { $0.netBalance > 0 }.count
                let oweCount = viewModel.friendBalances.filter { $0.netBalance < 0 }.count
                let count = owed ? owedCount : oweCount
                Text("across \(count) \(count == 1 ? "person" : "people")")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textSecondary)
            } else {
                Text(code)
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .tracking(0.5)
            }
        }
    }

    private func heroAccessibilityLabel(_ nets: [(currency: String, net: Decimal)]) -> String {
        guard !nets.isEmpty else { return "All settled up." }
        return nets.map { item in
            let code = item.currency.isEmpty ? currencyCode : item.currency
            return "\(item.net > 0 ? "You're owed" : "You owe") \(CurrencyFormatter.format(abs(item.net), currencyCode: code))"
        }.joined(separator: ". ")
    }

    // MARK: - Page blocks

    /// What needs an answer, always at the top: incoming friend requests
    /// and the fewest-payments settle-up plan. Renders nothing when life
    /// is calm — no "all caught up" card taking a bow.
    @ViewBuilder
    private var attentionBlock: some View {
        if !viewModel.incomingRequests.isEmpty {
            friendRequestsSection
        }
        duplicatePaymentsSection
        settleUpSection
    }

    // MARK: - Duplicate payments

    /// TRUST REPAIR: the same handover recorded twice (a retried settle, or
    /// both parties logging it) doesn't cancel — it overshoots and flips
    /// who owes whom. Surface the suspects where the balances live, with
    /// the evidence and a one-tap fix. The first record stays; only the
    /// echoes are offered for removal, behind a confirmation.
    @ViewBuilder
    private var duplicatePaymentsSection: some View {
        let clusters = viewModel.suspectedDuplicatePayments(currentUid: userId)
        if !clusters.isEmpty {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                SectionHeader(
                    "Recorded twice?",
                    subtitle: "These look like the same payment entered more than once"
                )

                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: SpendWiseSpacing.md) {
                        ForEach(clusters) { cluster in
                            duplicateClusterRow(cluster)
                            if cluster.id != clusters.last?.id {
                                Divider().overlay(SpendWiseColors.separator)
                            }
                        }
                    }
                }
            }
            .alert(
                "Remove duplicate payment?",
                isPresented: Binding(
                    get: { confirmingDuplicateCluster != nil },
                    set: { if !$0 { confirmingDuplicateCluster = nil } }
                ),
                presenting: confirmingDuplicateCluster
            ) { cluster in
                Button("Remove \(cluster.duplicates.count == 1 ? "duplicate" : "\(cluster.duplicates.count) duplicates")", role: .destructive) {
                    let doomed = cluster.duplicates
                    confirmingDuplicateCluster = nil
                    actions.run(
                        key: "dedupe-\(cluster.id)",
                        toast: toastManager,
                        successToast: doomed.count == 1 ? "Duplicate removed" : "\(doomed.count) duplicates removed",
                        failureFallback: "Couldn't remove a duplicate — try again.",
                        work: {
                            // All-or-report: stop at the first failure so the
                            // toast reflects reality instead of a blind success.
                            for duplicate in doomed {
                                if !(await viewModel.deleteSettlement(userId: userId, settlementId: duplicate.id)) {
                                    return false
                                }
                            }
                            return true
                        },
                        viewModelError: { viewModel.errorMessage }
                    )
                }
                Button("They're separate payments", role: .cancel) { confirmingDuplicateCluster = nil }
            } message: { cluster in
                Text("The first record (\(cluster.keep.createdAt.formatted(date: .abbreviated, time: .shortened))) stays. \(cluster.duplicates.count == 1 ? "The later copy" : "The \(cluster.duplicates.count) later copies") will be removed and balances recalculate for everyone.")
            }
        }
    }

    private func duplicateClusterRow(_ cluster: SplitViewModel.DuplicatePaymentCluster) -> some View {
        let doc = cluster.keep
        let youPaid = doc.fromUid == userId
        let counterpart = youPaid ? doc.toUid : doc.fromUid
        let name = viewModel.displayName(for: counterpart, currentUserId: userId)
        let code = doc.resolvedSettlementCurrency.isEmpty ? currencyCode : doc.resolvedSettlementCurrency
        let amountText = CurrencyFormatter.format(doc.amount, currencyCode: code)
        let times = cluster.duplicates.count + 1

        return HStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "doc.on.doc.fill")
                .font(SpendWiseFont.scaled(size: 18, weight: .semibold))
                .foregroundStyle(SpendWiseColors.accentOrange)

            VStack(alignment: .leading, spacing: 2) {
                Text(youPaid ? "You paid \(name) \(amountText)" : "\(name) paid you \(amountText)")
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text("Recorded \(times)× within hours · \(viewModel.ledgerDisplayName(for: doc.groupId))")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            SecondaryButton("Review", size: .compact) {
                HapticFeedback.light()
                confirmingDuplicateCluster = cluster
            }
        }
    }

    /// Groups with their own "New" affordance in the header — no floating
    /// pill button competing with the section it creates into.
    /// Friend avatars to warm (they appear across the feed and drawer).
    private var avatarPrefetchURLs: [URL] {
        viewModel.friends.compactMap { $0.photoURL.flatMap(URL.init(string:)) }
    }

    /// Group cover photos to warm at the DETAIL hero's size, so tapping into
    /// a group shows its cover already decoded — no placeholder-to-photo flash
    /// at the top (the "shudder" when opening a group). Keyed at hero size
    /// (640) because a smaller key wouldn't satisfy the hero's request.
    private var coverPrefetchURLs: [URL] {
        viewModel.groups.compactMap { $0.coverPhotoURL.flatMap(URL.init(string:)) }
    }

    private var groupsBlock: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader(
                "Groups",
                trailing: .action(title: "New", icon: "plus") {
                    showCreateGroup = true
                }
            )

            if viewModel.groups.isEmpty {
                Button {
                    HapticFeedback.light()
                    showCreateGroup = true
                } label: {
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        HStack(spacing: SpendWiseSpacing.md) {
                            SpendWiseIconContainer(size: 40, accent: SpendWiseColors.accentBlue, style: .category) {
                                Image(systemName: "person.3.fill")
                                    .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                                    .foregroundStyle(SpendWiseColors.accentBlue)
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Make your first group")
                                    .font(SpendWiseFont.subheadline)
                                    .foregroundStyle(SpendWiseColors.textPrimary)
                                Text("A trip, your flat, any crew that shares costs.")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textSecondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                    }
                }
                .buttonStyle(.spendWiseTappable)
            } else {
                ForEach(activeGroups) { group in
                    groupCard(group)
                }
            }

            // Closed stories rest below the living ones — searchable,
            // reopenable, never in the way.
            if !pastGroups.isEmpty {
                Button {
                    HapticFeedback.light()
                    withAnimation(SpendWiseAnimation.standard) {
                        showPastGroups.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "flag.checkered")
                            .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
                        Text("PAST TRIPS")
                            .font(SpendWiseFont.label)
                            .tracking(1.2)
                        Text("\(pastGroups.count)")
                            .font(SpendWiseFont.label)
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down")
                            .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(showPastGroups ? 180 : 0))
                    }
                    .foregroundStyle(SpendWiseColors.textTertiary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, SpendWiseSpacing.sm)
                .accessibilityLabel("\(pastGroups.count) past trips")
                .accessibilityHint(showPastGroups ? "Hides past trips" : "Shows past trips")

                if showPastGroups {
                    ForEach(pastGroups) { group in
                        groupCard(group)
                            .opacity(0.72)
                            .saturation(0.6)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
    }

    private var activeGroups: [SplitGroup] {
        viewModel.groups.filter { !$0.isClosed }
    }

    private var pastGroups: [SplitGroup] {
        viewModel.groups
            .filter(\.isClosed)
            .sorted { ($0.closedAt ?? .distantPast) > ($1.closedAt ?? .distantPast) }
    }

    /// The full chat-style feed, pushed — the story deserves a whole
    /// screen, not a third of a segmented one.
    private var activityFeedScreen: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: SpendWiseLayout.sectionGap) {
                if viewModel.expenses.isEmpty && viewModel.settlements.isEmpty {
                    EmptyStateView(
                        icon: "list.bullet",
                        iconTint: SpendWiseColors.accentBlue,
                        title: "No activity yet",
                        message: "Split an expense and the story starts here."
                    )
                    .padding(.top, SpendWiseSpacing.lg)
                } else {
                    expensesSection
                }
                Spacer(minLength: SpendWiseSpacing.xxl)
            }
            .padding(.horizontal, SpendWiseSpacing.xl)
            .padding(.top, SpendWiseSpacing.sm)
        }
        .spendWiseScreenBackground()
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
        .navigationTitle("Activity")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(SpendWiseColors.backgroundGradientTop, for: .navigationBar)
        #endif
    }

    /// First three feed items — enough to feel alive, with a door to the rest.
    @ViewBuilder
    private var recentActivityPreview: some View {
        let recent = Array(viewModel.activityFeed().prefix(3))
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                SectionHeader("Recent")

                // Compact timeline card: avatar dots joined by a thread,
                // one line per moment. The full chat-bubble treatment lives
                // in the Activity lens — the preview just whispers.
                // The WHOLE card is the door — any tap opens the full
                // Activity story, not just the footer link.
                Button {
                    HapticFeedback.selection()
                    showAllActivity = true
                } label: {
                    GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                        VStack(spacing: 0) {
                            ForEach(Array(recent.enumerated()), id: \.element.id) { index, item in
                                timelineRow(item, isLast: index == recent.count - 1)
                            }

                            Divider().overlay(SpendWiseColors.separator)
                            HStack(spacing: 5) {
                                Text("View all activity")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.accentBlue)
                                Image(systemName: "chevron.right")
                                    .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                                    .foregroundStyle(SpendWiseColors.accentBlue)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, SpendWiseSpacing.md)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
                }
                .buttonStyle(.spendWiseTappable)
                .accessibilityLabel("Recent activity")
                .accessibilityHint("Opens the full activity feed")
            }
        }
    }

    /// One moment on the timeline: avatar dot, connecting thread, a single
    /// headline + delta line, amount on the right.
    private func timelineRow(_ item: SplitViewModel.GroupActivityItem, isLast: Bool) -> some View {
        let actorUid: String
        let headline: String
        let amountText: String
        let amountTint: Color
        var delta: (text: String, tint: Color)?

        switch item {
        case .expense(let expense):
            actorUid = expense.paidBy
            let who = expense.paidBy == userId ? "You" : shortName(expense.paidBy)
            headline = "\(who) added \(expense.description)"
            amountText = CurrencyFormatter.format(expense.amount, currencyCode: expense.currency)
            amountTint = SpendWiseColors.textPrimary
            delta = SplitActivityRow.delta(for: expense, userId: userId, viewModel: viewModel)
        case .payment(let payment):
            actorUid = payment.fromUid
            let from = payment.fromUid == userId ? "You" : shortName(payment.fromUid)
            let to = payment.toUid == userId ? "you" : shortName(payment.toUid)
            headline = "\(from) paid \(to)"
            amountText = CurrencyFormatter.format(payment.amount, currencyCode: payment.currency)
            amountTint = SpendWiseColors.accentGreen
            delta = nil
        case .change(let event):
            actorUid = event.actorUid
            let who = event.actorUid == userId ? "You" : shortName(event.actorUid)
            switch event.kind {
            case .expenseEdited:
                headline = "\(who) changed \(event.title)"
                amountText = event.afterAmount.map { CurrencyFormatter.format($0, currencyCode: event.currency) } ?? ""
            case .expenseDeleted:
                headline = "\(who) removed \(event.title)"
                amountText = event.beforeAmount.map { CurrencyFormatter.format($0, currencyCode: event.currency) } ?? ""
            case .groupClosed:
                headline = "\(who) closed \(event.title)"
                amountText = ""
            case .groupReopened:
                headline = "\(who) reopened \(event.title)"
                amountText = ""
            }
            amountTint = SpendWiseColors.textSecondary
            if let viewerDelta = event.shareDeltas[userId], viewerDelta != 0 {
                let formatted = CurrencyFormatter.format(abs(viewerDelta), currencyCode: event.currency)
                delta = viewerDelta > 0
                    ? ("your share +\(formatted)", SpendWiseColors.accentOrange)
                    : ("your share −\(formatted)", SpendWiseColors.accentGreen)
            } else {
                delta = nil
            }
        }

        var context = SplitActivityRow.relativeDate(item.date)
        if let groupName = viewModel.groupName(for: groupId(of: item)) {
            context += " · \(groupName)"
        }

        return HStack(alignment: .top, spacing: SpendWiseSpacing.md) {
            // The thread: avatar dot with a hairline connecting to the next.
            VStack(spacing: 3) {
                SplitAvatarView(
                    name: viewModel.displayName(for: actorUid),
                    photoURL: viewModel.photoURL(for: actorUid),
                    size: 26
                )
                if !isLast {
                    Rectangle()
                        .fill(SpendWiseColors.separator)
                        .frame(width: 1)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 26)

            VStack(alignment: .leading, spacing: 2) {
                Text(headline)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(context)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                    if let delta {
                        Text("·")
                            .foregroundStyle(SpendWiseColors.textTertiary)
                        Text(delta.text)
                            .foregroundStyle(delta.tint)
                            .lineLimit(1)
                    }
                }
                .font(SpendWiseFont.caption)
            }
            .padding(.bottom, isLast ? 0 : SpendWiseSpacing.lg)

            Spacer(minLength: 0)

            Text(amountText)
                .font(SpendWiseFont.amount)
                .foregroundStyle(amountTint)
        }
        .accessibilityElement(children: .combine)
    }

    private func groupId(of item: SplitViewModel.GroupActivityItem) -> String? {
        switch item {
        case .expense(let expense): return expense.groupId
        case .payment(let payment): return payment.groupId
        case .change(let event): return event.groupId
        }
    }

    /// Friends = every accepted friend, settled or not — people don't
    /// disappear just because the math hit zero. Pending requests live here.
    @ViewBuilder
    private var friendsSegment: some View {
        let allFriends = viewModel.acceptedFriends
        if allFriends.isEmpty {
            EmptyStateView(
                icon: "person.2",
                iconTint: SpendWiseColors.accentBlue,
                title: "No friends yet",
                message: "Search by name or email and send a request."
            )
            .padding(.top, SpendWiseSpacing.lg)
        } else {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                // The hero already announces the count; the header just
                // names the list.
                SectionHeader("All friends")

                ForEach(allFriends) { friend in
                    friendCard(friend)
                }
            }
        }
    }

    /// Relationship card, richer: the face wears a ring tinted by the state
    /// of the ledger, the trailing edge carries the number itself instead of
    /// a chevron, and square friendships get a quiet teal seal — being even
    /// is a state worth a mark, not gray silence.
    private func friendCard(_ friend: SplitFriend) -> some View {
        // A friend can carry balances in several currencies; the largest
        // leads, the rest fold into "+N more".
        let balances = viewModel.currencyBalances(with: friend.friendUid)
        let primary = balances.first
        let net = primary?.netBalance ?? 0
        let theyOwe = net > 0
        let tint: Color = balances.isEmpty
            ? SpendWiseColors.accentCyan
            : (theyOwe ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)
        let lastSplit = viewModel.lastSharedExpense(with: friend.friendUid)

        return Button {
            HapticFeedback.light()
            openFriendDetailFromDrawer(friend)
        } label: {
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                HStack(spacing: SpendWiseSpacing.md) {
                    SplitAvatarView(name: friend.displayName, photoURL: friend.photoURL, size: 46)
                        .overlay(
                            Circle().strokeBorder(
                                balances.isEmpty ? SpendWiseColors.iconHairline : tint.opacity(0.55),
                                lineWidth: balances.isEmpty ? 0.6 : 1.4
                            )
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(friend.displayName)
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)

                        if let lastSplit {
                            Text("\(lastSplit.description) · \(SplitActivityRow.relativeDate(lastSplit.createdAt))")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                                .lineLimit(1)
                        } else {
                            Text("No shared expenses yet")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                    }

                    Spacer(minLength: 0)

                    if balances.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "checkmark.seal.fill")
                                .font(SpendWiseFont.scaled(size: 11, weight: .semibold))
                            Text("Square")
                                .font(SpendWiseFont.label)
                        }
                        .foregroundStyle(SpendWiseColors.accentCyan)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(SpendWiseColors.accentCyan.opacity(0.10)))
                        .overlay(Capsule().strokeBorder(SpendWiseColors.accentCyan.opacity(0.22), lineWidth: 0.8))
                    } else if let primary {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(CurrencyFormatter.format(abs(net), currencyCode: primary.currency.isEmpty ? currencyCode : primary.currency))
                                .font(SpendWiseFont.amount)
                                .foregroundStyle(tint)
                            Text(theyOwe ? "owes you" : "you owe")
                                .font(SpendWiseFont.label)
                                .foregroundStyle(tint.opacity(0.85))
                            if balances.count > 1 {
                                Text("+\(balances.count - 1) more")
                                    .font(SpendWiseFont.label)
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                            }
                        }
                    }
                }
            }
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens \(friend.displayName)'s page")
    }

    private func openAddFriendFromDrawer() {
        pendingAddFriendFromDrawer = true
        showFriendsList = false
    }

    private func openFriendDetailFromDrawer(_ friend: SplitFriend) {
        // SMOOTHNESS: no timed guesswork — the sheet's onDismiss fires the
        // handoff exactly when the dismiss animation completes.
        pendingFriendFromDrawer = friend
        showFriendsList = false
    }

    // MARK: - Groups

    private func groupCard(_ group: SplitGroup) -> some View {
        // ONE ENGINE, PER CURRENCY: the card shows the largest of the
        // viewer's per-currency nets IN ITS OWN CURRENCY. The old path
        // summed every currency into one number and formatted it in the
        // group's currency — ฿1,000 + $30 rendered as dollars.
        let nets = viewModel.groupNetsByCurrency(group, currentUid: userId)
        let primary = nets.first
        let net = primary?.net ?? 0
        let netCode = (primary?.currency.isEmpty == false)
            ? primary!.currency
            : (group.currency ?? currencyCode)
        let isOwed = net > 0
        let isSettled = nets.isEmpty
        let netColor = isSettled
            ? SpendWiseColors.textTertiary
            : (isOwed ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)

        return Button {
            HapticFeedback.light()
            selectedGroup = group
        } label: {
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                VStack(alignment: .leading, spacing: SpendWiseSpacing.lg) {
                    HStack(spacing: SpendWiseSpacing.md) {
                        // Identity tile: a stable accent color hashed from
                        // the group id, so "Bali" is always the same color.
                        groupTile(group)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(group.name)
                                .font(SpendWiseFont.subheadline)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                                .lineLimit(1)
                            HStack(spacing: SpendWiseSpacing.sm) {
                                stackedAvatars(group)
                                Text(group.kind == .other
                                     ? "\(group.memberUids.count) members"
                                     : "\(group.kind.label) · \(group.memberUids.count) members")
                                    .font(SpendWiseFont.caption)
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                            }
                        }

                        Spacer(minLength: 0)

                        VStack(alignment: .trailing, spacing: 2) {
                            Text(isSettled
                                 ? "Settled up"
                                 : CurrencyFormatter.format(isOwed ? net : -net, currencyCode: netCode))
                                .font(isSettled ? SpendWiseFont.caption : SpendWiseFont.amount)
                                .foregroundStyle(netColor)
                            if !isSettled {
                                Text(isOwed ? "you're owed" : "you owe")
                                    .font(SpendWiseFont.label)
                                    .foregroundStyle(netColor)
                            }
                            // More currencies open in this group — each its
                            // own balance, never blended into the headline.
                            if nets.count > 1 {
                                Text("+\(nets.count - 1) more \(nets.count == 2 ? "currency" : "currencies")")
                                    .font(SpendWiseFont.label)
                                    .foregroundStyle(SpendWiseColors.textTertiary)
                            }
                        }
                    }

                    // A pulse of life: the group's most recent moment.
                    if let latest = viewModel.groupActivity(group).first {
                        Divider().overlay(SpendWiseColors.separator)
                        HStack(spacing: 6) {
                            Image(systemName: latestIcon(latest))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(SpendWiseColors.textTertiary)
                            Text(latestSummary(latest))
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textSecondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(SplitActivityRow.relativeDate(latest.date))
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                    }
                }
            }
        }
        .buttonStyle(.spendWiseTappable)
        // Zoom source: this card morphs into the detail hero on tap.
        .matchedTransitionSource(id: group.id, in: groupZoom)
        .accessibilityLabel("\(group.name), \(group.memberUids.count) members. \(isSettled ? "Settled up" : (isOwed ? "You're owed" : "You owe") + " " + CurrencyFormatter.format(isOwed ? net : -net, currencyCode: netCode))")
    }

    /// Deterministic accent palette: same group, same color, every launch.
    private func groupAccent(_ group: SplitGroup) -> Color {
        let palette: [Color] = [
            SpendWiseColors.accentBlue, SpendWiseColors.accentGreen, SpendWiseColors.accentOrange,
            SpendWiseColors.accentCyan, SpendWiseColors.accentPink, SpendWiseColors.accentYellow
        ]
        let hash = group.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7FFFFFFF }
        return palette[hash % palette.count]
    }

    private func groupTile(_ group: SplitGroup) -> some View {
        // Photo > chosen emoji > name-inferred emoji/brand logo > initials.
        GroupIconView(group: group, size: 44)
    }

    private func stackedAvatars(_ group: SplitGroup) -> some View {
        HStack(spacing: -8) {
            ForEach(Array(group.memberUids.prefix(4)), id: \.self) { uid in
                SplitAvatarView(
                    name: viewModel.displayName(for: uid),
                    photoURL: viewModel.photoURL(for: uid),
                    size: 20
                )
                .overlay(Circle().strokeBorder(SpendWiseColors.background, lineWidth: 1.5))
            }
        }
    }

    private func latestSummary(_ item: SplitViewModel.GroupActivityItem) -> String {
        switch item {
        case .expense(let expense):
            let who = expense.paidBy == userId ? "You" : shortName(expense.paidBy)
            return "\(who) added \(expense.description)"
        case .payment(let payment):
            let from = payment.fromUid == userId ? "You" : shortName(payment.fromUid)
            let to = payment.toUid == userId ? "you" : shortName(payment.toUid)
            return "\(from) paid \(to)"
        case .change(let event):
            let who = event.actorUid == userId ? "You" : shortName(event.actorUid)
            switch event.kind {
            case .expenseEdited: return "\(who) changed \(event.title)"
            case .expenseDeleted: return "\(who) removed \(event.title)"
            case .groupClosed: return "\(who) closed \(event.title)"
            case .groupReopened: return "\(who) reopened \(event.title)"
            }
        }
    }

    private func latestIcon(_ item: SplitViewModel.GroupActivityItem) -> String {
        switch item {
        case .expense: return "plus.circle"
        case .payment: return "checkmark.circle"
        case .change: return "pencil.circle"
        }
    }

    private func shortName(_ uid: String) -> String {
        viewModel.displayName(for: uid).split(separator: " ").first.map(String.init) ?? "Friend"
    }

    // MARK: - Balances

    // MARK: - Friend Requests

    /// Incoming requests: Accept / Decline inline.
    private var friendRequestsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader("Friend Requests", trailing: .count(viewModel.incomingRequests.count))

            ForEach(viewModel.incomingRequests) { request in
                GlassCard(cornerRadius: SpendWiseRadius.lg, elevation: .raised) {
                    incomingRequestRow(request)
                }
            }
        }
    }

    private func incomingRequestRow(_ request: SplitFriend) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            SplitAvatarView(name: request.displayName, photoURL: request.photoURL, size: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(request.displayName)
                    .font(SpendWiseFont.callout)
                    .foregroundStyle(SpendWiseColors.textPrimary)
                    .lineLimit(1)
                Text("wants to be friends")
                    .font(SpendWiseFont.caption)
                    .foregroundStyle(SpendWiseColors.textTertiary)
            }

            Spacer()

            Button {
                guard respondingUid == nil else { return }
                respondingUid = request.friendUid
                Task {
                    let ok = await viewModel.declineFriendRequest(userId: userId, friendUid: request.friendUid)
                    respondingUid = nil
                    if ok {
                        HapticFeedback.light()
                    } else {
                        // No longer silent: a decline that didn't take says so.
                        HapticFeedback.error()
                        toastManager?.show(
                            viewModel.errorMessage ?? "Couldn't decline that request — try again.",
                            style: .error
                        )
                    }
                }
            } label: {
                Image(systemName: "xmark")
                    .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                    .foregroundStyle(SpendWiseColors.textSecondary)
                    .frame(width: 34, height: 34)
                    .background(SpendWiseColors.surface)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5))
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(respondingUid != nil)
            .accessibilityLabel("Decline request from \(request.displayName)")

            Button {
                guard respondingUid == nil else { return }
                respondingUid = request.friendUid
                Task {
                    let ok = await viewModel.acceptFriendRequest(userId: userId, friendUid: request.friendUid)
                    respondingUid = nil
                    if ok {
                        HapticFeedback.success()
                        toastManager?.show("You're now friends with \(request.displayName)", style: .success)
                    } else {
                        // No longer silent: an accept that didn't take says so.
                        HapticFeedback.error()
                        toastManager?.show(
                            viewModel.errorMessage ?? "Couldn't accept that request — try again.",
                            style: .error
                        )
                    }
                }
            } label: {
                Image(systemName: respondingUid == request.friendUid ? "hourglass" : "checkmark")
                    .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(SpendWiseColors.accentGreen)
                    .clipShape(Circle())
            }
            .buttonStyle(.spendWiseTappable)
            .disabled(respondingUid != nil)
            .accessibilityLabel("Accept request from \(request.displayName)")
        }
        .padding(.vertical, SpendWiseSpacing.sm)
    }

    /// Requests you sent — visible so "why can't I add them to a group yet"
    /// answers itself, with a cancel affordance.
    private var pendingRequestsSection: some View {
        VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader("Sent Requests", trailing: .count(viewModel.outgoingRequests.count))

            ForEach(viewModel.outgoingRequests) { request in
                GlassCard(cornerRadius: SpendWiseRadius.lg) {
                    HStack(spacing: SpendWiseSpacing.md) {
                        SplitAvatarView(name: request.displayName, photoURL: request.photoURL, size: 36)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(request.displayName)
                                .font(SpendWiseFont.callout)
                                .foregroundStyle(SpendWiseColors.textPrimary)
                                .lineLimit(1)
                            Text("waiting for them to accept")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        }
                        Spacer()
                        Button {
                            guard respondingUid == nil else { return }
                            respondingUid = request.friendUid
                            Task {
                                _ = await viewModel.declineFriendRequest(userId: userId, friendUid: request.friendUid)
                                respondingUid = nil
                            }
                        } label: {
                            Text("Cancel")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textSecondary)
                        }
                        .buttonStyle(.spendWiseTappable)
                        .disabled(respondingUid != nil)
                    }
                }
            }
        }
    }

    // MARK: - Settle Up

    @ViewBuilder
    private var settleUpSection: some View {
        let suggestions = viewModel.suggestedSettlements(currentUid: userId)
        if !suggestions.isEmpty {
            VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
                SectionHeader("Settle Up", subtitle: "Fewest payments to clear everything")

                GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                    VStack(spacing: 0) {
                        ForEach(Array(suggestions.enumerated()), id: \.offset) { index, transfer in
                            if index > 0 {
                                // Hairline between rows, indented past the
                                // direction icon like every other list.
                                Divider().overlay(SpendWiseColors.separator)
                                    .padding(.leading, 32)
                            }
                            suggestionRow(transfer)
                                .padding(.vertical, SpendWiseSpacing.sm)
                        }
                    }
                }
            }
        }
    }

    private func suggestionRow(_ transfer: SuggestedTransfer) -> some View {
        let youPay = transfer.fromUid == userId
        let counterpart = youPay ? transfer.toUid : transfer.fromUid
        let name = viewModel.displayName(for: counterpart)
        let transferCode = transfer.currency.isEmpty ? currencyCode : transfer.currency

        return HStack(spacing: SpendWiseSpacing.md) {
            // THE ROW IS THE QUESTION: tap anywhere on the statement to see
            // where this balance comes from (the same engine lines the
            // friend page explains with). The Settle button stays its own
            // separate verb.
            Button {
                HapticFeedback.light()
                presentRailExplanation(for: transfer)
            } label: {
                HStack(spacing: SpendWiseSpacing.md) {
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
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.spendWiseTappable)
            .accessibilityHint("Shows how this balance adds up")

            SecondaryButton(settlingUid == counterpart ? "Settling…" : "Settle", size: .compact) {
                guard settlingUid == nil else { return }
                settlingUid = counterpart
                Task {
                    // Friend-level settle in this transfer's currency: allocate
                    // across the ledgers (groups + non-group) carrying that
                    // currency, so no screen disagrees afterward.
                    let success = await viewModel.settleWithFriend(
                        userId: userId,
                        friendUid: counterpart,
                        amount: transfer.amount,
                        currency: transferCode
                    )
                    settlingUid = nil
                    if success {
                        HapticFeedback.success()
                        // POST-WRITE TRUTH: the receipt reports what the
                        // recomputed ledger actually says, not the outcome
                        // we hoped for. The balance may have moved under us
                        // (live listener, concurrent bill) between tap and
                        // write — asserting "settled up" would be a guess.
                        let residual = viewModel.friendBalances.first {
                            $0.friendUid == counterpart && $0.currency == transfer.currency
                        }?.netBalance ?? 0
                        let settled = abs((residual as NSDecimalNumber).doubleValue) < 0.01
                        let outcome: String
                        if settled {
                            outcome = "You're now settled up"
                        } else if residual > 0 {
                            outcome = "\(name) still owes you \(CurrencyFormatter.format(residual, currencyCode: transferCode))"
                        } else {
                            outcome = "You still owe \(CurrencyFormatter.format(-residual, currencyCode: transferCode))"
                        }
                        presentSettlementReceipt(
                            fromName: youPay ? "You" : name,
                            toName: youPay ? name : "you",
                            fromPhotoURL: viewModel.photoURL(for: youPay ? userId : counterpart),
                            toPhotoURL: viewModel.photoURL(for: youPay ? counterpart : userId),
                            amount: transfer.amount,
                            currencyCode: transferCode,
                            context: "Saved across shared balances",
                            outcome: outcome,
                            isPartial: !settled
                        )
                    }
                }
            }
            .disabled(settlingUid != nil)
        }
    }

    /// Where a Settle Up row's number comes from: the ONE engine's
    /// friend-level explanation for that (friend, currency) — pairwise docs
    /// for pairwise/ad-hoc ledgers plus one net-edge line per simplified
    /// group, summing exactly to the amount on the row.
    private func presentRailExplanation(for transfer: SuggestedTransfer) {
        let youPay = transfer.fromUid == userId
        let counterpart = youPay ? transfer.toUid : transfer.fromUid
        let name = viewModel.displayName(for: counterpart)
        let code = transfer.currency.isEmpty ? currencyCode : transfer.currency
        let amount = CurrencyFormatter.format(transfer.amount, currencyCode: code)

        explanationTarget = BalanceExplanationPresentation(
            friendName: name,
            question: youPay
                ? "Why do you pay \(name) \(amount)?"
                : "Why does \(name) pay you \(amount)?",
            subtitle: youPay ? "You owe \(name)" : "\(name) owes you",
            total: youPay ? -transfer.amount : transfer.amount,
            currencyCode: code,
            lines: viewModel.friendBalanceExplanation(
                with: counterpart,
                currentUid: userId,
                currency: code
            )
        )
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

    // MARK: - Shared Expenses

    /// One social timeline — chat bubbles on black, yours right, theirs
    /// left, each stating how it moved your balance and tagged with its group.
    private var expensesSection: some View {
        let feed = viewModel.activityFeed()
        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader("Activity", trailing: .count(feed.count))

            LazyVStack(spacing: SpendWiseSpacing.md) {
                // One date voice: cards carry their own date leaf now.
                ForEach(Array(feed.prefix(visibleFeedCount))) { item in
                    SplitActivityRow(
                        item: item,
                        userId: userId,
                        viewModel: viewModel,
                        showGroupContext: true,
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
                    .transition(Self.momentTransition(for: item))
                }

                // The feed must reach all the way back — imported histories
                // made a hard cap read as "the import lost my expenses".
                if feed.count > visibleFeedCount {
                    Color.clear
                        .frame(height: 1)
                        .onAppear {
                            visibleFeedCount = min(feed.count, visibleFeedCount + 30)
                        }
                    Text("Loading earlier…")
                        .font(SpendWiseFont.caption)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, SpendWiseSpacing.sm)
                }
            }
            .animation(SpendWiseAnimation.spring, value: activityFeedIDs)
        }
    }

    private var activityFeedIDs: [String] {
        viewModel.activityFeed().map(\.id)
    }

    /// Motion grammar: split expenses FOLD into the feed like a handed-over
    /// bill; settlements STAMP in like a receipt being pressed.
    static func momentTransition(for item: SplitViewModel.GroupActivityItem) -> AnyTransition {
        switch item {
        case .expense: return SpendWiseMotionGrammar.fold
        case .payment: return SpendWiseMotionGrammar.stampIn
        // Amendments are annotations — they arrive quietly.
        case .change: return .opacity
        }
    }

    private func seedActivityMotionStateIfNeeded() {
        guard !hasSeededActivityMotion, !activityFeedIDs.isEmpty else { return }
        knownActivityIDs = Set(activityFeedIDs)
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

}
#endif

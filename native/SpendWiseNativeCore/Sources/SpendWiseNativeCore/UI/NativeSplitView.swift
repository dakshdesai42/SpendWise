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
    @State private var selectedGroup: SplitGroup?
    @State private var showPastGroups = false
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

                        if viewModel.isLoading && viewModel.expenses.isEmpty && viewModel.friends.isEmpty {
                            ScreenStatusBanner("Loading shared expenses", style: .info, isLoading: true)
                        } else if let error = viewModel.errorMessage {
                            ScreenErrorBanner(error)
                        }

                        if viewModel.friends.isEmpty && viewModel.expenses.isEmpty && !viewModel.isLoading {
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
                    await viewModel.load(userId: userId)
                }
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
                .navigationDestination(item: $selectedFriend) { friend in
                    FriendDetailView(
                        viewModel: viewModel,
                        friend: friend,
                        userId: userId,
                        currencyCode: currencyCode,
                        toastManager: toastManager
                    )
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

    /// Friends live behind the classic generic avatar (the gray-circle
    /// silhouette), top-right — universally read as "people live here".
    private var friendsNavButton: some View {
        Button {
            HapticFeedback.light()
            showFriendsList = true
        } label: {
            ZStack(alignment: .topTrailing) {
                // Same glyph as the Split tab icon — one symbol for
                // "your people", with a + badge for "manage them here".
                ZStack {
                    Circle()
                        .fill(SpendWiseColors.surfaceActive)
                    Image(systemName: "person.2.fill")
                        .font(SpendWiseFont.scaled(size: 14, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textSecondary)
                }
                .frame(width: 36, height: 36)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(SpendWiseColors.iconHairline, lineWidth: 0.6))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "plus.circle.fill")
                        .font(SpendWiseFont.scaled(size: 14, weight: .bold))
                        .foregroundStyle(.white, SpendWiseColors.accentBlue)
                        .background(Circle().fill(SpendWiseColors.background).padding(1))
                        .offset(x: 3, y: 3)
                }

                if !viewModel.incomingRequests.isEmpty {
                    Circle()
                        .fill(SpendWiseColors.accentRed)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().strokeBorder(SpendWiseColors.background, lineWidth: 1.5))
                        .offset(x: 2, y: -2)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.spendWiseTappable)
        .accessibilityLabel("Friends")
        .accessibilityHint("Opens your friends list")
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
            .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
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

        if nets.isEmpty {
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
        settleUpSection
    }

    /// Groups with their own "New" affordance in the header — no floating
    /// pill button competing with the section it creates into.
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
        .navigationTitle("Activity")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarBackground(SpendWiseColors.background, for: .navigationBar)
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
                SectionHeader("Friends", trailing: .count(allFriends.count))

                ForEach(allFriends) { friend in
                    friendCard(friend)
                }
            }
        }
    }

    /// Relationship card, not a ledger row: face, state of the relationship,
    /// what you last did together, and the one action that matters.
    private func friendCard(_ friend: SplitFriend) -> some View {
        // A friend can carry balances in several currencies; show each line.
        let balances = viewModel.currencyBalances(with: friend.friendUid)
        let primary = balances.first
        let primaryTheyOwe = (primary?.netBalance ?? 0) > 0
        let lastSplit = viewModel.lastSharedExpense(with: friend.friendUid)

        return Button {
            HapticFeedback.light()
            openFriendDetailFromDrawer(friend)
        } label: {
            GlassCard(cornerRadius: SpendWiseRadius.lg, padding: SpendWiseSpacing.lg) {
                HStack(spacing: SpendWiseSpacing.md) {
                    SplitAvatarView(name: friend.displayName, photoURL: friend.photoURL, size: 44)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(friend.displayName)
                            .font(SpendWiseFont.subheadline)
                            .foregroundStyle(SpendWiseColors.textPrimary)
                            .lineLimit(1)

                        if balances.isEmpty {
                            Text("All settled up")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                        } else {
                            Text(balances.map { balanceLabel($0) }.joined(separator: " · "))
                                .font(SpendWiseFont.caption.weight(.semibold))
                                .foregroundStyle(primaryTheyOwe ? SpendWiseColors.accentGreen : SpendWiseColors.accentOrange)
                                .lineLimit(2)
                        }

                        if let lastSplit {
                            Text("Last split: \(lastSplit.description) · \(SplitActivityRow.relativeDate(lastSplit.createdAt))")
                                .font(SpendWiseFont.caption)
                                .foregroundStyle(SpendWiseColors.textTertiary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 0)

                    Image(systemName: "chevron.right")
                        .font(SpendWiseFont.scaled(size: 12, weight: .semibold))
                        .foregroundStyle(SpendWiseColors.textTertiary)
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

    /// "owes you $50" / "you owe ₹1,000" for a single-currency balance, using
    /// the balance's own currency (falling back to the screen currency).
    private func balanceLabel(_ balance: FriendBalance) -> String {
        let code = balance.currency.isEmpty ? currencyCode : balance.currency
        let verb = balance.netBalance > 0 ? "owes you" : "you owe"
        return "\(verb) \(CurrencyFormatter.format(abs(balance.netBalance), currencyCode: code))"
    }

    // MARK: - Groups

    private func groupCard(_ group: SplitGroup) -> some View {
        let net = viewModel.groupNet(group, currentUid: userId)
        let isOwed = net > 0
        let isSettled = net == 0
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
                                 : CurrencyFormatter.format(isOwed ? net : -net, currencyCode: group.currency ?? currencyCode))
                                .font(isSettled ? SpendWiseFont.caption : SpendWiseFont.amount)
                                .foregroundStyle(netColor)
                            if !isSettled {
                                Text(isOwed ? "you're owed" : "you owe")
                                    .font(SpendWiseFont.label)
                                    .foregroundStyle(netColor)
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
        .accessibilityLabel("\(group.name), \(group.memberUids.count) members. \(isSettled ? "Settled up" : (isOwed ? "You're owed" : "You owe") + " " + CurrencyFormatter.format(isOwed ? net : -net, currencyCode: currencyCode))")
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
                    if ok { HapticFeedback.light() }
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
                    VStack(spacing: SpendWiseSpacing.md) {
                        ForEach(Array(suggestions.enumerated()), id: \.offset) { _, transfer in
                            suggestionRow(transfer)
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
                        presentSettlementReceipt(
                            fromName: youPay ? "You" : name,
                            toName: youPay ? name : "you",
                            fromPhotoURL: viewModel.photoURL(for: youPay ? userId : counterpart),
                            toPhotoURL: viewModel.photoURL(for: youPay ? counterpart : userId),
                            amount: transfer.amount,
                            currencyCode: transferCode,
                            context: "Saved across shared balances",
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

    // MARK: - Shared Expenses

    /// One social timeline — chat bubbles on black, yours right, theirs
    /// left, each stating how it moved your balance and tagged with its group.
    private var expensesSection: some View {
        let feed = viewModel.activityFeed()
        return VStack(alignment: .leading, spacing: SpendWiseSpacing.md) {
            SectionHeader("Activity", trailing: .count(feed.count))

            VStack(spacing: SpendWiseSpacing.md) {
                ForEach(SplitActivityRow.groupByDay(Array(feed.prefix(30)))) { day in
                    SplitActivityDaySeparator(label: day.label)
                    ForEach(day.items) { item in
                        SplitActivityRow(
                            item: item,
                            userId: userId,
                            viewModel: viewModel,
                            showGroupContext: true,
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
                        .transition(Self.momentTransition(for: item))
                    }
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

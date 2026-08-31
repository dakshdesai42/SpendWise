import UIKit
import SwiftUI
import PhotosUI
import UserNotifications
import LocalAuthentication
import UniformTypeIdentifiers
import FirebaseCore
#if canImport(SpendWiseNativeCore)
@preconcurrency import SpendWiseNativeCore
#endif

@available(iOS 17.0, *)
struct SpendWiseNativePrototypeHostView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme

    @State private var activeUserId: String?
    @State private var activeProfile: UserProfile?
    @State private var activeProfilePhotoData: Data?
    /// The composition root. The view models below are its properties, held
    /// as `@State` too so the existing body keeps referring to them by name.
    @State private var container: AppContainer
    /// One value for "which sheet is up", replacing a row of independent
    /// booleans that could all be true at once.
    @State private var router = AppRouter()
    @State private var stateStore: AppStateStore
    @State private var bootstrapper: AppBootstrapper
    @State private var startupCoordinator: StartupCoordinator
    @State private var authViewModel: AuthFlowViewModel
    @State private var dashboardViewModel: DashboardViewModel
    @State private var expensesViewModel: ExpensesFeatureViewModel
    @State private var budgetViewModel: BudgetViewModel
    @State private var goalsViewModel: SavingsGoalViewModel
    @State private var recurringCenterViewModel: RecurringCenterViewModel
    @State private var categoryViewModel: CategoryViewModel?
    /// THE SIGNATURE: cold-launch opening. The host is created once per
    /// process, so foregrounding never replays it.
    @State private var showSignatureLaunch = true
    @State private var merchantDetailTarget: MerchantDetailTarget?
    @State private var merchantDetailViewModel: MerchantDetailViewModel?
    /// Splitwise-style shared expenses. Nil outside Firebase builds (the
    /// feature shares its backend with the web app's Split page).
    @State private var splitViewModel: SplitViewModel?
    /// On-device merchant→category model. Static so property initializers
    /// (e.g. the wallet view model below) can reference it; all state lives
    /// in UserDefaults keyed per user, so a single instance is correct.
    static let merchantLearner = MerchantCategoryLearner()
    @State private var walletImportViewModel = WalletImportViewModel(
        service: Self.makeWalletImportService(),
        stateStore: UserDefaultsWalletImportStateStore(),
        categorySuggester: merchantLearner
    )
    @State private var composerEntryType: EntryType = .expense
    @State private var editingExpense: Expense?
    /// Personal expense being sent into Split ("Split this" bridge).
    @State private var splittingExpense: Expense?
    /// Motion grammar: theme switch = WASH. Briefly true while the new
    /// mode's light sweeps down the screen.
    @State private var showThemeWash = false
    /// Nil = the Plan hub (three status cards); a value = drilled-in section.
    /// Notification/deep-link request to open a specific Split group.
    @State private var toastManager = ToastManager()
    @State private var budgetAlertPreferences = BudgetAlertPreferencesStore()
    @State private var billReminderPreferences = BillReminderPreferencesStore()
    @State private var endOfDayReviewPreferences = EndOfDayReviewPreferencesStore()
    @State private var safeToSpendNudgePreferences = SafeToSpendNudgePreferencesStore()
    @State private var weeklyDigestPreferences = WeeklyDigestPreferencesStore()
    @AppStorage("spendwise.push.nudges.enabled") private var inactivityNudgesEnabled = true
    @State private var appLockEnabled = UserDefaults.standard.bool(forKey: SpendWiseNativeSecuritySettings.appLockEnabledDefaultsKey)
    @State private var isAppLocked = false
    @State private var shouldRequireUnlockOnActive = false
    @State private var isAuthenticatingAppLock = false
    @State private var appLockErrorMessage: String?
    /// One-shot: the app auto-locks the first time it reaches a ready, signed-in
    /// state this launch (cold start / restored session). Without this the lock
    /// only ever engaged on background→foreground, so a fresh launch showed the
    /// user's finances with no Face ID prompt. Reset on sign-out.
    @State private var hasEngagedLaunchLock = false
    @State private var pendingEntryToast: PendingEntryToast?
    /// A friend-invite deep link (spendwise://add-friend/<uid>) awaiting the
    /// user's confirmation. Set from the deep-link handler; cleared when the
    /// user confirms or dismisses. We never act on such a link automatically —
    /// a crafted link must not silently make you request a stranger.
    @State private var isPreparingInitialExperience = false
    @State private var startupHydrationTask: Task<Void, Never>?
    @State private var billReminderSyncTask: Task<Void, Never>?
    @State private var lastBackgroundedAt: Date?
    /// Debounces the "became active" refresh sweep so the cold-launch double
    /// fire (this fires alongside `startBootstrap`) and rapid foreground flaps
    /// don't re-run the full network sweep back-to-back.
    @State private var lastActiveSweepAt: Date?
    @State private var settingsCurrencyPickerToken = 0
    @State private var budgetEditPresentationToken = 0
    @State private var addBillPresentationToken = 0
    @AppStorage(AppAppearancePreference.storageKey) private var appAppearanceRawValue = AppAppearancePreference.system.rawValue

    // MARK: - Navigation state (owned by AppRouter)
    //
    // These four used to be `@State` on this view, DUPLICATING properties
    // AppRouter already owned. The router's copies were the ones covered by
    // AppRouterTests; these were the ones the app actually read. So
    // `router.reset()` on sign-out — which the tests proved clears all four —
    // cleared nothing the UI was looking at, and a second account signed in
    // onto the previous user's tab and drilled-in Plan section, with their
    // pending deep-link group id still queued.
    //
    // Now there is one copy. These accessors forward to it so the ~60 call
    // sites below read and assign exactly as they did before; `nonmutating`
    // because they mutate the router object, not this struct.

    private var selectedTab: Int {
        get { router.selectedTab }
        nonmutating set { router.selectedTab = newValue }
    }

    /// The router stores the raw value so the core package stays free of view
    /// types; `NativePlanView.Segment` is `String`-backed, so this round-trips.
    private var planSegment: NativePlanView.Segment? {
        get { router.planSegmentRawValue.flatMap(NativePlanView.Segment.init(rawValue:)) }
        nonmutating set { router.planSegmentRawValue = newValue?.rawValue }
    }

    private var planSegmentBinding: Binding<NativePlanView.Segment?> {
        Binding(get: { planSegment }, set: { planSegment = $0 })
    }

    private var pendingSplitGroupId: String? {
        get { router.pendingSplitGroupId }
        nonmutating set { router.requestSplitGroup(newValue) }
    }

    private var pendingSplitGroupIdBinding: Binding<String?> {
        Binding(get: { pendingSplitGroupId }, set: { pendingSplitGroupId = $0 })
    }

    private var pendingFriendInviteUid: String? {
        get { router.pendingFriendInviteUid }
        nonmutating set { router.requestFriendInvite(newValue) }
    }

    private let monthKey: String
    private let authService: any AuthActionService
    private let recurringService: any RecurringService & RecurringSkipService
    private let goalsService: any GoalsDataService
    private let categoryService: (any CategoryService)?
    private let categoryMigration: CategoryMigrationService?
    private let profilePhotoService: (any ProfilePhotoService)?
    private let groupPhotoService: (any GroupPhotoService)?
    /// Stored so on-demand screens (merchant detail) can build their own
    /// view models without threading through existing VMs.
    private let expensesService: any ExpensesService

    private var appAppearancePreference: AppAppearancePreference {
        AppAppearancePreference.value(for: appAppearanceRawValue)
    }

    /// Builds the service bundle for this build. The ONLY place the app
    /// decides between the real Firebase backends and the on-device
    /// prototype store — everything downstream sees protocols.
    @MainActor
    private static func makeServices() -> (services: AppServices, categoryMigration: CategoryMigrationService?) {
        guard FirebaseApp.app() != nil else {
            let store = NativePrototypeDataStore()
            return (
                AppServices(
                    auth: NativePrototypeAuthService(store: store),
                    expenses: NativePrototypeExpensesService(store: store),
                    recurring: NativePrototypeRecurringService(store: store),
                    budget: NativePrototypeBudgetService(store: store),
                    goals: NativePrototypeGoalsService(store: store)
                ),
                nil
            )
        }

        return (
            AppServices(
                auth: FirebaseAuthService(),
                expenses: FirebaseExpensesService(),
                recurring: FirebaseRecurringService(),
                budget: FirebaseBudgetService(),
                goals: FirebaseGoalsService(),
                categories: FirebaseCategoryService(),
                profilePhotos: FirebaseProfilePhotoService(),
                groupPhotos: FirebaseGroupPhotoService(),
                split: FirebaseSplitService()
            ),
            CategoryMigrationService()
        )
    }

    init() {
        let (services, migration) = Self.makeServices()
        let container = AppContainer(services: services)

        _container = State(initialValue: container)
        _stateStore = State(initialValue: container.stateStore)
        _bootstrapper = State(initialValue: container.bootstrapper)
        _startupCoordinator = State(initialValue: container.startupCoordinator)
        _authViewModel = State(initialValue: container.authViewModel)
        _dashboardViewModel = State(initialValue: container.dashboardViewModel)
        _expensesViewModel = State(initialValue: container.expensesViewModel)
        _budgetViewModel = State(initialValue: container.budgetViewModel)
        _goalsViewModel = State(initialValue: container.goalsViewModel)
        _recurringCenterViewModel = State(initialValue: container.recurringCenterViewModel)
        _categoryViewModel = State(initialValue: container.categoryViewModel)
        _splitViewModel = State(initialValue: container.splitViewModel)

        monthKey = container.monthKey
        categoryMigration = migration
        authService = services.auth
        expensesService = services.expenses
        recurringService = services.recurring
        goalsService = services.goals
        categoryService = services.categories
        profilePhotoService = services.profilePhotos
        groupPhotoService = services.groupPhotos
    }

    // The body was one ~300-line expression (ZStack + 12 onChange +
    // 3 onReceive + 5 sheets) — over the type-checker's budget. Staged
    // into three units so each chain checks independently.
    var body: some View {
        hostSheets(observing(rootStack))
    }

    /// Bridges `.sheet(isPresented:)` to the router's single presentation
    /// slot. Setting false only dismisses when this sheet is the one on
    /// screen, so a sheet's dismissal can't close its successor.
    private func sheetBinding(_ sheet: AppRouter.Sheet) -> Binding<Bool> {
        Binding(
            get: { router.isPresenting(sheet) },
            set: { router.setPresented(sheet, $0) }
        )
    }

    private var rootStack: some View {
        ZStack {
            SpendWiseUIKitAppearanceUpdater(preference: appAppearancePreference)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

            content
            ToastOverlay(manager: toastManager)
            if showSignatureLaunch {
                SignatureLaunchOverlay {
                    showSignatureLaunch = false
                }
                .zIndex(60)
            }
            if showThemeWash {
                SpendWiseThemeWash()
                    .zIndex(25)
            }
            if isAppLocked {
                appLockOverlay
                    .zIndex(80)
            }
        }
        .onChange(of: appAppearancePreference) { _, _ in
            // Motion grammar: theme switch = WASH — the new mode sweeps
            // down like light changing in a room (skipped under Reduce
            // Motion inside the component).
            AnalyticsTracker.shared.track(.themeChanged(mode: appAppearancePreference.rawValue))
            guard SpendWiseThemeWash.isEnabled else { return }
            showThemeWash = true
            Task {
                // Typed step-by-step so the solver never juggles Double/
                // UInt64 literal overloads inside this closure.
                let seconds: Double = SpendWiseMotionGrammar.washDuration + 0.25
                let nanos = UInt64(seconds * 1_000_000_000.0)
                try? await Task.sleep(nanoseconds: nanos)
                await MainActor.run { showThemeWash = false }
            }
        }
        .preferredColorScheme(appAppearancePreference.colorScheme)
        .tint(SpendWiseColors.accentPrimary)
        .task {
            await startBootstrap()
        }
        .onAppear {
            SpendWiseUIKitAppearance.apply(appAppearancePreference)
        }
    }

    /// App-level observers: appearance, auth, preferences, lifecycle.
    private func observing<Content: View>(_ base: Content) -> some View {
        base
        // MULTICURRENCY: the expenses and budget view models need to know
        // which currency their totals are denominated in, so a month holding
        // two currencies converts into the right one instead of adding them
        // together. Watched in one place rather than assigned at each of the
        // seven sites that set `activeProfile`.
        .onChange(of: activeProfile?.currency) { _, nextCurrency in
            let currency = nextCurrency ?? "USD"
            expensesViewModel.homeCurrency = currency
            budgetViewModel.homeCurrency = currency
        }
        .onChange(of: authViewModel.signedInUserId) { _, nextUserId in
            Task {
                await handleAuthChange(nextUserId)
            }
        }
        .onChange(of: budgetAlertPreferences.isEnabled) { _, _ in
            Task {
                await handleBudgetAlertPreferenceChange()
            }
        }
        .onChange(of: budgetAlertPreferences.thresholdAlertsEnabled) { _, _ in
            Task {
                await syncBudgetAlerts()
            }
        }
        .onChange(of: budgetAlertPreferences.forecastAlertsEnabled) { _, _ in
            Task {
                await syncBudgetAlerts()
            }
        }
        .onChange(of: billReminderPreferences.isEnabled) { _, _ in
            Task {
                await handleBillReminderPreferenceChange()
            }
        }
        .onChange(of: billReminderPreferences.daysAhead) { _, _ in
            scheduleBillReminderSync()
        }
        .onChange(of: scenePhase) { _, nextPhase in
            if nextPhase == .background {
                lastBackgroundedAt = Date()
                lockAppIfNeeded()
            }
        }
        .onChange(of: appAppearanceRawValue) { _, _ in
            SpendWiseUIKitAppearance.apply(appAppearancePreference)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // Coalesce: skip if we just ran the sweep (e.g. the launch double
            // fire, or a deactivate/activate flap within a couple seconds).
            let now = Date()
            if let last = lastActiveSweepAt, now.timeIntervalSince(last) < 2 { return }
            lastActiveSweepAt = now
            Task {
                await refreshBudgetAlertAuthorization()
                await refreshBillReminderAuthorization()
                await refreshEndOfDayReviewAuthorization()
                await refreshSafeToSpendNudgeAuthorization()
                await refreshWeeklyDigestAuthorization()
                await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: false)
                await handleDidBecomeActive()
                await refreshDataIfStale()
                await refreshWalletImport()
                await drainSharedActionQueues()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .spendWisePushNavigationRequested)) { note in
            guard let destination = note.userInfo?["destination"] as? String else { return }
            handlePushNavigation(destination)
        }
        .onReceive(NotificationCenter.default.publisher(for: ExpenseMutationCenter.notificationName)) { _ in
            Task {
                await syncBudgetAlerts()
                await syncEndOfDayReviewNotification()
            }
        }
        .confirmationDialog(
            "Send a friend request?",
            isPresented: Binding(
                get: { pendingFriendInviteUid != nil },
                set: { if !$0 { pendingFriendInviteUid = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Send request") {
                if let uid = pendingFriendInviteUid {
                    pendingFriendInviteUid = nil
                    sendFriendInvite(to: uid)
                }
            }
            Button("Cancel", role: .cancel) { pendingFriendInviteUid = nil }
        } message: {
            Text("This invite link wants to send a friend request on your behalf. Only continue if you trust where it came from.")
        }
    }

    /// Sends a friend request created from a confirmed invite deep link.
    private func sendFriendInvite(to inviterUid: String) {
        guard let vm = splitViewModel, let userId = activeUserId, inviterUid != userId else { return }
        Task {
            let sent = await vm.sendFriendRequest(
                userId: userId,
                friend: SplitFriend(friendUid: inviterUid, displayName: "Friend", email: "", status: .outgoing)
            )
            toastManager.show(
                sent ? "Friend request sent — once accepted, they can add you to the group"
                     : (vm.errorMessage ?? "Couldn't send the request"),
                style: sent ? .success : .error
            )
        }
    }

    /// The host's sheet family (onboarding, composer, split bridge, …).
    private func hostSheets<Content: View>(_ base: Content) -> some View {
        base
        .sheet(isPresented: sheetBinding(.firstLaunchOnboarding)) {
            NativeFirstLaunchOnboardingView(
                state: firstLaunchOnboardingState,
                initialPersonalization: firstLaunchOnboardingPersonalization,
                onFinish: { personalization in
                    finishFirstLaunchOnboarding(personalization)
                },
                onSkip: {
                    completeFirstLaunchOnboarding(skipped: true)
                }
            )
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: sheetBinding(.entryComposer)) {
            if let userId = activeUserId {
                let isEditing = editingExpense != nil
                let type = editingExpense?.type ?? composerEntryType
                let cats = type == .income
                    ? categoryViewModel?.activeIncomeCategories
                    : categoryViewModel?.activeExpenseCategories

                EntryComposerSheet(
                    entryType: type,
                    mode: isEditing ? .full : .quick,
                    currencyCode: editingExpense?.currency ?? activeProfile?.currency ?? "USD",
                    editingExpense: editingExpense,
                    categories: cats,
                    recurringRules: expensesViewModel.recurringRules,
                    existingExpenses: expensesViewModel.expenses,
                    categoryViewModel: categoryViewModel,
                    userId: userId,
                    onSubmit: { draft in
                        if let expense = editingExpense {
                            let success = await submitEditedEntry(
                                userId: userId,
                                existingExpense: expense,
                                draft: draft
                            )
                            if success {
                                toastManager.show("Entry updated", style: .success)
                            }
                            return success
                        } else {
                            let success = await submitNewEntry(
                                userId: userId,
                                draft: draft,
                                entryType: type
                            )
                            if success {
                                let toast = consumePendingEntryToast(
                                    fallbackMessage: defaultEntryToastMessage(for: draft, entryType: type),
                                    fallbackStyle: .success
                                )
                                toastManager.show(toast.message, style: toast.style)
                            }
                            return success
                        }
                    },
                    onSaveAndAddAnother: isEditing ? nil : { draft in
                        let success = await submitNewEntry(
                            userId: userId,
                            draft: draft,
                            entryType: type
                        )
                        if success {
                            let toast = consumePendingEntryToast(
                                fallbackMessage: defaultEntryToastMessage(for: draft, entryType: type),
                                fallbackStyle: .success
                            )
                            toastManager.show(toast.message, style: toast.style)
                        }
                        return success
                    },
                    onSuggestCategory: { merchant in
                        Self.merchantLearner.suggestion(for: merchant, userId: userId)
                    },
                    tripSuggestion: activeTripPulse.map { pulse in
                        (name: pulse.name, onSwitch: {
                            router.dismiss(.entryComposer)
                            router.present(.tripComposer)
                        })
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .onDisappear {
                    editingExpense = nil
                }
            }
        }
        .sheet(isPresented: sheetBinding(.tripComposer)) {
            if let vm = splitViewModel,
               let userId = activeUserId,
               let groupId = TripModeStore.shared.activeGroupId,
               let group = vm.groups.first(where: { $0.id == groupId }),
               !group.isClosed {
                GroupExpenseComposerSheet(
                    viewModel: vm,
                    userId: userId,
                    currencyCode: group.currency ?? (activeProfile?.currency ?? "USD"),
                    group: group
                ) {
                    toastManager.show("Added to \(group.name)", style: .success)
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
        }
        .sheet(item: $splittingExpense) { expense in
            // The personal↔Split bridge: composer arrives pre-filled from the
            // personal expense; on save, the share is linked back so budget
            // math counts what the expense cost YOU.
            if let vm = splitViewModel, let userId = activeUserId {
                SplitBridgeComposerSheet(
                    viewModel: vm,
                    userId: userId,
                    currencyCode: activeProfile?.currency ?? "USD",
                    prefill: SplitPrefill(
                        description: expense.cleanedMerchantName,
                        amount: expense.amount,
                        currency: expense.currency
                    ),
                    onAdded: {
                        toastManager.show("Split with friends — your budget now counts your share", style: .success)
                    },
                    onSplitCreated: { share, splitExpenseId in
                        Task {
                            await expensesViewModel.linkExpenseToSplit(
                                userId: userId,
                                expenseId: expense.id,
                                share: share,
                                splitExpenseId: splitExpenseId
                            )
                            await refreshLoadedData()
                        }
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: $merchantDetailTarget) { target in
            if let vm = merchantDetailViewModel, let userId = activeUserId {
                MerchantDetailView(
                    merchant: target.name,
                    userId: userId,
                    currencyCode: activeProfile?.currency ?? "USD",
                    viewModel: vm
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: sheetBinding(.walletImportInbox)) {
            if let userId = activeUserId {
                WalletImportInboxView(
                    viewModel: walletImportViewModel,
                    userId: userId,
                    categories: categoryViewModel?.categories,
                    onApprove: { draft in
                        let success = await submitNewEntry(
                            userId: userId,
                            draft: draft,
                            entryType: draft.type
                        )
                        if success {
                            toastManager.show(
                                draft.type == .income ? "Income added from Wallet" : "Expense added from Wallet",
                                style: .success
                            )
                        }
                        return success
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(isPresented: sheetBinding(.bankConnections)) {
            if let userId = activeUserId {
                PlaidBankConnectionsView(userId: userId) {
                    Task { await refreshLoadedData() }
                }
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
        }
        .sheet(isPresented: sheetBinding(.splitwiseImport)) {
            if let userId = activeUserId, let splitViewModel {
                SplitwiseImportSheet(
                    viewModel: splitViewModel,
                    userId: userId,
                    onImported: { name in
                        toastManager.show("\(name) imported from Splitwise", style: .success)
                    }
                )
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
            }
        }
    }

    // MARK: - Apple Wallet Import (FinanceKit)

    /// Whether this build can offer Wallet import.
    ///
    /// CRITICAL: FinanceKit does NOT throw when the managed entitlement is
    /// missing — `authorizationStatus()` calls `fatalError("Process is not
    /// entitled")` and kills the app. `try?` cannot catch that. So the
    /// feature is opt-in via Info.plist: set `SpendWiseWalletImportEnabled`
    /// to YES only in builds where Apple has granted the FinanceKit
    /// entitlement (see FINANCEKIT_SETUP.md). Until then, no FinanceKit API
    /// is ever touched.
    private static var walletImportFeatureCanBeOffered: Bool {
        #if canImport(FinanceKit)
        guard Bundle.main.object(forInfoDictionaryKey: "SpendWiseWalletImportEnabled") as? Bool == true else {
            return false
        }
        if #available(iOS 17.4, *) { return true }
        #endif
        return false
    }

    private static func makeWalletImportService() -> WalletImportService? {
        #if canImport(FinanceKit)
        guard walletImportFeatureCanBeOffered else { return nil }
        if #available(iOS 17.4, *) {
            return FinanceKitWalletImportService()
        }
        #endif
        return nil
    }

    /// TRIP MODE: the active trip's vitals for Home — nil when no trip is
    /// active (or its group vanished), which switches every surface off.
    private var activeTripPulse: TripPulseData? {
        guard let userId = activeUserId,
              let vm = splitViewModel,
              let groupId = TripModeStore.shared.activeGroupId,
              let group = vm.groups.first(where: { $0.id == groupId }),
              !group.isClosed else { return nil }
        let summary = GroupSummaryCalculator.summarize(
            group: group,
            expenses: vm.expenses,
            fallbackCurrency: activeProfile?.currency ?? "USD"
        )
        // The pulse speaks ONE currency (the group's). Your net is that
        // currency's bucket from the ONE debt engine — never a
        // cross-currency sum beside a group-currency total.
        let yourNet = vm.groupNetsByCurrency(group, currentUid: userId)
            .first { $0.currency == summary.currencyCode }?.net ?? 0
        return TripPulseData(
            groupId: group.id,
            name: group.name,
            totalSpent: summary.totalSpent,
            yourNet: yourNet,
            currencyCode: summary.currencyCode,
            billCount: vm.groupExpenses(group).count
        )
    }

    private func refreshWalletImport() async {
        guard let userId = activeUserId else { return }
        await walletImportViewModel.refresh(userId: userId)
        // One quiet receipt for the invisible work.
        let filed = walletImportViewModel.lastAutoFiledCount
        if filed > 0 {
            toastManager.show(
                filed == 1
                    ? "1 Wallet purchase added automatically"
                    : "\(filed) Wallet purchases added automatically",
                style: .success
            )
        }
    }

    // MARK: - Merchant Detail

    /// Fresh view model per presentation so a previous merchant's data never
    /// flashes before the new load completes.
    private func presentMerchantDetail(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        merchantDetailViewModel = MerchantDetailViewModel(expensesService: expensesService)
        merchantDetailTarget = MerchantDetailTarget(name: trimmed)
    }

    private func trainMerchantMemory(from expenses: [Expense], userId: String) {
        for expense in expenses where expense.type == .expense {
            let merchantName = MerchantIdentityResolver.identity(for: expense).displayName
            Self.merchantLearner.recordExample(
                merchant: merchantName,
                categoryKey: expense.category,
                userId: userId
            )
        }
    }

    private func recordMerchantCategoryFeedback(
        merchant: String,
        predictedCategory: String?,
        correctedCategory: String,
        userId: String,
        type: EntryType = .expense
    ) {
        let trimmedMerchant = merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let corrected = correctedCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmedMerchant.isEmpty, !corrected.isEmpty else { return }

        let resolvedMerchant = MerchantIdentityResolver
            .identity(forMerchant: trimmedMerchant, category: corrected, type: type)?
            .displayName ?? trimmedMerchant
        let predicted = predictedCategory?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        // Funnel: did the on-device suggestion land? (No merchant names —
        // privacy contract in AnalyticsEvent.)
        if let predicted, !predicted.isEmpty {
            AnalyticsTracker.shared.track(
                predicted == corrected ? .smartCategoryAccepted : .smartCategoryCorrected
            )
        }

        if let predicted, !predicted.isEmpty, predicted != corrected {
            Self.merchantLearner.recordCorrection(
                merchant: resolvedMerchant,
                predictedCategory: predicted,
                correctedCategory: corrected,
                userId: userId
            )
        } else {
            Self.merchantLearner.recordExample(
                merchant: resolvedMerchant,
                categoryKey: corrected,
                userId: userId
            )
        }
    }

    // MARK: - Shared Action Queues (Siri quick-log + widget bill actions)

    /// Drains entries queued by App Intents (Siri/Shortcuts) and widget
    /// buttons, pushing each through the standard submission paths. Failed
    /// items are re-enqueued so nothing is lost to a transient error.
    private func drainSharedActionQueues() async {
        guard let userId = activeUserId else { return }

        // Quick entries from Siri / Shortcuts
        // TWO-PHASE: the queue keeps every entry until we say what happened to
        // it, so a crash between here and Firestore re-offers the entry rather
        // than destroying a quick-entry the user watched themselves record.
        let quickQueue = SharedActionQueues.quickEntries()
        let entries = quickQueue.drain()
        var addedCount = 0
        var quickCommitted: [String] = []
        var quickFailed: [String] = []
        for claim in entries {
            var draft = claim.payload.draft()
            if draft.currency.isEmpty {
                draft.currency = activeProfile?.currency ?? "USD"
            }
            // Siri entries often arrive uncategorized — let the on-device
            // learner fill the gap from this user's history.
            if draft.category == "other", !draft.merchant.isEmpty,
               let learned = Self.merchantLearner.suggestion(for: draft.merchant, userId: userId) {
                draft.category = learned.categoryKey
            }
            let success = await submitNewEntry(userId: userId, draft: draft, entryType: draft.type)
            if success {
                addedCount += 1
                quickCommitted.append(claim.id)
                // ACKNOWLEDGE IMMEDIATELY, NOT AT THE END OF THE LOOP.
                // Two-phase draining means an entry that is saved but not yet
                // acknowledged is re-offered later — which is what rescues it
                // from a crash. Batching the acknowledgement until after every
                // entry was processed meant a kill part-way through re-applied
                // ALL the earlier successes, turning one recovered entry into
                // several duplicates. Acknowledging as we go narrows that
                // window to the single entry in flight.
                quickQueue.acknowledge([claim.id])
            } else {
                quickFailed.append(claim.id)
            }
        }
        quickQueue.release(quickFailed)
        if addedCount > 0 {
            toastManager.show(
                addedCount == 1 ? "Added 1 entry from Siri" : "Added \(addedCount) entries from Siri",
                style: .success
            )
        }

        // Bill actions from the widget
        let billQueue = SharedActionQueues.billActions()
        let actions = billQueue.drain()
        var paidCount = 0
        var billCommitted: [String] = []
        var billRetry: [String] = []
        for claim in actions {
            let action = claim.payload
            let bill = UpcomingBill(
                recurringRuleId: action.ruleId,
                dueDate: action.dueDate,
                amount: action.amount,
                currency: action.currency,
                category: action.category,
                note: action.name
            )
            do {
                try await recurringService.markOccurrencePaid(userId: userId, bill: bill, customAmount: nil)
                paidCount += 1
                billCommitted.append(claim.id)
                // Acknowledged per-entry for the same reason as quick entries:
                // batching until the end of the loop turns one interrupted
                // drain into several re-applied payments.
                billQueue.acknowledge([claim.id])
            } catch {
                if isLikelyOfflineError(error) {
                    // Transient — hand it back for the next activation.
                    billRetry.append(claim.id)
                } else {
                    // A real rejection, not a connectivity blip. Retrying it
                    // forever would surface the same error on every launch, so
                    // it is acknowledged (dropped) after being reported.
                    CrashReporter.shared.record(error, context: "widget.mark_bill_paid")
                    toastManager.show("Couldn't mark \(action.name) as paid", style: .error)
                    billCommitted.append(claim.id)
                    billQueue.acknowledge([claim.id])
                }
            }
        }
        billQueue.release(billRetry)
        if paidCount > 0 {
            toastManager.show(
                paidCount == 1 ? "Marked 1 bill paid from the widget" : "Marked \(paidCount) bills paid from the widget",
                style: .success
            )
        }

        if addedCount > 0 || paidCount > 0 {
            await refreshLoadedData()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch stateStore.phase {
        case .authLoading:
            loadingView("Opening SpendWise…")

        case .dataLoading:
            loadingView("Getting your account ready…")

        case .authRequired:
            // Paid developer team: Sign in with Apple is live. Requires the
            // capability on the App ID (Xcode → Signing & Capabilities) and
            // the Apple provider enabled in Firebase Console → Authentication.
            NativeAuthView(viewModel: authViewModel, showsAppleSignIn: true)

        case .ready:
            if isPreparingInitialExperience {
                loadingView("Opening Home…")
            } else {
                VStack(spacing: 0) {
                SyncStatusStrip()
                TabView(selection: $router.selectedTab) {
                    NativeDashboardView(
                        viewModel: dashboardViewModel,
                        profile: activeProfile,
                        localAvatarData: activeProfilePhotoData,
                        userId: activeUserId ?? "",
                        month: monthKey,
                        onAddExpense: { type in
                            editingExpense = nil
                            composerEntryType = type
                            router.present(.entryComposer)
                        },
                        onProfileTap: {
                            withAnimation { selectedTab = 3 }
                        },
                        onGoalsTap: {
                            planSegment = .goals
                            withAnimation { selectedTab = 2 }
                        },
                        onBillsTap: {
                            planSegment = .bills
                            withAnimation { selectedTab = 2 }
                        },
                        onBudgetTap: {
                            planSegment = .budget
                            withAnimation { selectedTab = 2 }
                        },
                        walletImportCount: walletImportViewModel.pendingCount,
                        onWalletImportTap: {
                            router.present(.walletImportInbox)
                        },
                        onMerchantTap: { merchant in
                            presentMerchantDetail(merchant)
                        },
                        // Cross-domain intelligence: aged Split debts join
                        // the "SpendWise noticed" rotation.
                        extraNotices: splitViewModel.map { vm in
                            SpendWiseNoticedCalculator.splitNotices(
                                balances: vm.friendBalances,
                                expenses: vm.expenses,
                                settlements: vm.settlements,
                                currentUid: activeUserId ?? "",
                                currencyCode: activeProfile?.currency ?? "USD"
                            )
                        } ?? [],
                        onOpenSplit: {
                            withAnimation { selectedTab = 4 }
                        },
                        tripPulse: activeTripPulse,
                        onTripTap: {
                            if let groupId = TripModeStore.shared.activeGroupId {
                                pendingSplitGroupId = groupId
                                withAnimation { selectedTab = 4 }
                            }
                        },
                        onTripQuickAdd: {
                            router.present(.tripComposer)
                        }
                    )
                    .onAppear {
                        dashboardViewModel.onBillActionCompleted = {
                            await syncBillReminders()
                        }
                        // CONNECTED ENGINES: projections include the rest of
                        // this month's bills instead of pretending they're ₹0.
                        budgetViewModel.upcomingBillsAmountProvider = { [recurringCenterViewModel] in
                            let calendar = Calendar.current
                            let now = Date()
                            guard let monthEnd = calendar.date(
                                byAdding: .month, value: 1,
                                to: calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
                            ) else { return 0 }
                            return recurringCenterViewModel.upcomingBills
                                .filter { $0.dueDate >= calendar.startOfDay(for: now) && $0.dueDate < monthEnd }
                                .reduce(Decimal.zero) { $0 + $1.amount }
                        }
                        recurringCenterViewModel.onBillActionCompleted = {
                            await syncBillReminders()
                            // Keep the entry composer's rule list honest: it
                            // reads expensesViewModel.recurringRules, which
                            // otherwise goes stale after Bills-tab edits.
                            if let uid = activeUserId {
                                await expensesViewModel.applyRecurringRules(
                                    userId: uid,
                                    rules: recurringCenterViewModel.recurringRules
                                )
                            }
                        }
                        // Bridge lifecycle: when a split record is edited or
                        // deleted, reconcile any linked personal expense so
                        // budgets never count a stale share.
                        splitViewModel?.onSplitRecordChanged = { splitExpenseId, uid, newShare in
                            await SplitLinkReconciler.reconcile(
                                splitExpenseId: splitExpenseId,
                                userId: uid,
                                newShare: newShare
                            )
                            await refreshLoadedData()
                        }
                    }
                    .tabItem {
                        Label("Home", systemImage: "house.fill")
                    }
                    .tag(0)

                    NativeExpensesView(
                        viewModel: expensesViewModel,
                        userId: activeUserId ?? "",
                        currencyCode: activeProfile?.currency ?? "USD",
                        onAddExpense: {
                            editingExpense = nil
                            composerEntryType = .expense
                            router.present(.entryComposer)
                        },
                        onEditExpense: { expense in
                            editingExpense = expense
                            router.present(.entryComposer)
                        },
                        // "What IS this expense?" — Budget's voice in the
                        // detail sheet, plus doors to Split and Bills.
                        budgetThread: { expense in
                            guard expense.type == .expense else { return nil }
                            let key = CategoryResolver.key(for: expense)
                            guard let limit = budgetViewModel.budget?.categories.first(where: {
                                $0.key.caseInsensitiveCompare(key) == .orderedSame
                            })?.value, limit > 0 else { return nil }
                            let spent = dashboardViewModel.categoryBreakdown
                                .first(where: { $0.category.caseInsensitiveCompare(key) == .orderedSame })?
                                .amount ?? 0
                            let fraction = NSDecimalNumber(decimal: spent).doubleValue
                                / NSDecimalNumber(decimal: limit).doubleValue
                            let label = CategoryIcon.info(for: key).label
                            return .init(
                                text: "\(label) at \(Int(min(fraction, 9.99) * 100))% of budget",
                                fraction: fraction
                            )
                        },
                        onOpenSplit: {
                            withAnimation { selectedTab = 4 }
                        },
                        onOpenBills: {
                            planSegment = .bills
                            withAnimation { selectedTab = 2 }
                        },
                        onViewMerchant: { merchant in
                            presentMerchantDetail(merchant)
                        },
                        onSplitExpense: splitViewModel != nil ? { expense in
                            splittingExpense = expense
                        } : nil,
                        toastManager: toastManager
                    )
                    .tabItem {
                        Label("Activity", systemImage: "list.bullet.rectangle.fill")
                    }
                    .tag(1)

                    if let splitViewModel {
                        NativeSplitView(
                            viewModel: splitViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD",
                            toastManager: toastManager,
                            openGroupIdRequest: pendingSplitGroupIdBinding,
                            onUploadGroupPhoto: groupPhotoService != nil ? { [groupPhotoService] groupId, jpegData in
                                guard let service = groupPhotoService else {
                                    throw URLError(.unknown)
                                }
                                return try await service.uploadGroupPhoto(groupId: groupId, imageData: jpegData)
                            } : nil
                        )
                        .tabItem {
                            Label("Split", systemImage: "person.2.fill")
                        }
                        .tag(4)
                    }

                    NativePlanView(
                        selectedSegment: planSegmentBinding,
                        status: dashboardViewModel,
                        currencyCode: activeProfile?.currency ?? "USD"
                    ) {
                        NativeBudgetView(
                            viewModel: budgetViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD",
                            toastManager: toastManager,
                            editPresentationToken: budgetEditPresentationToken,
                            goals: goalsViewModel,
                            onBudgetChanged: {
                                Task { await refreshLoadedData() }
                            }
                        )
                    } goals: {
                        NativeGoalsView(
                            viewModel: goalsViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD"
                        )
                    } bills: {
                        NativeBillsView(
                            viewModel: recurringCenterViewModel,
                            userId: activeUserId ?? "",
                            currencyCode: activeProfile?.currency ?? "USD",
                            categories: categoryViewModel?.categories ?? [],
                            addBillPresentationToken: addBillPresentationToken
                        )
                    }
                    .tabItem {
                        Label("Plan", systemImage: "target")
                    }
                    .tag(2)

                    NativeSettingsView(
                        budgetAlerts: budgetAlertPreferences,
                        billReminders: billReminderPreferences,
                        endOfDayReviews: endOfDayReviewPreferences,
                        safeToSpendNudges: safeToSpendNudgePreferences,
                        weeklyDigests: weeklyDigestPreferences,
                        profile: activeProfile,
                        localAvatarData: activeProfilePhotoData,
                        privacyPolicyURL: SpendWisePublicLinks.privacyPolicyURL,
                        supportURL: SpendWisePublicLinks.supportURL,
                        diagnosticsInfo: SpendWiseBuildInfo.diagnosticsInfo,
                        currencyPickerPresentationToken: settingsCurrencyPickerToken,
                        onUpdateProfile: { [authService] displayName, email, currentPassword in
                            guard let userId = activeUserId else {
                                throw NSError(
                                    domain: "SpendWiseNativePrototypeHostView",
                                    code: 400,
                                    userInfo: [NSLocalizedDescriptionKey: "No active account is available right now."]
                                )
                            }
                            let result = try await authService.updateProfile(
                                userId: userId,
                                displayName: displayName,
                                email: email,
                                currentPassword: currentPassword
                            )
                            activeProfile = result.profile
                            AnalyticsTracker.shared.track(.profileUpdated)
                            configureTelemetryUser()
                            await refreshLoadedData()
                            return result
                        },
                        onChangePassword: { [authService] currentPassword, newPassword in
                            try await authService.updatePassword(
                                currentPassword: currentPassword,
                                newPassword: newPassword
                            )
                        },
                        onDeleteAccount: { [authService] credential in
                            guard let userId = activeUserId else { return }
                            try await authService.deleteAccount(
                                userId: userId,
                                credential: credential
                            )
                            try? await authService.signOut()
                            AnalyticsTracker.shared.track(.accountDeleted)
                            CrashReporter.shared.setUser(id: nil, email: nil, currency: nil)
                            await handleAuthChange(nil)
                        },
                        deleteAccountMethod: (authService as? FirebaseAuthService)?
                            .currentAccountIsAppleOnly == true ? .apple : .password,
                        onReportProblem: {
                            if let supportURL = SpendWisePublicLinks.supportURL {
                                UIApplication.shared.open(supportURL)
                            }
                        },
                        appLockAvailable: appLockAvailability.available,
                        appLockEnabled: appLockEnabled,
                        appLockLabel: appLockAvailability.label,
                        onAppLockChange: { enabled in
                            setAppLockEnabled(enabled)
                        },
                        onSignOut: {
                            AnalyticsTracker.shared.track(.signedOut)
                            // Unbind push FIRST (concurrently) — once Firebase
                            // signs out, the device-registration delete is no
                            // longer authorized and would silently fail,
                            // leaving this device receiving the old account's
                            // notifications.
                            Task { await PushNotificationManager.shared.bindUser(nil) }
                            Task {
                                _ = await authViewModel.signOut()
                                // Drive the reset directly. The
                                // signedInUserId onChange can't be relied on:
                                // for sessions restored at launch it was
                                // never set, so nil -> nil fires no change
                                // and the UI would stay on the dashboard.
                                await handleAuthChange(nil)
                            }
                        },
                        onRefresh: {
                            Task { await refreshLoadedData() }
                        },
                        onCurrencyChange: { [authService] newCurrency in
                            Task {
                                guard let userId = activeUserId else { return }
                                do {
                                    try await authService.updateCurrency(userId: userId, currency: newCurrency)
                                    if var profile = activeProfile {
                                        profile.currency = newCurrency
                                        activeProfile = profile
                                    }
                                    AnalyticsTracker.shared.track(.currencyChanged(newCurrency: newCurrency))
                                    configureTelemetryUser()
                                    toastManager.show("Currency updated", style: .success)
                                    await refreshLoadedData()
                                } catch {
                                    CrashReporter.shared.record(error, context: "settings.update_currency")
                                    toastManager.show(userFacingMessage(from: error), style: .error)
                                }
                            }
                        },
                        onPhotoSelected: profilePhotoService != nil ? { [profilePhotoService] jpegData in
                            guard let service = profilePhotoService,
                                  let userId = activeUserId else {
                                throw NSError(
                                    domain: "SpendWiseNativePrototypeHostView",
                                    code: 400,
                                    userInfo: [NSLocalizedDescriptionKey: "Profile photo uploads are not ready in this build."]
                                )
                            }

                            let url = try await service.uploadProfilePhoto(userId: userId, imageData: jpegData)
                            try await service.updatePhotoURL(userId: userId, url: url)
                            if var updatedProfile = activeProfile {
                                updatedProfile.photoURL = url
                                activeProfile = updatedProfile
                            }
                            return url
                        } : nil,
                        onPhotoPreviewChange: { jpegData in
                            activeProfilePhotoData = jpegData
                        },
                        onManageCategories: categoryViewModel != nil ? {
                            router.present(.categories)
                        } : nil,
                        onShowWalletImport: Self.walletImportFeatureCanBeOffered ? {
                            router.present(.walletImportInbox)
                        } : nil,
                        onShowSplitwiseImport: splitViewModel != nil ? {
                            router.present(.splitwiseImport)
                        } : nil,
                        onShowBankConnections: {
                            router.present(.bankConnections)
                        },
                        onShowOnboarding: {
                            router.present(.firstLaunchOnboarding)
                        },
                        onEndOfDayReviewChange: { _ in
                            Task { await handleEndOfDayReviewPreferenceChange() }
                        },
                        onSafeToSpendNudgeChange: { _ in
                            Task { await handleSafeToSpendNudgePreferenceChange() }
                        },
                        onWeeklyDigestChange: { _ in
                            Task { await handleWeeklyDigestPreferenceChange() }
                        },
                        inactivityNudgesEnabled: inactivityNudgesEnabled,
                        onInactivityNudgesChange: { enabled in
                            inactivityNudgesEnabled = enabled
                            Task {
                                await PushNotificationManager.shared.setInactivityNudgesEnabled(enabled)
                            }
                        },
                        pushHealthProvider: {
                            await PushNotificationManager.shared.healthSnapshot()
                        },
                        onSendTestPush: {
                            await PushNotificationManager.shared.sendTestPush()
                        }
                    )
                    .sheet(isPresented: sheetBinding(.categories), onDismiss: {
                        // Propagate category edits to Dashboard and Budget caches
                        Task {
                            if let cats = categoryViewModel?.activeExpenseCategories {
                                budgetViewModel.setCategories(cats)
                            }
                            if let allCats = categoryViewModel?.categories {
                                dashboardViewModel.userCategories = allCats
                                CategoryIcon.userCategories = allCats
                            }
                            if let userId = activeUserId {
                                await budgetViewModel.load(userId: userId)
                                try? await dashboardViewModel.load(
                                    userId: userId,
                                    month: dashboardViewModel.lastMonth,
                                    currencyCode: activeProfile?.currency ?? "USD"
                                )
                            }
                        }
                    }) {
                        if let vm = categoryViewModel, let userId = activeUserId {
                            ManageCategoriesView(viewModel: vm, userId: userId)
                        }
                    }
                    .tabItem {
                        Label("Settings", systemImage: "gearshape.fill")
                    }
                    .tag(3)
                }
                // iOS 26: let the system render its floating Liquid Glass
                // tab bar. We only tint the selected item to the brand color;
                // no opaque override, no forced background — content scrolls
                // under the glass the way the platform intends.
                .tint(SpendWiseColors.accentPrimary)
                // Tab swipe gesture removed — standard iOS tab app behavior
                } // end VStack
            }

        case .error(let message):
            errorView(message)
        }
    }

    private var appLockAvailability: (available: Bool, label: String) {
        let context = LAContext()
        var error: NSError?

        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) {
            let label: String
            switch context.biometryType {
            case .faceID:
                label = "Face ID"
            case .touchID:
                label = "Touch ID"
            #if compiler(>=5.10)
            case .opticID:
                label = "Optic ID"
            #endif
            default:
                label = "Biometrics"
            }
            return (true, label)
        }

        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            return (true, "Device Passcode")
        }

        return (false, "App Lock")
    }

    private var firstLaunchOnboardingState: FirstLaunchOnboardingState {
        let snapshot = bootstrapper.snapshot
        let snapshotBudgetAmount = snapshot?.monthlyBudget ?? 0
        return FirstLaunchOnboardingState(
            currencyCode: activeProfile?.currency ?? snapshot?.profile.currency ?? "USD",
            hasBudget: (budgetViewModel.budget?.overall ?? 0) > 0 || snapshotBudgetAmount > 0,
            hasExpense: !expensesViewModel.expenses.isEmpty || (snapshot?.expensesCount ?? 0) > 0,
            hasRecurringBill: recurringCenterViewModel.activeBillsCount > 0 || (snapshot?.recurringCount ?? 0) > 0
        )
    }

    private var firstLaunchOnboardingDefaultsKey: String? {
        guard let userId = activeUserId ?? bootstrapper.snapshot?.userId else { return nil }
        return "spendwise.onboarding.completed.\(userId)"
    }

    private var firstLaunchOnboardingPersonalization: OnboardingPersonalization {
        guard let userId = activeUserId ?? bootstrapper.snapshot?.userId else {
            return OnboardingPersonalization()
        }
        return OnboardingPersonalizationStore().load(userId: userId) ?? OnboardingPersonalization()
    }

    private func presentFirstLaunchOnboardingIfNeeded() {
        guard stateStore.phase == .ready, activeUserId != nil else { return }
        guard let key = firstLaunchOnboardingDefaultsKey else { return }
        guard !UserDefaults.standard.bool(forKey: key) else { return }

        if firstLaunchOnboardingState.isComplete {
            UserDefaults.standard.set(true, forKey: key)
            return
        }

        router.present(.firstLaunchOnboarding)
        AnalyticsTracker.shared.track(.onboardingShown)
    }

    private func completeFirstLaunchOnboarding(skipped: Bool) {
        if let key = firstLaunchOnboardingDefaultsKey {
            UserDefaults.standard.set(true, forKey: key)
        }
        router.dismiss(.firstLaunchOnboarding)
        AnalyticsTracker.shared.track(.onboardingCompleted(skipped: skipped))
    }

    private func finishFirstLaunchOnboarding(_ personalization: OnboardingPersonalization) {
        if let userId = activeUserId ?? bootstrapper.snapshot?.userId {
            OnboardingPersonalizationStore().save(personalization, userId: userId)
        }

        applyOnboardingCheckIn(personalization.checkIn)
        let destination = personalization.recommendedDestination
        completeFirstLaunchOnboarding(skipped: false)

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            openOnboardingDestination(destination)
        }
    }

    /// Notification access is contextual: the onboarding cards only explain
    /// the benefit; iOS is asked after the user confirms the full setup.
    private func applyOnboardingCheckIn(_ preference: OnboardingCheckInPreference?) {
        guard let preference else { return }

        switch preference {
        case .evening:
            endOfDayReviewPreferences.isEnabled = true
            weeklyDigestPreferences.isEnabled = false
        case .weekly:
            endOfDayReviewPreferences.isEnabled = false
            weeklyDigestPreferences.isEnabled = true
        case .afterSpending, .none:
            endOfDayReviewPreferences.isEnabled = false
            weeklyDigestPreferences.isEnabled = false
        }

        Task {
            await handleEndOfDayReviewPreferenceChange()
            await handleWeeklyDigestPreferenceChange()
        }
    }

    private func openOnboardingDestination(_ destination: OnboardingDestination) {
        switch destination {
        case .home:
            selectedTab = 0
        case .expenseComposer:
            selectedTab = 1
            editingExpense = nil
            composerEntryType = .expense
            router.present(.entryComposer)
        case .budget:
            planSegment = .budget
            selectedTab = 2
            budgetEditPresentationToken += 1
        case .bills:
            planSegment = .bills
            selectedTab = 2
            addBillPresentationToken += 1
        case .split:
            selectedTab = 4
        case .bankConnections:
            router.present(.bankConnections)
        case .walletImport:
            router.present(.walletImportInbox)
        case .currencySettings:
            selectedTab = 3
            settingsCurrencyPickerToken += 1
        }
    }

    private func handleFirstLaunchOnboardingStep(_ step: FirstLaunchOnboardingStep) {
        AnalyticsTracker.shared.track(.onboardingStepSelected(step: step.rawValue))
        router.dismiss(.firstLaunchOnboarding)

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            switch step {
            case .currency:
                selectedTab = 3
                settingsCurrencyPickerToken += 1
            case .budget:
                planSegment = .budget
                selectedTab = 2
                budgetEditPresentationToken += 1
            case .firstExpense:
                selectedTab = 1
                editingExpense = nil
                composerEntryType = .expense
                router.present(.entryComposer)
            case .recurringBill:
                planSegment = .bills
                selectedTab = 2
                addBillPresentationToken += 1
            }
        }
    }

    private func configureTelemetryUser() {
        // Never send email to crash/analytics — it's PII and only the uid is
        // needed to correlate reports.
        CrashReporter.shared.setUser(
            id: activeUserId,
            email: nil,
            currency: activeProfile?.currency
        )
    }

    private var appLockOverlay: some View {
        ZStack {
            Color.black.opacity(0.88)
                .ignoresSafeArea()

            VStack(spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(SpendWiseFont.scaled(size: 42, weight: .semibold))
                    .foregroundStyle(Color(red: 10/255, green: 132/255, blue: 255/255))

                Text("SpendWise Locked")
                    .font(SpendWiseFont.scaled(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Text("Unlock with \(appLockAvailability.label) to continue.")
                    .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .multilineTextAlignment(.center)

                if let appLockErrorMessage {
                    Text(appLockErrorMessage)
                        .font(SpendWiseFont.scaled(size: 13, weight: .medium))
                        .foregroundStyle(Color(red: 255/255, green: 159/255, blue: 10/255))
                        .multilineTextAlignment(.center)
                }

                Button {
                    Task { await authenticateAppLock() }
                } label: {
                    HStack(spacing: 8) {
                        if isAuthenticatingAppLock {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        }
                        Text(isAuthenticatingAppLock ? "Unlocking…" : "Unlock")
                            .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                    }
                    .foregroundStyle(.white)
                    .frame(minWidth: 140)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(Color(red: 10/255, green: 132/255, blue: 255/255))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(isAuthenticatingAppLock)
            }
            .padding(28)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: SpendWiseRadius.xl, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.xl, style: .continuous))
            .padding(.horizontal, 24)
        }
        .transition(.opacity)
    }

    private func setAppLockEnabled(_ enabled: Bool) {
        let availability = appLockAvailability
        guard !enabled || availability.available else {
            appLockEnabled = false
            UserDefaults.standard.set(false, forKey: SpendWiseNativeSecuritySettings.appLockEnabledDefaultsKey)
            return
        }

        appLockEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: SpendWiseNativeSecuritySettings.appLockEnabledDefaultsKey)
        if !enabled {
            shouldRequireUnlockOnActive = false
            isAppLocked = false
            appLockErrorMessage = nil
        }
    }

    private func lockAppIfNeeded() {
        guard appLockEnabled, activeUserId != nil, stateStore.phase == .ready else { return }
        shouldRequireUnlockOnActive = true
        isAppLocked = true
        appLockErrorMessage = nil
    }

    /// Engages the lock the first time the app reaches a ready, signed-in state
    /// this launch, then immediately prompts for Face ID / Touch ID. Runs once
    /// per process (the guard) so ordinary data refreshes — which also prime the
    /// session — never re-lock a user who is mid-task. Call this AFTER the
    /// session is primed but BEFORE the ready UI is revealed, so the overlay is
    /// already up and finances never flash unprotected.
    private func engageAppLockAtLaunchIfNeeded() {
        guard !hasEngagedLaunchLock else { return }
        guard appLockEnabled, activeUserId != nil, stateStore.phase == .ready else { return }
        guard appLockAvailability.available else { return }
        hasEngagedLaunchLock = true
        shouldRequireUnlockOnActive = true
        isAppLocked = true
        appLockErrorMessage = nil
        Task { await authenticateAppLock() }
    }

    private func handleDidBecomeActive() async {
        guard shouldRequireUnlockOnActive, appLockEnabled, activeUserId != nil, stateStore.phase == .ready else {
            return
        }
        await authenticateAppLock()
    }

    /// Refreshes dashboard and expense data if the app was backgrounded for more than 60 seconds.
    private func refreshDataIfStale() async {
        guard let userId = activeUserId, stateStore.phase == .ready, !isAppLocked else { return }
        guard let bgDate = lastBackgroundedAt, Date().timeIntervalSince(bgDate) > 60 else { return }
        lastBackgroundedAt = nil

        let currency = activeProfile?.currency ?? "USD"

        try? await dashboardViewModel.load(userId: userId, month: monthKey, currencyCode: currency)
        await expensesViewModel.load(userId: userId, month: monthKey)
    }

    private func authenticateAppLock() async {
        guard !isAuthenticatingAppLock else { return }
        let availability = appLockAvailability
        guard availability.available else {
            appLockErrorMessage = "This device can’t unlock SpendWise with \(availability.label)."
            return
        }

        isAuthenticatingAppLock = true
        defer { isAuthenticatingAppLock = false }

        do {
            try await evaluateDeviceOwnerAuthentication(reason: "Unlock SpendWise")
            appLockErrorMessage = nil
            shouldRequireUnlockOnActive = false
            withAnimation(.easeInOut(duration: 0.2)) {
                isAppLocked = false
            }
        } catch {
            appLockErrorMessage = error.localizedDescription
            isAppLocked = true
        }
    }

    private func evaluateDeviceOwnerAuthentication(reason: String) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"

        // BIOMETRICS FIRST. `.deviceOwnerAuthentication` silently falls back to
        // the device passcode, which is why the lock used to skip Face ID
        // entirely. When biometrics are enrolled we evaluate the
        // biometrics-ONLY policy and hide the fallback button, so the prompt is
        // Face ID / Touch ID — a failed scan offers "Try Again", never the
        // passcode.
        var biometricsError: NSError?
        let biometricsAvailable = context.canEvaluatePolicy(
            .deviceOwnerAuthenticationWithBiometrics,
            error: &biometricsError
        )

        if biometricsAvailable {
            context.localizedFallbackTitle = ""
            do {
                try await evaluate(
                    context: context,
                    policy: .deviceOwnerAuthenticationWithBiometrics,
                    reason: reason
                )
                return
            } catch let laError as LAError where laError.code == .biometryLockout {
                // Too many failed scans locked biometrics out at the OS level.
                // The only way back in is the device passcode — allow it here
                // so the user isn't permanently stranded out of their data.
                let fallback = LAContext()
                fallback.localizedCancelTitle = "Cancel"
                try await evaluate(
                    context: fallback,
                    policy: .deviceOwnerAuthentication,
                    reason: reason
                )
                return
            }
        }

        // No biometrics enrolled/available on this device — the device
        // passcode is the only lock we can offer.
        var passcodeError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &passcodeError) else {
            throw passcodeError ?? NSError(
                domain: "SpendWiseNativePrototypeHostView",
                code: 400,
                userInfo: [NSLocalizedDescriptionKey: "This device cannot verify you right now."]
            )
        }
        try await evaluate(context: context, policy: .deviceOwnerAuthentication, reason: reason)
    }

    private func evaluate(context: LAContext, policy: LAPolicy, reason: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            context.evaluatePolicy(policy, localizedReason: reason) { success, evaluationError in
                if success {
                    continuation.resume(returning: ())
                } else {
                    continuation.resume(throwing: evaluationError ?? NSError(
                        domain: "SpendWiseNativePrototypeHostView",
                        code: 401,
                        userInfo: [NSLocalizedDescriptionKey: "That unlock did not work. Try again."]
                    ))
                }
            }
        }
    }

    private func loadingView(_ message: String) -> some View {
        SpendWiseLaunchView(message: message)
    }

    /// Branded launch / loading screen. A gently breathing logo over a dark
    /// backdrop with a soft accent glow — so the wait reads as intentional and
    /// premium (and any quick load doesn't flash an empty spinner). Purely
    /// visual: it shows exactly while bootstrap runs, with no artificial delay.
    private struct SpendWiseLaunchView: View {
        let message: String
        @State private var appeared = false
        @State private var pulse = false

        private let accent = Color(red: 10/255, green: 132/255, blue: 255/255)

        var body: some View {
            ZStack {
                Color.black.ignoresSafeArea()

                RadialGradient(
                    colors: [accent.opacity(0.22), .clear],
                    center: .center,
                    startRadius: 4,
                    endRadius: 340
                )
                .ignoresSafeArea()
                .opacity(pulse ? 0.95 : 0.5)

                VStack {
                    Spacer()

                    // The signature IS the logo — same cursive mark as the
                    // launch animation and the Home wordmark.
                    LoadingSignatureMark()
                        .scaleEffect(appeared ? (pulse ? 1.04 : 0.97) : 0.82)
                        .opacity(appeared ? 1 : 0)
                        .shadow(color: accent.opacity(0.35), radius: 26, y: 10)

                    Spacer()

                    VStack(spacing: 12) {
                        ProgressView()
                            .tint(.white.opacity(0.7))
                            .controlSize(.small)
                        Text(message)
                            .font(SpendWiseFont.scaled(size: 14, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .multilineTextAlignment(.center)
                            .contentTransition(.opacity)
                    }
                    .padding(.bottom, 52)
                }
            }
            .onAppear {
                withAnimation(.easeOut(duration: 0.5)) { appeared = true }
                // The bootstrap pulse is decorative — skip the forever loop
                // in Low Power Mode (and if loading hangs offline, don't burn
                // the battery breathing at a blank screen).
                if !ProcessInfo.processInfo.isLowPowerModeEnabled {
                    withAnimation(.easeInOut(duration: 1.7).repeatForever(autoreverses: true)) { pulse = true }
                }
            }
        }
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(SpendWiseFont.scaled(size: 40))
                .foregroundStyle(Color(red: 255/255, green: 159/255, blue: 10/255))

            Text(Strings.Auth.somethingWentWrong)
                .font(SpendWiseFont.scaled(size: 22, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text(message)
                .font(SpendWiseFont.scaled(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .multilineTextAlignment(.center)

            Button {
                Task { await startBootstrap() }
            } label: {
                Text(Strings.Common.tryAgain)
                    .font(SpendWiseFont.scaled(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color(red: 10/255, green: 132/255, blue: 255/255))
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
        .padding(24)
        .frame(maxWidth: 360)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
    }

    private func startBootstrap() async {
        isPreparingInitialExperience = true
        await startupCoordinator.start(month: monthKey)
        guard stateStore.phase == .ready, let snapshot = bootstrapper.snapshot else {
            isPreparingInitialExperience = false
            return
        }
        primeSession(from: snapshot)
        engageAppLockAtLaunchIfNeeded()
        isPreparingInitialExperience = false
        presentFirstLaunchOnboardingIfNeeded()
        scheduleStartupHydration()
    }

    private func handleAuthChange(_ userId: String?) async {
        guard userId != nil else {
            // Fire-and-forget: device-registration cleanup is network work
            // and must never delay flipping the UI back to the auth screen.
            Task { await PushNotificationManager.shared.bindUser(nil) }
            activeUserId = nil
            // Live listeners are per-user: a second account must never
            // inherit the first's feeds, and navigation must not survive a
            // sign-out either.
            container.stopLiveUpdates()
            router.reset()
            TripModeStore.shared.configure(userId: nil)
            activeProfile = nil
            activeProfilePhotoData = nil
            startupHydrationTask?.cancel()
            startupHydrationTask = nil
            CrashReporter.shared.setUser(id: nil, email: nil, currency: nil)
            shouldRequireUnlockOnActive = false
            isAppLocked = false
            appLockErrorMessage = nil
            hasEngagedLaunchLock = false
            isPreparingInitialExperience = false
            stateStore.setPhase(.authRequired)
            #if canImport(SpendWiseNativeCore)
            await BudgetAlertNotificationScheduler.shared.clearPendingBudgetAlerts()
            await BillReminderNotificationScheduler.shared.clearPendingReminders()
            await EndOfDayReviewNotificationScheduler.shared.clearPendingReviewNotifications()
            // Never leave the previous user's finances on the Home Screen
            // widget, and drop any queued widget actions so they can't land
            // in the next account.
            WidgetDataWriter.clear()
            // Sign-out must also destroy the on-device READ caches. These hold
            // the real thing — the month's expenses, the whole Split ledger,
            // friends, group names, the cached profile — and until now nothing
            // erased them here. They were only cleared by AppBootstrapper on a
            // COLD LAUNCH that found no session, so after "Sign Out" the
            // previous account's finances stayed on disk indefinitely: readable
            // in an unencrypted device backup, and still there if the phone
            // changes hands or is handed to someone to "just sign in".
            //
            // Nothing is lost by clearing: every one of these is a cache of
            // server state that rehydrates on the next sign-in.
            // `.shared` named explicitly: these facades no longer default to
            // it, so a test that forgets the argument can't reach — or erase
            // — the real on-device cache. Sign-out genuinely wants the real
            // one, and now says so.
            DashboardSnapshotCache.clear(store: .shared)
            SplitSnapshotCache.clear(store: .shared)
            AppBootstrapper.clearCachedProfile(store: .shared)
            // Detach the cashflow memory so the next account starts from
            // its OWN profile, not the previous user's paydays.
            await CashflowMemoryStore.shared.configure(userId: nil)
            #endif
            return
        }

        isPreparingInitialExperience = true
        await startupCoordinator.start(month: monthKey)
        guard stateStore.phase == .ready, let snapshot = bootstrapper.snapshot else {
            isPreparingInitialExperience = false
            return
        }
        primeSession(from: snapshot)
        engageAppLockAtLaunchIfNeeded()
        isPreparingInitialExperience = false
        presentFirstLaunchOnboardingIfNeeded()
        scheduleStartupHydration()
    }

    private func primeSession(from snapshot: StartupSnapshot) {
        activeUserId = snapshot.userId
        TripModeStore.shared.configure(userId: snapshot.userId)
        activeProfile = snapshot.profile
        activeProfilePhotoData = nil
        configureTelemetryUser()
        // Cashflow memory belongs to the ACCOUNT: attach the signed-in
        // user's profile (local cache instantly, cloud reconcile behind it).
        Task {
            await CashflowMemoryStore.shared.configure(
                userId: snapshot.userId,
                syncService: FirebaseCashflowService()
            )
        }
    }

    private func scheduleStartupHydration() {
        startupHydrationTask?.cancel()
        startupHydrationTask = Task {
            await refreshLoadedData()
            // Cold-launch ordering fix: `didBecomeActive` fires BEFORE auth
            // completes, so its queue drain bails on a nil user and never
            // retries. Drain again now that the session is ready — this is
            // what actually lands Siri/Shortcuts entries (and widget bill
            // actions) on a fresh launch.
            //
            // These three are independent — run them concurrently.
            async let drain: Void = drainSharedActionQueues()
            async let wallet: Void = refreshWalletImport()
            // Load Split early so the tab badge can show waiting friend
            // requests without the user ever opening the tab.
            async let split: Void = { [splitViewModel, activeUserId] in
                if let splitViewModel, let userId = activeUserId {
                    await splitViewModel.load(userId: userId)
                }
            }()
            await drain
            await wallet
            await split
            // SPOTLIGHT: what users remember by name — merchants + groups.
            let merchants = expensesViewModel.expenses.map(\.cleanedMerchantName).filter { !$0.isEmpty }
            let groups = (splitViewModel?.groups ?? []).map { (id: $0.id, name: $0.name) }
            SpendWiseSpotlight.reindex(merchants: merchants, groups: groups)
        }
    }

    private func refreshLoadedData() async {
        guard let snapshot = bootstrapper.snapshot else { return }
        primeSession(from: snapshot)

        let userId = snapshot.userId
        let month = snapshot.month
        let currency = activeProfile?.currency ?? snapshot.profile.currency

        // ---- PHASE 1: CONTENT FIRST, IN PARALLEL ----
        //
        // Everything the user can SEE starts loading immediately and
        // concurrently — one network round-trip of wall time instead of
        // six in a row. The old ordering ran push registration, permission
        // prompts, profile fetch, and category maintenance BEFORE the first
        // content byte, which is why launch sat on empty states until a
        // manual refresh. Chores now run in Phase 2, after first paint.
        var didHavePartialFailure = false

        async let refreshedProfile: UserProfile? = { [authService] in
            try? await authService.loadProfile(userId: userId)
        }()
        async let categoriesLoad: Void = { [categoryViewModel] in
            await categoryViewModel?.load(userId: userId)
        }()
        async let dashboardFailed: Bool = { [dashboardViewModel] in
            do {
                try await dashboardViewModel.load(
                    userId: userId,
                    month: month,
                    currencyCode: currency
                )
                return false
            } catch {
                CrashReporter.shared.record(error, context: "startup.load_dashboard")
                return true
            }
        }()
        async let expensesLoad: Void = { [expensesViewModel] in
            _ = await expensesViewModel.load(userId: userId, month: month)
        }()
        async let recurringLoad: Void = { [recurringCenterViewModel] in
            await recurringCenterViewModel.load(userId: userId)
        }()
        async let budgetLoad: Void = { [budgetViewModel] in
            await budgetViewModel.load(userId: userId)
        }()
        async let goalsLoad: Void = { [goalsViewModel] in
            await goalsViewModel.load(userId: userId)
        }()

        if await dashboardFailed { didHavePartialFailure = true }
        await categoriesLoad
        await expensesLoad
        await recurringLoad
        await budgetLoad
        await goalsLoad

        if let fresh = await refreshedProfile {
            activeProfile = fresh
            configureTelemetryUser()
        } else {
            didHavePartialFailure = true
        }
        activeProfilePhotoData = nil

        // Wire category metadata into the screens that annotate with it.
        if let cats = categoryViewModel?.activeExpenseCategories {
            budgetViewModel.setCategories(cats)
        }
        if let allCats = categoryViewModel?.categories {
            dashboardViewModel.userCategories = allCats
            CategoryIcon.userCategories = allCats
        }

        trainMerchantMemory(from: expensesViewModel.expenses, userId: userId)

        if categoryViewModel?.errorMessage != nil
            || expensesViewModel.errorMessage != nil
            || recurringCenterViewModel.errorMessage != nil
            || budgetViewModel.errorMessage != nil
            || goalsViewModel.errorMessage != nil {
            didHavePartialFailure = true
        }
        if didHavePartialFailure {
            toastManager.show(Strings.Dashboard.partialRefreshFailed, style: .info)
        }

        // ---- PHASE 2: CHORES (after first paint) ----
        //
        // Nothing here changes what's on screen right now; none of it may
        // delay content. Permission prompts included — they read better over
        // a populated dashboard anyway.
        await refreshBudgetAlertAuthorization()
        await refreshBillReminderAuthorization()
        await refreshEndOfDayReviewAuthorization()
        await PushNotificationManager.shared.bindUser(userId)
        // Prompt for push permission once after sign-in. Without this, a user who
        // never enabled a local-notification feature (budget/bill/end-of-day) stays
        // at .notDetermined forever, never registers for APNs, and their device doc
        // is saved with pushEnabled=false — so Split push (and everything else) is
        // silently never delivered. iOS only shows the prompt while status is
        // .notDetermined, so this is effectively a one-time ask.
        await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: true)

        // First-run seeding / migrations. If they ran, categories may have
        // changed — reload once so a brand-new account sees its defaults.
        _ = await prepareStartupMaintenance(userId: userId)
        if categoryViewModel?.categories.isEmpty ?? false {
            await categoryViewModel?.load(userId: userId)
            if let cats = categoryViewModel?.activeExpenseCategories {
                budgetViewModel.setCategories(cats)
            }
            if let allCats = categoryViewModel?.categories {
                dashboardViewModel.userCategories = allCats
                CategoryIcon.userCategories = allCats
            }
        }

        await syncBudgetAlerts()
        await syncBillReminders()
        await syncEndOfDayReviewNotification()
        await syncSafeToSpendNudge()
        await syncWeeklyDigest()
        if firstLaunchOnboardingState.isComplete,
           !router.isPresenting(.firstLaunchOnboarding),
           let key = firstLaunchOnboardingDefaultsKey,
           !UserDefaults.standard.bool(forKey: key) {
            completeFirstLaunchOnboarding(skipped: false)
        }
    }

    private func prepareStartupMaintenance(userId: String) async -> Bool {
        var didFail = false
        do {
            try await categoryService?.seedDefaultCategories(userId: userId)
        } catch {
            didFail = true
        }
        do {
            try await categoryMigration?.migrateIfNeeded(userId: userId)
        } catch {
            didFail = true
        }
        await MerchantMigration.runIfNeeded(userId: userId)
        return didFail
    }

    private func submitNewEntry(
        userId: String,
        draft: ExpenseDraft,
        entryType: EntryType
    ) async -> Bool {
        pendingEntryToast = nil
        var draftToSave = draft
        var createdRecurringRuleId: String?
        var createdRecurringRule: RecurringRule?

        if entryType == .expense,
           draft.isRecurring,
           let frequency = draft.recurringFrequency {
            let ruleId = UUID().uuidString
            let rule = RecurringRule(
                id: ruleId,
                userId: userId,
                note: recurringRuleTitle(for: draft),
                amount: draft.amount,
                category: draft.category,
                categoryId: draft.categoryId,
                currency: draft.currency,
                frequency: frequency,
                startDate: draft.date,
                isActive: true,
                createdAt: Date()
            )
            do {
                try await recurringService.createRecurringRule(userId: userId, rule: rule)
                // The expense being saved IS this rule's first occurrence.
                // Mark it covered before bills recalculate, so the Bills tab
                // never shows it as due and auto-post never doubles it.
                try? await recurringService.recordOccurrenceCovered(
                    userId: userId,
                    recurringRuleId: ruleId,
                    dueDate: draft.date
                )
                await recurringCenterViewModel.applyCreatedRule(rule)
                await expensesViewModel.applyRecurringRules(
                    userId: userId,
                    rules: recurringCenterViewModel.recurringRules
                )
                createdRecurringRuleId = ruleId
                createdRecurringRule = rule
                draftToSave.recurringId = ruleId
                draftToSave.recurringOccurrenceKey =
                    "\(ruleId):\(DayKeyFormatter.dayKey(for: draft.date))"
            } catch {
                if isLikelyOfflineError(error) {
                    draftToSave.isRecurring = false
                    draftToSave.recurringFrequency = nil
                    draftToSave.recurringId = nil
                    draftToSave.recurringOccurrenceKey = nil
                    pendingEntryToast = PendingEntryToast(
                        message: "Expense saved offline. Add the recurring bill when you're back online.",
                        style: .info
                    )
                } else {
                    toastManager.show(userFacingMessage(from: error), style: .error)
                    return false
                }
            }
        }

        let merchantForFeedback = draftToSave.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        let predictedCategory = merchantForFeedback.isEmpty
            ? nil
            : Self.merchantLearner.suggestion(for: merchantForFeedback, userId: userId)?.categoryKey

        let success = await expensesViewModel.addExpense(userId: userId, draft: draftToSave)
        guard success else {
            if let createdRecurringRuleId {
                _ = await recurringCenterViewModel.deleteRule(userId: userId, ruleId: createdRecurringRuleId)
            }
            return false
        }

        // FIRST-RUN WARMTH: the very first entry EVER is a moment, not a row.
        // The DROP animation lands it, the streak flame lights at 1 (via
        // advanceStreak below), and this toast frames what just started.
        // `lastLogDate == nil` is true only before the first-ever log (web
        // included); the defaults flag keeps it once-per-device even if the
        // profile is stale.
        if activeProfile?.lastLogDate == nil,
           !UserDefaults.standard.bool(forKey: SpendWiseFirstRunMoments.firstEntryShownKey) {
            UserDefaults.standard.set(true, forKey: SpendWiseFirstRunMoments.firstEntryShownKey)
            pendingEntryToast = PendingEntryToast(
                message: "Day 1 🔥 — your dashboard builds itself from here",
                style: .success
            )
        }

        if pendingEntryToast == nil {
            pendingEntryToast = PendingEntryToast(
                message: defaultEntryToastMessage(for: draftToSave, entryType: entryType),
                style: .success
            )
        }
        schedulePostEntrySync(recurringChanged: createdRecurringRule != nil)

        // Every confirmed merchant→category pairing trains the on-device
        // suggestion model (manual entries, Siri drains, Wallet approvals
        // all funnel through here).
        recordMerchantCategoryFeedback(
            merchant: merchantForFeedback,
            predictedCategory: predictedCategory,
            correctedCategory: draftToSave.category,
            userId: userId,
            type: entryType
        )

        // Streak: every successful log (manual, Siri, widget, Wallet — they
        // all funnel through here) counts toward today.
        advanceStreak(userId: userId)
        return true
    }

    /// Advances the logging streak, updates the in-memory profile so the
    /// Home chip moves instantly, and persists to the user doc. Same-day
    /// repeat logs are a no-op — one write per day, maximum.
    private func advanceStreak(userId: String) {
        guard var profile = activeProfile, profile.id == userId else { return }
        if let last = profile.lastLogDate, Calendar.current.isDateInToday(last),
           profile.currentStreak > 0 {
            return
        }
        let next = StreakCalculator.advance(
            StreakState(
                currentStreak: profile.currentStreak,
                longestStreak: profile.longestStreak,
                lastLogDate: profile.lastLogDate
            )
        )
        profile.currentStreak = next.currentStreak
        profile.longestStreak = next.longestStreak
        profile.lastLogDate = next.lastLogDate
        activeProfile = profile
        AnalyticsTracker.shared.track(.streakDayCompleted(
            length: next.currentStreak,
            isRecord: next.currentStreak > 1 && next.currentStreak >= next.longestStreak
        ))
        Task { [authService] in
            try? await authService.updateStreak(userId: userId, streak: next)
        }
    }

    private func submitEditedEntry(
        userId: String,
        existingExpense: Expense,
        draft: ExpenseDraft
    ) async -> Bool {
        var patch = ExpensePatch(
            amount: draft.amount,
            amountHome: draft.amountHome,
            exchangeRate: draft.exchangeRate,
            category: draft.category,
            categoryId: draft.categoryId,
            note: draft.note,
            merchant: draft.merchant.isEmpty ? nil : draft.merchant,
            date: draft.date,
            currency: draft.currency,
            type: draft.type,
            isRecurring: draft.type == .expense ? draft.isRecurring : false
        )

        guard draft.type == .expense else {
            let success = await expensesViewModel.updateExpense(
                userId: userId,
                expenseId: existingExpense.id,
                patch: patch
            )
            if success {
                schedulePostEntrySync(recurringChanged: false)
            }
            return success
        }

        let existingRule = await recurringRule(for: userId, recurringId: existingExpense.recurringId)
        var createdRuleId: String?
        var deletedRuleForRollback: RecurringRule?
        var updatedRuleRollback: RecurringRule?

        do {
            let feedbackMerchant = draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? existingExpense.cleanedMerchantName
                : draft.merchant
            let existingIdentity = MerchantIdentityResolver.identity(for: existingExpense)
            let updatedIdentity = MerchantIdentityResolver.identity(
                forMerchant: feedbackMerchant,
                category: draft.category,
                type: draft.type
            )
            let predictedCategory: String? = {
                guard draft.type == .expense else { return nil }
                let normalizedExistingCategory = existingExpense.category
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                let normalizedDraftCategory = draft.category
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                if normalizedExistingCategory != normalizedDraftCategory,
                   (updatedIdentity?.id ?? existingIdentity.id) == existingIdentity.id {
                    return existingExpense.category
                }
                return Self.merchantLearner.suggestion(for: feedbackMerchant, userId: userId)?.categoryKey
            }()

            if draft.isRecurring {
                let resolvedFrequency = draft.recurringFrequency ?? existingRule?.frequency
                guard let resolvedFrequency else {
                    toastManager.show("This bill's schedule is still loading. Choose a frequency or try again in a moment.", style: .error)
                    return false
                }
                let ruleTitle = recurringRuleTitle(for: draft)

                if let ruleId = existingExpense.recurringId {
                    let updatedRule = RecurringRule(
                        id: ruleId,
                        userId: userId,
                        note: ruleTitle,
                        amount: draft.amount,
                        category: draft.category,
                        categoryId: draft.categoryId,
                        currency: draft.currency,
                        frequency: resolvedFrequency,
                        startDate: draft.date,
                        isActive: true,
                        createdAt: existingRule?.createdAt
                    )
                    if let existingRule {
                        updatedRuleRollback = existingRule
                    }
                    try await recurringService.updateRecurringRule(userId: userId, rule: updatedRule)
                    try? await recurringService.recordOccurrenceCovered(
                        userId: userId,
                        recurringRuleId: ruleId,
                        dueDate: draft.date
                    )
                    await recurringCenterViewModel.applyUpdatedRule(updatedRule)
                    patch.recurringId = ruleId
                    patch.recurringOccurrenceKey =
                        "\(ruleId):\(DayKeyFormatter.dayKey(for: draft.date))"
                } else {
                    let ruleId = UUID().uuidString
                    let newRule = RecurringRule(
                        id: ruleId,
                        userId: userId,
                        note: ruleTitle,
                        amount: draft.amount,
                        category: draft.category,
                        categoryId: draft.categoryId,
                        currency: draft.currency,
                        frequency: resolvedFrequency,
                        startDate: draft.date,
                        isActive: true,
                        createdAt: Date()
                    )
                    try await recurringService.createRecurringRule(userId: userId, rule: newRule)
                    // The edited expense already covers this rule's first
                    // occurrence — claim it so auto-post and the Bills tab
                    // don't create a twin.
                    try? await recurringService.recordOccurrenceCovered(
                        userId: userId,
                        recurringRuleId: ruleId,
                        dueDate: draft.date
                    )
                    await recurringCenterViewModel.applyCreatedRule(newRule)
                    createdRuleId = ruleId
                    patch.recurringId = ruleId
                    patch.recurringOccurrenceKey =
                        "\(ruleId):\(DayKeyFormatter.dayKey(for: draft.date))"
                }
            } else {
                patch.recurringId = nil
                if let existingRecurringId = existingExpense.recurringId {
                    if let existingRule {
                        deletedRuleForRollback = existingRule
                    }
                    try await recurringService.deleteRecurringRule(userId: userId, ruleId: existingRecurringId)
                    await recurringCenterViewModel.applyDeletedRule(userId: userId, ruleId: existingRecurringId)
                }
            }

            let success = await expensesViewModel.updateExpense(
                userId: userId,
                expenseId: existingExpense.id,
                patch: patch
            )

            if success {
                await expensesViewModel.applyRecurringRules(
                    userId: userId,
                    rules: recurringCenterViewModel.recurringRules
                )
                schedulePostEntrySync(recurringChanged: draft.isRecurring || existingExpense.recurringId != nil)
                // Category edits are the highest-value training signal —
                // they're explicit corrections.
                recordMerchantCategoryFeedback(
                    merchant: feedbackMerchant,
                    predictedCategory: predictedCategory,
                    correctedCategory: draft.category,
                    userId: userId,
                    type: draft.type
                )
                return true
            }

            if let createdRuleId {
                try? await recurringService.deleteRecurringRule(userId: userId, ruleId: createdRuleId)
                await recurringCenterViewModel.applyDeletedRule(userId: userId, ruleId: createdRuleId)
            }
            if let deletedRuleForRollback {
                try? await recurringService.createRecurringRule(userId: userId, rule: deletedRuleForRollback)
                await recurringCenterViewModel.applyCreatedRule(deletedRuleForRollback)
            }
            if let updatedRuleRollback {
                try? await recurringService.updateRecurringRule(userId: userId, rule: updatedRuleRollback)
                await recurringCenterViewModel.applyUpdatedRule(updatedRuleRollback)
            }
            return false
        } catch {
            if let createdRuleId {
                try? await recurringService.deleteRecurringRule(userId: userId, ruleId: createdRuleId)
                await recurringCenterViewModel.applyDeletedRule(userId: userId, ruleId: createdRuleId)
            }
            if let deletedRuleForRollback {
                try? await recurringService.createRecurringRule(userId: userId, rule: deletedRuleForRollback)
                await recurringCenterViewModel.applyCreatedRule(deletedRuleForRollback)
            }
            if let updatedRuleRollback {
                try? await recurringService.updateRecurringRule(userId: userId, rule: updatedRuleRollback)
                await recurringCenterViewModel.applyUpdatedRule(updatedRuleRollback)
            }
            toastManager.show(error.localizedDescription, style: .error)
            return false
        }
    }

    private func recurringRuleTitle(for draft: ExpenseDraft) -> String {
        let merchant = draft.merchant.trimmingCharacters(in: .whitespacesAndNewlines)
        if !merchant.isEmpty {
            return merchant
        }

        let note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty {
            return note
        }

        let fallback = draft.category.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "Recurring Bill" : fallback
    }

    private func recurringRule(
        for userId: String,
        recurringId: String?
    ) async -> RecurringRule? {
        guard let recurringId, !recurringId.isEmpty else { return nil }
        if let cached = expensesViewModel.recurringRules.first(where: { $0.id == recurringId }) {
            return cached
        }
        return try? await recurringService
            .recurringRules(userId: userId)
            .first(where: { $0.id == recurringId })
    }

    private func defaultEntryToastMessage(for draft: ExpenseDraft, entryType: EntryType) -> String {
        if entryType == .income {
            return "Income added"
        }
        return draft.isRecurring ? "Expense and recurring bill added" : "Expense added"
    }

    private func schedulePostEntrySync(recurringChanged: Bool) {
        Task {
            if recurringChanged {
                await syncBillReminders()
            }
            await syncEndOfDayReviewNotification()
        }
    }

    private func consumePendingEntryToast(
        fallbackMessage: String,
        fallbackStyle: ToastStyle
    ) -> PendingEntryToast {
        defer { pendingEntryToast = nil }
        return pendingEntryToast ?? PendingEntryToast(message: fallbackMessage, style: fallbackStyle)
    }

    private func userFacingMessage(from error: Error) -> String {
        if let localized = error as? LocalizedError,
           let description = localized.errorDescription,
           !description.isEmpty {
            return description
        }

        let fallback = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return fallback.isEmpty ? "SpendWise could not finish that update. Try again in a moment." : fallback
    }

    /// Whether a failed write should be parked and replayed rather than
    /// rolled back. Delegates to `BackendFailureClassifier`, which decides on
    /// status codes alone — this used to match English words in
    /// `localizedDescription`, so on a non-English device an ordinary offline
    /// failure read as a permanent rejection and the write was discarded.
    private func isLikelyOfflineError(_ error: Error) -> Bool {
        BackendFailureClassifier.isTransient(error)
    }

    private func refreshBudgetAlertAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await BudgetAlertNotificationScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings if you want budget alerts."
                : "Alerts are scheduled on this device from your latest loaded month."
            budgetAlertPreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleBudgetAlertPreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BudgetAlertAuthorizationStatus
        if budgetAlertPreferences.isEnabled {
            status = await BudgetAlertNotificationScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await BudgetAlertNotificationScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "Budget alerts are off in iPhone Settings. Turn notifications on there to use them."
                : "Budget alerts use the latest month saved on this device."
            budgetAlertPreferences.updateAuthorizationStatus(status, message: message)
            if budgetAlertPreferences.isEnabled && !status.isAuthorized {
                budgetAlertPreferences.isEnabled = false
            }
        }

        if !budgetAlertPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use budget alerts.", style: .error)
            }
            await BudgetAlertNotificationScheduler.shared.clearPendingBudgetAlerts()
            return
        }

        if status.isAuthorized {
            await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: false)
            toastManager.show("Budget alerts enabled", style: .success)
            await syncBudgetAlerts()
        }
        #endif
    }

    private func refreshBillReminderAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await BillReminderNotificationScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings to receive recurring bill reminders."
                : "Bill reminders include quick actions to mark paid, snooze, or skip this month."
            billReminderPreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleBillReminderPreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BillReminderAuthorizationStatus
        if billReminderPreferences.isEnabled {
            status = await BillReminderNotificationScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await BillReminderNotificationScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "Bill reminders are off in iPhone Settings. Turn notifications on there to use them."
                : "Bill reminders are ready with actions to mark paid, snooze, or skip."
            billReminderPreferences.updateAuthorizationStatus(status, message: message)
            if billReminderPreferences.isEnabled && !status.isAuthorized {
                billReminderPreferences.isEnabled = false
            }
        }

        if !billReminderPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use bill reminders.", style: .error)
            }
            await BillReminderNotificationScheduler.shared.clearPendingReminders()
            return
        }

        if status.isAuthorized {
            await PushNotificationManager.shared.ensureAuthorizationAndRegister(promptIfNeeded: false)
            toastManager.show("Bill reminders enabled", style: .success)
            await syncBillReminders()
        }
        #endif
    }

    private func refreshEndOfDayReviewAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await EndOfDayReviewNotificationScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings to receive daily reviews."
                : "Daily reviews are scheduled from today's latest SpendWise activity."
            endOfDayReviewPreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleEndOfDayReviewPreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BudgetAlertAuthorizationStatus
        if endOfDayReviewPreferences.isEnabled {
            status = await EndOfDayReviewNotificationScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await EndOfDayReviewNotificationScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "Daily reviews are off in iPhone Settings. Turn notifications on there to use them."
                : "Daily reviews will ask what SpendWise may have missed each evening."
            endOfDayReviewPreferences.updateAuthorizationStatus(status, message: message)
            if endOfDayReviewPreferences.isEnabled && !status.isAuthorized {
                endOfDayReviewPreferences.isEnabled = false
            }
        }

        if !endOfDayReviewPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use daily reviews.", style: .error)
            }
            await EndOfDayReviewNotificationScheduler.shared.clearPendingReviewNotifications()
            return
        }

        if status.isAuthorized {
            toastManager.show("Daily review notification enabled", style: .success)
            await syncEndOfDayReviewNotification()
        }
        #endif
    }

    private func syncBudgetAlerts() async {
        #if canImport(SpendWiseNativeCore)
        guard budgetAlertPreferences.isEnabled else {
            await BudgetAlertNotificationScheduler.shared.clearPendingBudgetAlerts()
            return
        }

        let insights = dashboardViewModel.budgetInsights ?? budgetViewModel.insights
        let currencyCode = activeProfile?.currency ?? "USD"
        let activeMonth = dashboardViewModel.budgetInsights?.month ?? budgetViewModel.insights?.month ?? monthKey

        await BudgetAlertNotificationScheduler.shared.syncAlerts(
            month: activeMonth,
            currencyCode: currencyCode,
            insights: insights,
            preferences: budgetAlertPreferences.snapshot
        )
        #endif
    }

    private func scheduleBillReminderSync() {
        billReminderSyncTask?.cancel()
        billReminderSyncTask = Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            guard !Task.isCancelled else { return }
            await syncBillReminders()
        }
    }

    private func syncBillReminders() async {
        #if canImport(SpendWiseNativeCore)
        guard billReminderPreferences.isEnabled else {
            await BillReminderNotificationScheduler.shared.clearPendingReminders()
            return
        }
        guard let userId = activeUserId else {
            await BillReminderNotificationScheduler.shared.clearPendingReminders()
            return
        }

        await BillReminderNotificationScheduler.shared.syncReminders(
            userId: userId,
            bills: dashboardViewModel.upcomingBills,
            preferences: billReminderPreferences.snapshot
        )
        #endif
    }

    private func syncEndOfDayReviewNotification() async {
        #if canImport(SpendWiseNativeCore)
        guard endOfDayReviewPreferences.isEnabled else {
            await EndOfDayReviewNotificationScheduler.shared.clearPendingReviewNotifications()
            return
        }
        guard activeUserId != nil else {
            await EndOfDayReviewNotificationScheduler.shared.clearPendingReviewNotifications()
            return
        }

        await EndOfDayReviewNotificationScheduler.shared.syncReviewNotification(
            snapshot: dashboardViewModel.endOfDayReviewSnapshot(
                currencyCode: activeProfile?.currency ?? "USD"
            ),
            preferences: endOfDayReviewPreferences.snapshot
        )
        #endif
    }

    // MARK: - Safe-to-spend nudge

    private func refreshSafeToSpendNudgeAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await SafeToSpendNudgeScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings to get your daily safe-to-spend nudge."
                : "A morning nudge shows what you can spend today and stay on track."
            safeToSpendNudgePreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleSafeToSpendNudgePreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BudgetAlertAuthorizationStatus
        if safeToSpendNudgePreferences.isEnabled {
            status = await SafeToSpendNudgeScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await SafeToSpendNudgeScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "Daily nudges are off in iPhone Settings. Turn notifications on there to use them."
                : "You'll get a morning nudge with today's safe-to-spend amount."
            safeToSpendNudgePreferences.updateAuthorizationStatus(status, message: message)
            if safeToSpendNudgePreferences.isEnabled && !status.isAuthorized {
                safeToSpendNudgePreferences.isEnabled = false
            }
        }

        if !safeToSpendNudgePreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use the daily nudge.", style: .error)
            }
            await SafeToSpendNudgeScheduler.shared.clearPendingNudges()
            return
        }

        if status.isAuthorized {
            toastManager.show("Daily safe-to-spend nudge enabled", style: .success)
            await syncSafeToSpendNudge()
        }
        #endif
    }

    private func syncSafeToSpendNudge() async {
        #if canImport(SpendWiseNativeCore)
        guard safeToSpendNudgePreferences.isEnabled else {
            await SafeToSpendNudgeScheduler.shared.clearPendingNudges()
            return
        }
        guard activeUserId != nil else {
            await SafeToSpendNudgeScheduler.shared.clearPendingNudges()
            return
        }

        let snapshot = SafeToSpendSnapshot(
            safeToSpendToday: dashboardViewModel.budgetInsights?.safeToSpendToday ?? 0,
            currencyCode: activeProfile?.currency ?? "USD"
        )
        await SafeToSpendNudgeScheduler.shared.syncNudge(
            snapshot: snapshot,
            preferences: safeToSpendNudgePreferences.snapshot
        )
        #endif
    }

    // MARK: - Weekly insight digest

    private func refreshWeeklyDigestAuthorization() async {
        #if canImport(SpendWiseNativeCore)
        let status = await WeeklyInsightDigestScheduler.shared.authorizationStatus()
        await MainActor.run {
            let message = status == .denied
                ? "Turn notifications back on in iPhone Settings to receive your weekly digest."
                : "A short written recap of your week arrives once a week."
            weeklyDigestPreferences.updateAuthorizationStatus(status, message: message)
        }
        #endif
    }

    private func handleWeeklyDigestPreferenceChange() async {
        #if canImport(SpendWiseNativeCore)
        let status: BudgetAlertAuthorizationStatus
        if weeklyDigestPreferences.isEnabled {
            status = await WeeklyInsightDigestScheduler.shared.requestAuthorizationIfNeeded()
        } else {
            status = await WeeklyInsightDigestScheduler.shared.authorizationStatus()
        }

        await MainActor.run {
            let message = status == .denied
                ? "The weekly digest is off in iPhone Settings. Turn notifications on there to use it."
                : "You'll get a short written recap of your week, once a week."
            weeklyDigestPreferences.updateAuthorizationStatus(status, message: message)
            if weeklyDigestPreferences.isEnabled && !status.isAuthorized {
                weeklyDigestPreferences.isEnabled = false
            }
        }

        if !weeklyDigestPreferences.isEnabled {
            if status == .denied {
                toastManager.show("Turn on notifications in iPhone Settings to use the weekly digest.", style: .error)
            }
            await WeeklyInsightDigestScheduler.shared.clearPendingDigests()
            return
        }

        if status.isAuthorized {
            toastManager.show("Weekly digest enabled", style: .success)
            await syncWeeklyDigest()
        }
        #endif
    }

    private func syncWeeklyDigest() async {
        #if canImport(SpendWiseNativeCore)
        guard weeklyDigestPreferences.isEnabled else {
            await WeeklyInsightDigestScheduler.shared.clearPendingDigests()
            return
        }
        guard activeUserId != nil else {
            await WeeklyInsightDigestScheduler.shared.clearPendingDigests()
            return
        }

        let currencyCode = activeProfile?.currency ?? "USD"
        var lines = SpendWiseNoticedCalculator.notices(
            budgetInsights: dashboardViewModel.budgetInsights,
            monthOverMonthInsights: dashboardViewModel.monthOverMonthInsights,
            upcomingBills: dashboardViewModel.upcomingBills,
            avoidableSpendSummary: dashboardViewModel.avoidableSpendSummary,
            merchantInsights: dashboardViewModel.merchantInsights,
            monthlyRecap: dashboardViewModel.monthlyRecap,
            currencyCode: currencyCode,
            isCurrentMonth: true
        ).map(\.text)

        if let vm = splitViewModel {
            lines += SpendWiseNoticedCalculator.splitNotices(
                balances: vm.friendBalances,
                expenses: vm.expenses,
                settlements: vm.settlements,
                currentUid: activeUserId ?? "",
                currencyCode: currencyCode
            ).map(\.text)
        }

        await WeeklyInsightDigestScheduler.shared.syncDigest(
            noticeLines: lines,
            preferences: weeklyDigestPreferences.snapshot
        )
        #endif
    }

    private func handlePushNavigation(_ destination: String) {
        switch destination {
        case "add", "add-expense":
            // Widget "+" deep link → straight into the Smart Add composer.
            selectedTab = 0
            editingExpense = nil
            composerEntryType = .expense
            router.present(.entryComposer)
        case "home":
            selectedTab = 0
        case "ledger", "activity":
            selectedTab = 1
        case "plan":
            selectedTab = 2
        case "budget":
            planSegment = .budget
            selectedTab = 2
        case "goals":
            planSegment = .goals
            selectedTab = 2
        case "bills":
            planSegment = .bills
            selectedTab = 2
        case "settings":
            selectedTab = 3
        case "split", "split-tab":
            selectedTab = 4
        case let dest where dest.hasPrefix("add-friend:"):
            // Invite link tapped: land on Split and send the request.
            withAnimation { selectedTab = 4 }
            let inviterUid = String(dest.dropFirst("add-friend:".count))
            // DO NOT auto-send. Invite links can be fired from Safari, a QR
            // code, or another app, so acting silently would let a crafted
            // link make the user request a stranger. Stage it and ask first.
            if let userId = activeUserId, inviterUid != userId, !inviterUid.isEmpty {
                pendingFriendInviteUid = inviterUid
            }
        case let dest where dest.hasPrefix("merchant:"):
            // Spotlight: straight to the merchant's diary page.
            selectedTab = 0
            presentMerchantDetail(String(dest.dropFirst("merchant:".count)))
        case let dest where dest.hasPrefix("group:"):
            // "Rahul added ₹450 in Goa" lands INSIDE Goa.
            pendingSplitGroupId = String(dest.dropFirst("group:".count))
            selectedTab = 4
        case "add_expense":
            selectedTab = 1
            editingExpense = nil
            composerEntryType = .expense
            router.present(.entryComposer)
        default:
            break
        }
    }
}

/// The cursive brand mark used on the bootstrap loading screen — kept as
/// its own tiny view so the (large) host body stays cheap to type-check.
private struct LoadingSignatureMark: View {
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Spend")
                .foregroundStyle(Color.white)
            Text("Wise")
                .foregroundStyle(
                    LinearGradient(
                        colors: [SpendWiseColors.accentBlue, SpendWiseColors.accentCyan],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .font(.custom("SnellRoundhand-Black", size: 40))
    }
}

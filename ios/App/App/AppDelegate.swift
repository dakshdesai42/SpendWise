import UIKit
import Capacitor
import WebKit
import ObjectiveC.runtime
import LocalAuthentication
import UniformTypeIdentifiers

@UIApplicationMain
class AppDelegate: UIResponder, UIApplicationDelegate {

    var window: UIWindow?
    private var didConfigureRootWebView = false

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window?.backgroundColor = .black
        DispatchQueue.main.async { [weak self] in
            self?.configureRootWebView()
        }
        return true
    }

    func applicationWillResignActive(_ application: UIApplication) {
        // Sent when the application is about to move from active to inactive state. This can occur for certain types of temporary interruptions (such as an incoming phone call or SMS message) or when the user quits the application and it begins the transition to the background state.
        // Use this method to pause ongoing tasks, disable timers, and invalidate graphics rendering callbacks. Games should use this method to pause the game.
    }

    func applicationDidEnterBackground(_ application: UIApplication) {
        // Use this method to release shared resources, save user data, invalidate timers, and store enough application state information to restore your application to its current state in case it is terminated later.
        // If your application supports background execution, this method is called instead of applicationWillTerminate: when the user quits.
    }

    func applicationWillEnterForeground(_ application: UIApplication) {
        // Called as part of the transition from the background to the active state; here you can undo many of the changes made on entering the background.
    }

    func applicationDidBecomeActive(_ application: UIApplication) {
        // Re-apply tuning after lifecycle transitions (keyboard/orientation/background).
        configureRootWebView()
    }

    func applicationWillTerminate(_ application: UIApplication) {
        // Called when the application is about to terminate. Save data if appropriate. See also applicationDidEnterBackground:.
    }

    func application(_ app: UIApplication, open url: URL, options: [UIApplication.OpenURLOptionsKey: Any] = [:]) -> Bool {
        // Called when the app was launched with a url. Feel free to add additional processing here,
        // but if you want the App API to support tracking app url opens, make sure to keep this call
        return ApplicationDelegateProxy.shared.application(app, open: url, options: options)
    }

    func application(_ application: UIApplication, continue userActivity: NSUserActivity, restorationHandler: @escaping ([UIUserActivityRestoring]?) -> Void) -> Bool {
        // Called when the app was launched with an activity, including Universal Links.
        // Feel free to add additional processing here, but if you want the App API to support
        // tracking app url opens, make sure to keep this call
        return ApplicationDelegateProxy.shared.application(application, continue: userActivity, restorationHandler: restorationHandler)
    }

    private func configureRootWebView() {
        guard !didConfigureRootWebView else { return }

        guard
            let rootView = window?.rootViewController?.view,
            let webView = findWebView(in: rootView)
        else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.configureRootWebView()
            }
            return
        }

        didConfigureRootWebView = true

        webView.backgroundColor = .black
        webView.isOpaque = false

        let scrollView = webView.scrollView
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bounces = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.contentInset = .zero
        scrollView.scrollIndicatorInsets = .zero
    }

    private func findWebView(in view: UIView) -> WKWebView? {
        if let webView = view as? WKWebView {
            return webView
        }
        for subview in view.subviews {
            if let webView = findWebView(in: subview) {
                return webView
            }
        }
        return nil
    }

}

private enum SpendWiseTabItem: String, CaseIterable {
    case dashboard = "/dashboard"
    case expenses = "/expenses"
    case budgets = "/budgets"
    case settings = "/settings"

    var title: String {
        switch self {
        case .dashboard: return "Home"
        case .expenses: return "Expenses"
        case .budgets: return "Budgets"
        case .settings: return "Settings"
        }
    }

    var symbolName: String {
        switch self {
        case .dashboard: return "house.fill"
        case .expenses: return "creditcard.fill"
        case .budgets: return "chart.pie.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

class SpendWiseBridgeViewController: CAPBridgeViewController, WKScriptMessageHandler, UIDocumentPickerDelegate {
    private let routeHandlerName = "spendwiseRoute"
    private let modalHandlerName = "spendwiseModal"
    private let toastHandlerName = "spendwiseToast"
    private let confirmHandlerName = "spendwiseConfirm"
    private let csvImportHandlerName = "spendwiseCSVImport"
    private let demoModeHandlerName = "spendwiseDemoMode"
    private let biometricHandlerName = "spendwiseBiometric"
    private let confirmResponseEventName = "spendwise-native-confirm-response"
    private let csvImportResponseEventName = "spendwise-native-csv-import-response"
    private let demoModeResponseEventName = "spendwise-native-demo-mode-response"
    private let biometricResponseEventName = "spendwise-native-biometric-response"
    private let biometricEnabledDefaultsKey = "spendwise.biometric.enabled"
    private let demoModeEnabledDefaultsKey = "spendwise.demo.enabled"
    // Keep iOS visual navigation aligned with the web design system.
    // Set to true only when intentionally using the custom native tab chrome.
    private let useNativeTabBar = false
    private var attachedMessageHandlers = false
    private weak var routeUserContentController: WKUserContentController?

    private var tabContainerView: UIView?
    private var tabButtons: [SpendWiseTabItem: UIButton] = [:]
    private var selectedTab: SpendWiseTabItem = .dashboard
    private var isTabBarHiddenForKeyboard = false
    private var isTabBarHiddenForModal = false
    private var isTabBarHiddenForRoute = false
    private var isTabBarCurrentlyHidden = false
    private var biometricLockOverlay: UIVisualEffectView?
    private var biometricUnlockButton: UIButton?
    private var isBiometricPromptInFlight = false
    private var isBiometricLocked = false
    private var pendingCSVImportRequestId: String?
    private var activeToastView: NativeToastBannerView?
    private var pendingToastPayloads: [NativeToastPayload] = []
    private var lastInjectedInsets = UIEdgeInsets(top: -1, left: 0, bottom: 0, right: 0)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        configureRootWebView()
        if useNativeTabBar {
            setupNativeTabBar()
            setupNativeTabSwipeGestures()
        }
        setupBiometricLockOverlay()
        observeKeyboardVisibility()
        observeAppLifecycle()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        attachMessageHandlersIfNeeded()
        injectSafeAreaInsets()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        injectSafeAreaInsets()
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        injectSafeAreaInsets()
    }

    deinit {
        if attachedMessageHandlers {
            routeUserContentController?.removeScriptMessageHandler(forName: routeHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: modalHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: toastHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: confirmHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: csvImportHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: demoModeHandlerName)
            routeUserContentController?.removeScriptMessageHandler(forName: biometricHandlerName)
        }
        NotificationCenter.default.removeObserver(self)
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch message.name {
        case routeHandlerName:
            handleRouteMessage(message.body)
        case modalHandlerName:
            handleModalMessage(message.body)
        case toastHandlerName:
            handleToastMessage(message.body)
        case confirmHandlerName:
            handleConfirmMessage(message.body)
        case csvImportHandlerName:
            handleCSVImportMessage(message.body)
        case demoModeHandlerName:
            handleDemoModeMessage(message.body)
        case biometricHandlerName:
            handleBiometricMessage(message.body)
        default:
            break
        }
    }

    private func configureRootWebView() {
        guard let webView = bridge?.webView else { return }
        webView.backgroundColor = .black
        webView.isOpaque = false

        let scrollView = webView.scrollView
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.bounces = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.keyboardDismissMode = .interactive
        scrollView.contentInset = .zero
        scrollView.scrollIndicatorInsets = .zero
    }

    private func injectSafeAreaInsets() {
        guard let webView = bridge?.webView else { return }
        let insets = view.safeAreaInsets
        guard insets != lastInjectedInsets else { return }
        lastInjectedInsets = insets
        let script = """
        (function() {
          var s = document.documentElement.style;
          s.setProperty('--native-safe-area-top', '\(insets.top)px');
          s.setProperty('--native-safe-area-bottom', '\(insets.bottom)px');
          s.setProperty('--native-safe-area-left', '\(insets.left)px');
          s.setProperty('--native-safe-area-right', '\(insets.right)px');
        })();
        """
        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func attachMessageHandlersIfNeeded() {
        guard !attachedMessageHandlers, let webView = bridge?.webView else { return }
        let userContentController = webView.configuration.userContentController
        if useNativeTabBar {
            userContentController.removeScriptMessageHandler(forName: routeHandlerName)
        }
        userContentController.removeScriptMessageHandler(forName: modalHandlerName)
        userContentController.removeScriptMessageHandler(forName: toastHandlerName)
        userContentController.removeScriptMessageHandler(forName: confirmHandlerName)
        userContentController.removeScriptMessageHandler(forName: csvImportHandlerName)
        userContentController.removeScriptMessageHandler(forName: demoModeHandlerName)
        userContentController.removeScriptMessageHandler(forName: biometricHandlerName)
        if useNativeTabBar {
            userContentController.add(self, name: routeHandlerName)
        }
        userContentController.add(self, name: modalHandlerName)
        userContentController.add(self, name: toastHandlerName)
        userContentController.add(self, name: confirmHandlerName)
        userContentController.add(self, name: csvImportHandlerName)
        userContentController.add(self, name: demoModeHandlerName)
        userContentController.add(self, name: biometricHandlerName)
        routeUserContentController = userContentController
        attachedMessageHandlers = true
    }

    private func setupNativeTabBar() {
        let container = UIView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.backgroundColor = .clear
        container.layer.zPosition = 999
        view.addSubview(container)
        tabContainerView = container

        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            container.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            container.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -6),
            container.heightAnchor.constraint(equalToConstant: 84),
        ])

        let materialView = UIVisualEffectView(effect: makeLiquidTabEffect())
        materialView.translatesAutoresizingMaskIntoConstraints = false
        materialView.clipsToBounds = true
        materialView.layer.cornerRadius = 26
        materialView.layer.cornerCurve = .continuous
        materialView.layer.borderColor = UIColor.white.withAlphaComponent(0.22).cgColor
        materialView.layer.borderWidth = 1
        container.addSubview(materialView)

        NSLayoutConstraint.activate([
            materialView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            materialView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            materialView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            materialView.heightAnchor.constraint(equalToConstant: 64),
        ])

        let sheen = SheenOverlayView()
        sheen.translatesAutoresizingMaskIntoConstraints = false
        sheen.isUserInteractionEnabled = false
        materialView.contentView.addSubview(sheen)

        NSLayoutConstraint.activate([
            sheen.leadingAnchor.constraint(equalTo: materialView.contentView.leadingAnchor),
            sheen.trailingAnchor.constraint(equalTo: materialView.contentView.trailingAnchor),
            sheen.topAnchor.constraint(equalTo: materialView.contentView.topAnchor),
            sheen.bottomAnchor.constraint(equalTo: materialView.contentView.bottomAnchor),
        ])

        let leftStack = UIStackView()
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        leftStack.axis = .horizontal
        leftStack.spacing = 4
        leftStack.distribution = .fillEqually

        let rightStack = UIStackView()
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.axis = .horizontal
        rightStack.spacing = 4
        rightStack.distribution = .fillEqually

        materialView.contentView.addSubview(leftStack)
        materialView.contentView.addSubview(rightStack)

        NSLayoutConstraint.activate([
            leftStack.leadingAnchor.constraint(equalTo: materialView.contentView.leadingAnchor, constant: 8),
            leftStack.centerYAnchor.constraint(equalTo: materialView.contentView.centerYAnchor),
            leftStack.trailingAnchor.constraint(equalTo: materialView.contentView.centerXAnchor, constant: -36),
            leftStack.heightAnchor.constraint(equalToConstant: 52),

            rightStack.leadingAnchor.constraint(equalTo: materialView.contentView.centerXAnchor, constant: 36),
            rightStack.centerYAnchor.constraint(equalTo: materialView.contentView.centerYAnchor),
            rightStack.trailingAnchor.constraint(equalTo: materialView.contentView.trailingAnchor, constant: -8),
            rightStack.heightAnchor.constraint(equalToConstant: 52),

            leftStack.widthAnchor.constraint(equalTo: rightStack.widthAnchor),
        ])

        let tabOrder: [SpendWiseTabItem] = [.dashboard, .expenses, .budgets, .settings]
        for (index, item) in tabOrder.enumerated() {
            let button = makeTabButton(for: item)
            tabButtons[item] = button
            if index < 2 {
                leftStack.addArrangedSubview(button)
            } else {
                rightStack.addArrangedSubview(button)
            }
        }

        let addButton = UIButton(type: .system)
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.setImage(UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 27, weight: .bold)), for: .normal)
        addButton.tintColor = .white
        addButton.backgroundColor = UIColor.systemBlue
        addButton.layer.cornerRadius = 28
        addButton.layer.cornerCurve = .continuous
        addButton.layer.borderWidth = 1
        addButton.layer.borderColor = UIColor.white.withAlphaComponent(0.38).cgColor
        addButton.layer.shadowColor = UIColor.systemBlue.cgColor
        addButton.layer.shadowOpacity = 0.45
        addButton.layer.shadowRadius = 12
        addButton.layer.shadowOffset = CGSize(width: 0, height: 8)
        addButton.addAction(UIAction { [weak self] _ in
            self?.sendAddExpenseEventToWeb()
        }, for: .touchUpInside)
        container.addSubview(addButton)

        NSLayoutConstraint.activate([
            addButton.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            addButton.centerYAnchor.constraint(equalTo: materialView.topAnchor),
            addButton.heightAnchor.constraint(equalToConstant: 56),
            addButton.widthAnchor.constraint(equalTo: addButton.heightAnchor),
        ])

        updateSelectedTab(.dashboard)
    }

    private func setupNativeTabSwipeGestures() {
        guard let webView = bridge?.webView else { return }
        let leftSwipe = UISwipeGestureRecognizer(target: self, action: #selector(handleNativeTabSwipe(_:)))
        leftSwipe.direction = .left
        leftSwipe.cancelsTouchesInView = false

        let rightSwipe = UISwipeGestureRecognizer(target: self, action: #selector(handleNativeTabSwipe(_:)))
        rightSwipe.direction = .right
        rightSwipe.cancelsTouchesInView = false

        webView.addGestureRecognizer(leftSwipe)
        webView.addGestureRecognizer(rightSwipe)
    }

    private func makeTabButton(for item: SpendWiseTabItem) -> UIButton {
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.layer.cornerRadius = 14
        button.layer.cornerCurve = .continuous
        button.clipsToBounds = true

        var config = UIButton.Configuration.plain()
        config.title = item.title
        config.image = UIImage(systemName: item.symbolName)
        config.imagePlacement = .top
        config.imagePadding = 2
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8)
        config.baseForegroundColor = UIColor.white.withAlphaComponent(0.72)
        config.attributedTitle = AttributedString(item.title, attributes: AttributeContainer([
            .font: UIFont.systemFont(ofSize: 11, weight: .semibold)
        ]))
        button.configuration = config

        button.addAction(UIAction { [weak self] _ in
            self?.handleNativeTabTap(item)
        }, for: .touchUpInside)
        return button
    }

    private func makeLiquidTabEffect() -> UIVisualEffect {
        if let dynamicGlass = makeDynamicGlassEffect() {
            return dynamicGlass
        }

        if #available(iOS 15.0, *) {
            return UIBlurEffect(style: .systemUltraThinMaterialDark)
        }
        return UIBlurEffect(style: .dark)
    }

    private func makeDynamicGlassEffect() -> UIVisualEffect? {
        guard let glassClass = NSClassFromString("UIGlassEffect") else { return nil }
        let selectors = [
            NSSelectorFromString("effect"),
            NSSelectorFromString("defaultEffect"),
            NSSelectorFromString("regularEffect"),
        ]

        for selector in selectors {
            guard let method = class_getClassMethod(glassClass, selector) else { continue }
            typealias EffectFactory = @convention(c) (AnyClass, Selector) -> AnyObject?
            let imp = method_getImplementation(method)
            let factory = unsafeBitCast(imp, to: EffectFactory.self)
            if let effect = factory(glassClass, selector) as? UIVisualEffect {
                return effect
            }
        }
        return nil
    }

    private func handleNativeTabTap(_ item: SpendWiseTabItem) {
        updateSelectedTab(item)
        sendNavigationEventToWeb(path: item.rawValue)
    }

    @objc private func handleNativeTabSwipe(_ gesture: UISwipeGestureRecognizer) {
        guard !isTabBarHiddenForModal else { return }
        let tabOrder: [SpendWiseTabItem] = [.dashboard, .expenses, .budgets, .settings]
        guard let index = tabOrder.firstIndex(of: selectedTab) else { return }

        let nextIndex: Int
        switch gesture.direction {
        case .left:
            nextIndex = index + 1
        case .right:
            nextIndex = index - 1
        default:
            return
        }

        guard nextIndex >= 0 && nextIndex < tabOrder.count else { return }
        let nextTab = tabOrder[nextIndex]
        updateSelectedTab(nextTab)
        sendNavigationEventToWeb(path: nextTab.rawValue)
    }

    private func handleRouteMessage(_ body: Any) {
        guard useNativeTabBar else { return }
        var path: String?
        var isVisible: Bool?

        if let rawPath = body as? String {
            path = rawPath
        } else if let payload = body as? [String: Any] {
            path = payload["path"] as? String
            isVisible = payload["visible"] as? Bool
        }

        if let routePath = path {
            if let tab = tabItem(forPath: routePath) {
                updateSelectedTab(tab)
                if isVisible == nil {
                    isVisible = true
                }
            } else if isVisible == nil {
                isVisible = false
            }
        }

        guard let shouldShowTabBar = isVisible else { return }
        isTabBarHiddenForRoute = !shouldShowTabBar
        updateTabBarVisibility(animated: true)
    }

    private func handleModalMessage(_ body: Any) {
        guard let isOpen = body as? Bool else { return }
        isTabBarHiddenForModal = isOpen
        updateTabBarVisibility(animated: true)
    }

    private func handleToastMessage(_ body: Any) {
        if let rawMessage = body as? String {
            enqueueToast(NativeToastPayload(message: rawMessage, type: .info, duration: 2.2))
            return
        }

        guard let payload = body as? [String: Any] else { return }
        let message = (payload["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !message.isEmpty else { return }
        let type = NativeToastType(rawValue: (payload["type"] as? String ?? "info").lowercased()) ?? .info
        let durationSeconds = max(1.2, min(6.0, (payload["duration"] as? NSNumber)?.doubleValue ?? 2.2))
        enqueueToast(NativeToastPayload(message: message, type: type, duration: durationSeconds))
    }

    private func enqueueToast(_ payload: NativeToastPayload) {
        pendingToastPayloads.append(payload)
        presentNextToastIfNeeded()
    }

    private func presentNextToastIfNeeded() {
        guard activeToastView == nil, !pendingToastPayloads.isEmpty else { return }
        let payload = pendingToastPayloads.removeFirst()

        let toast = NativeToastBannerView(payload: payload)
        toast.translatesAutoresizingMaskIntoConstraints = false
        toast.alpha = 0
        toast.transform = CGAffineTransform(translationX: 0, y: -24)
        view.addSubview(toast)
        activeToastView = toast

        NSLayoutConstraint.activate([
            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            toast.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -24),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 12),
        ])

        UIView.animate(withDuration: 0.23, delay: 0, options: [.curveEaseOut], animations: {
            toast.alpha = 1
            toast.transform = .identity
        })

        DispatchQueue.main.asyncAfter(deadline: .now() + payload.duration) { [weak self, weak toast] in
            guard let self, let toast, self.activeToastView === toast else { return }
            self.dismissActiveToast()
        }
    }

    private func dismissActiveToast() {
        guard let toast = activeToastView else { return }
        UIView.animate(withDuration: 0.2, delay: 0, options: [.curveEaseIn], animations: {
            toast.alpha = 0
            toast.transform = CGAffineTransform(translationX: 0, y: -18)
        }, completion: { [weak self] _ in
            toast.removeFromSuperview()
            guard let self else { return }
            self.activeToastView = nil
            self.presentNextToastIfNeeded()
        })
    }

    private func handleConfirmMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let requestId = payload["requestId"] as? String
        else { return }

        let title = ((payload["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Confirm Action"
        let message = ((payload["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let confirmLabel = ((payload["confirmLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Confirm"
        let cancelLabel = ((payload["cancelLabel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Cancel"
        let isDanger = payload["danger"] as? Bool ?? true
        let delayMs = max(0, min(2500, (payload["delayMs"] as? NSNumber)?.doubleValue ?? 420))

        if presentedViewController != nil {
            sendConfirmResponse(requestId: requestId, confirmed: false, error: "Another modal is currently open.")
            return
        }

        let alert = UIAlertController(title: title, message: message, preferredStyle: .actionSheet)
        let confirmStyle: UIAlertAction.Style = isDanger ? .destructive : .default
        let confirmAction = UIAlertAction(title: confirmLabel, style: confirmStyle) { [weak self] _ in
            self?.sendConfirmResponse(requestId: requestId, confirmed: true)
        }
        confirmAction.isEnabled = false

        let cancelAction = UIAlertAction(title: cancelLabel, style: .cancel) { [weak self] _ in
            self?.sendConfirmResponse(requestId: requestId, confirmed: false)
        }

        alert.addAction(confirmAction)
        alert.addAction(cancelAction)

        if let popover = alert.popoverPresentationController {
            popover.sourceView = view
            popover.sourceRect = CGRect(
                x: view.bounds.midX,
                y: view.bounds.height - 84,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }

        present(alert, animated: true) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (delayMs / 1000.0)) {
                confirmAction.isEnabled = true
            }
        }
    }

    private func sendConfirmResponse(requestId: String, confirmed: Bool, error: String? = nil) {
        var payload: [String: Any] = [
            "requestId": requestId,
            "confirmed": confirmed,
            "success": true,
        ]
        if let error {
            payload["success"] = false
            payload["error"] = error
        }
        sendEventToWeb(eventName: confirmResponseEventName, detail: payload)
    }

    private func handleCSVImportMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let requestId = payload["requestId"] as? String
        else { return }

        if pendingCSVImportRequestId != nil {
            sendCSVImportResponse(requestId: requestId, success: false, error: "A CSV import is already in progress.")
            return
        }

        pendingCSVImportRequestId = requestId
        let supportedTypes: [UTType] = [.commaSeparatedText, .tabSeparatedText, .plainText]
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: supportedTypes, asCopy: true)
        picker.delegate = self
        picker.allowsMultipleSelection = false
        picker.modalPresentationStyle = .formSheet
        present(picker, animated: true, completion: nil)
    }

    private func handleDemoModeMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let requestId = payload["requestId"] as? String
        else { return }

        let action = (payload["action"] as? String)?.lowercased() ?? "status"
        switch action {
        case "status":
            sendDemoModeResponse(requestId: requestId, success: true, enabled: isDemoModeEnabled(), data: demoPayload())
        case "setenabled":
            let enabled = payload["enabled"] as? Bool ?? false
            UserDefaults.standard.set(enabled, forKey: demoModeEnabledDefaultsKey)
            sendDemoModeResponse(requestId: requestId, success: true, enabled: enabled, data: demoPayload())
        case "sampledata":
            sendDemoModeResponse(requestId: requestId, success: true, enabled: isDemoModeEnabled(), data: demoPayload())
        default:
            sendDemoModeResponse(requestId: requestId, success: false, enabled: isDemoModeEnabled(), error: "Unsupported demo action: \(action)")
        }
    }

    private func isDemoModeEnabled() -> Bool {
        UserDefaults.standard.bool(forKey: demoModeEnabledDefaultsKey)
    }

    private func sendDemoModeResponse(
        requestId: String,
        success: Bool,
        enabled: Bool,
        data: [String: Any]? = nil,
        error: String? = nil
    ) {
        var payload: [String: Any] = [
            "requestId": requestId,
            "success": success,
            "enabled": enabled,
        ]
        if let data {
            payload["data"] = data
        }
        if let error {
            payload["error"] = error
        }
        sendEventToWeb(eventName: demoModeResponseEventName, detail: payload)
    }

    private func handleBiometricMessage(_ body: Any) {
        guard let payload = body as? [String: Any],
              let action = payload["action"] as? String,
              let requestId = payload["requestId"] as? String
        else { return }

        switch action {
        case "status":
            let availability = biometricAvailability()
            sendBiometricResponse(
                requestId: requestId,
                success: true,
                enabled: isBiometricLockEnabled(),
                available: availability.available,
                biometryType: availability.type
            )
        case "setEnabled":
            let enabled = payload["enabled"] as? Bool ?? false
            UserDefaults.standard.set(enabled, forKey: biometricEnabledDefaultsKey)
            if !enabled {
                isBiometricLocked = false
                hideBiometricLockOverlay()
            }
            let availability = biometricAvailability()
            sendBiometricResponse(
                requestId: requestId,
                success: true,
                enabled: enabled,
                available: availability.available,
                biometryType: availability.type
            )
            if enabled {
                authenticateBiometric(reason: "Unlock SpendWise", requestId: nil)
            }
        case "authenticate":
            let reason = (payload["reason"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            authenticateBiometric(reason: reason?.isEmpty == false ? reason! : "Unlock SpendWise", requestId: requestId)
        default:
            sendBiometricResponse(
                requestId: requestId,
                success: false,
                error: "Unsupported biometric action: \(action)"
            )
        }
    }

    private func updateSelectedTab(forPath path: String) {
        if let tab = tabItem(forPath: path) {
            updateSelectedTab(tab)
        }
    }

    private func tabItem(forPath path: String) -> SpendWiseTabItem? {
        if path.hasPrefix(SpendWiseTabItem.expenses.rawValue) { return .expenses }
        if path.hasPrefix(SpendWiseTabItem.budgets.rawValue) { return .budgets }
        if path.hasPrefix(SpendWiseTabItem.settings.rawValue) { return .settings }
        if path.hasPrefix(SpendWiseTabItem.dashboard.rawValue) { return .dashboard }
        return nil
    }

    private func updateSelectedTab(_ tab: SpendWiseTabItem) {
        selectedTab = tab
        for (item, button) in tabButtons {
            let isActive = (item == tab)
            button.backgroundColor = isActive ? UIColor.systemBlue.withAlphaComponent(0.22) : .clear
            button.layer.borderWidth = isActive ? 1 : 0
            button.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor

            var config = button.configuration
            config?.baseForegroundColor = isActive ? UIColor.systemBlue : UIColor.white.withAlphaComponent(0.72)
            button.configuration = config
        }
    }

    private func sendNavigationEventToWeb(path: String) {
        let payload: [String: String] = ["path": path]
        sendEventToWeb(eventName: "spendwise-native-navigate", detail: payload)
    }

    private func sendAddExpenseEventToWeb() {
        sendEventToWeb(eventName: "spendwise-native-add-expense", detail: nil)
    }

    private func sendEventToWeb(eventName: String, detail: [String: Any]?) {
        guard let webView = bridge?.webView else { return }

        let script: String
        if let detail = detail,
           let data = try? JSONSerialization.data(withJSONObject: detail, options: []),
           let json = String(data: data, encoding: .utf8) {
            script = "window.dispatchEvent(new CustomEvent('\(eventName)', { detail: \(json) }));"
        } else {
            script = "window.dispatchEvent(new Event('\(eventName)'));"
        }

        webView.evaluateJavaScript(script, completionHandler: nil)
    }

    private func observeKeyboardVisibility() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillShow(_:)),
            name: UIResponder.keyboardWillShowNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    private func observeAppLifecycle() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    @objc private func handleAppWillResignActive() {
        guard isBiometricLockEnabled() else { return }
        isBiometricLocked = true
        showBiometricLockOverlay()
    }

    @objc private func handleAppDidBecomeActive() {
        guard isBiometricLockEnabled() else {
            isBiometricLocked = false
            hideBiometricLockOverlay()
            return
        }
        guard isBiometricLocked else { return }
        showBiometricLockOverlay()
        authenticateBiometric(reason: "Unlock SpendWise", requestId: nil)
    }

    private func isBiometricLockEnabled() -> Bool {
        return UserDefaults.standard.bool(forKey: biometricEnabledDefaultsKey)
    }

    private func biometricAvailability() -> (available: Bool, type: String) {
        let context = LAContext()
        var error: NSError?
        let available = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
        let type: String
        switch context.biometryType {
        case .faceID:
            type = "faceId"
        case .touchID:
            type = "touchId"
        default:
            type = "none"
        }
        return (available, type)
    }

    private func setupBiometricLockOverlay() {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.alpha = 0
        blur.isHidden = true
        blur.isUserInteractionEnabled = true
        blur.layer.zPosition = 2000
        view.addSubview(blur)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            blur.topAnchor.constraint(equalTo: view.topAnchor),
            blur.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        blur.contentView.addSubview(stack)

        let icon = UIImageView(image: UIImage(systemName: "faceid"))
        icon.tintColor = UIColor.white.withAlphaComponent(0.95)
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 42, weight: .medium)
        icon.setContentHuggingPriority(.required, for: .vertical)

        let title = UILabel()
        title.text = "Locked"
        title.textColor = .white
        title.font = UIFont.systemFont(ofSize: 26, weight: .bold)

        let subtitle = UILabel()
        subtitle.text = "Authenticate to continue"
        subtitle.textColor = UIColor.white.withAlphaComponent(0.7)
        subtitle.font = UIFont.systemFont(ofSize: 15, weight: .medium)

        let unlockButton = UIButton(type: .system)
        unlockButton.setTitle("Unlock", for: .normal)
        unlockButton.tintColor = .white
        unlockButton.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.95)
        unlockButton.layer.cornerRadius = 16
        unlockButton.layer.cornerCurve = .continuous
        unlockButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 20, bottom: 10, right: 20)
        unlockButton.addAction(UIAction { [weak self] _ in
            self?.authenticateBiometric(reason: "Unlock SpendWise", requestId: nil)
        }, for: .touchUpInside)

        biometricUnlockButton = unlockButton

        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(title)
        stack.addArrangedSubview(subtitle)
        stack.addArrangedSubview(unlockButton)

        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: blur.contentView.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor),
        ])

        biometricLockOverlay = blur
    }

    private func showBiometricLockOverlay() {
        guard let overlay = biometricLockOverlay else { return }
        overlay.isHidden = false
        overlay.alpha = 1
        overlay.transform = .identity
        biometricUnlockButton?.isEnabled = !isBiometricPromptInFlight
    }

    private func hideBiometricLockOverlay() {
        guard let overlay = biometricLockOverlay else { return }
        UIView.animate(withDuration: 0.2, animations: {
            overlay.alpha = 0
        }, completion: { _ in
            overlay.isHidden = true
        })
    }

    private func authenticateBiometric(reason: String, requestId: String?) {
        guard !isBiometricPromptInFlight else { return }

        let context = LAContext()
        context.localizedCancelTitle = "Cancel"

        var authError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authError) else {
            if let requestId {
                sendBiometricResponse(
                    requestId: requestId,
                    success: false,
                    error: authError?.localizedDescription ?? "Authentication is unavailable."
                )
            }
            return
        }

        isBiometricPromptInFlight = true
        biometricUnlockButton?.isEnabled = false

        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { [weak self] success, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isBiometricPromptInFlight = false
                self.biometricUnlockButton?.isEnabled = true

                if success {
                    self.isBiometricLocked = false
                    self.hideBiometricLockOverlay()
                } else if self.isBiometricLockEnabled() {
                    self.isBiometricLocked = true
                    self.showBiometricLockOverlay()
                }

                if let requestId {
                    self.sendBiometricResponse(
                        requestId: requestId,
                        success: success,
                        error: error?.localizedDescription
                    )
                }
            }
        }
    }

    private func sendBiometricResponse(
        requestId: String,
        success: Bool,
        enabled: Bool? = nil,
        available: Bool? = nil,
        biometryType: String? = nil,
        error: String? = nil
    ) {
        var payload: [String: Any] = [
            "requestId": requestId,
            "success": success,
        ]
        if let enabled {
            payload["enabled"] = enabled
        }
        if let available {
            payload["available"] = available
        }
        if let biometryType {
            payload["biometryType"] = biometryType
        }
        if let error {
            payload["error"] = error
        }
        sendEventToWeb(eventName: biometricResponseEventName, detail: payload)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard let requestId = pendingCSVImportRequestId else { return }
        pendingCSVImportRequestId = nil
        sendCSVImportResponse(requestId: requestId, success: false, error: "Import canceled.")
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let requestId = pendingCSVImportRequestId else { return }
        pendingCSVImportRequestId = nil

        guard let selectedURL = urls.first else {
            sendCSVImportResponse(requestId: requestId, success: false, error: "No file selected.")
            return
        }

        let canAccess = selectedURL.startAccessingSecurityScopedResource()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer {
                if canAccess {
                    selectedURL.stopAccessingSecurityScopedResource()
                }
            }
            guard let self else { return }

            do {
                let transactions = try self.parseCSVTransactions(from: selectedURL)
                DispatchQueue.main.async {
                    self.sendCSVImportResponse(
                        requestId: requestId,
                        success: true,
                        transactions: transactions
                    )
                }
            } catch {
                DispatchQueue.main.async {
                    self.sendCSVImportResponse(
                        requestId: requestId,
                        success: false,
                        error: error.localizedDescription
                    )
                }
            }
        }
    }

    private func sendCSVImportResponse(
        requestId: String,
        success: Bool,
        transactions: [[String: Any]]? = nil,
        error: String? = nil
    ) {
        var payload: [String: Any] = [
            "requestId": requestId,
            "success": success,
        ]
        if let transactions {
            payload["transactions"] = transactions
            payload["count"] = transactions.count
        }
        if let error {
            payload["error"] = error
        }
        sendEventToWeb(eventName: csvImportResponseEventName, detail: payload)
    }

    private func parseCSVTransactions(from url: URL) throws -> [[String: Any]] {
        let data = try Data(contentsOf: url)
        guard let content = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
            throw NativeCSVImportError.unreadableFile
        }
        let lines = content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard lines.count > 1 else {
            throw NativeCSVImportError.emptyFile
        }

        let delimiter: Character = lines[0].contains("\t") ? "\t" : ","
        let headers = parseCSVLine(lines[0], delimiter: delimiter).map {
            $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let dateIndex = headers.firstIndex(where: {
            $0.contains("date") || $0.contains("posted")
        })
        let amountIndex = headers.firstIndex(where: {
            $0.contains("amount") || $0.contains("value")
        })
        let debitIndex = headers.firstIndex(where: {
            $0.contains("debit") || $0.contains("withdrawal")
        })
        let creditIndex = headers.firstIndex(where: {
            $0.contains("credit") || $0.contains("deposit")
        })
        let descriptionIndex = headers.firstIndex(where: {
            $0.contains("description") ||
            $0.contains("memo") ||
            $0.contains("narration") ||
            $0.contains("merchant")
        })

        guard let resolvedDateIndex = dateIndex else {
            throw NativeCSVImportError.missingDateColumn
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        let outputDateFormatter = DateFormatter()
        outputDateFormatter.locale = Locale(identifier: "en_US_POSIX")
        outputDateFormatter.dateFormat = "yyyy-MM-dd"

        var parsed: [[String: Any]] = []
        for line in lines.dropFirst() {
            let fields = parseCSVLine(line, delimiter: delimiter)
            guard fields.count > resolvedDateIndex else { continue }

            guard let date = parseCSVDate(fields[resolvedDateIndex], formatter: dateFormatter) else { continue }

            let rawAmount: Double
            if let resolvedAmountIndex = amountIndex, fields.count > resolvedAmountIndex {
                rawAmount = parseAmount(fields[resolvedAmountIndex])
            } else {
                let credit = creditIndex.flatMap { fields.count > $0 ? parseAmount(fields[$0]) : nil } ?? 0
                let debit = debitIndex.flatMap { fields.count > $0 ? parseAmount(fields[$0]) : nil } ?? 0
                rawAmount = credit != 0 ? credit : -abs(debit)
            }

            guard rawAmount != 0 else { continue }

            let description = descriptionIndex.flatMap {
                fields.count > $0 ? fields[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil
            } ?? ""

            let type = rawAmount < 0 ? "expense" : "income"
            let category = suggestCategory(description: description, signedAmount: rawAmount)
            let signedRounded = round(rawAmount * 100) / 100
            parsed.append([
                "date": outputDateFormatter.string(from: date),
                "amount": abs(signedRounded),
                "signedAmount": signedRounded,
                "type": type,
                "category": category,
                "note": description,
            ])
        }

        guard !parsed.isEmpty else {
            throw NativeCSVImportError.noTransactions
        }
        return parsed
    }

    private func parseCSVLine(_ line: String, delimiter: Character) -> [String] {
        var values: [String] = []
        var current = ""
        var insideQuotes = false

        for char in line {
            if char == "\"" {
                insideQuotes.toggle()
                continue
            }
            if char == delimiter && !insideQuotes {
                values.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current = ""
            } else {
                current.append(char)
            }
        }
        values.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        return values
    }

    private func parseCSVDate(_ rawValue: String, formatter: DateFormatter) -> Date? {
        let sanitized = rawValue
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let patterns = [
            "yyyy-MM-dd", "MM/dd/yyyy", "dd/MM/yyyy", "MM-dd-yyyy",
            "dd-MM-yyyy", "yyyy/MM/dd", "MMM d, yyyy", "d MMM yyyy",
            "M/d/yyyy", "d/M/yyyy", "MM/dd/yy", "dd/MM/yy",
        ]

        for pattern in patterns {
            formatter.dateFormat = pattern
            if let parsed = formatter.date(from: sanitized) {
                return parsed
            }
        }
        return nil
    }

    private func parseAmount(_ rawValue: String) -> Double {
        let cleaned = rawValue
            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "₹", with: "")
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "£", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned) ?? 0
    }

    private func suggestCategory(description: String, signedAmount: Double) -> String {
        let lower = description.lowercased()
        if signedAmount > 0 {
            if lower.contains("salary") || lower.contains("payroll") {
                return "salary"
            }
            if lower.contains("refund") || lower.contains("return") {
                return "refund"
            }
            if lower.contains("freelance") || lower.contains("invoice") {
                return "freelance"
            }
            return "other_income"
        }

        let mapping: [(String, [String])] = [
            ("food", ["food", "restaurant", "coffee", "grocery", "cafe", "ubereats"]),
            ("transport", ["uber", "lyft", "fuel", "gas", "taxi", "parking", "transit"]),
            ("shopping", ["amazon", "walmart", "target", "shop", "store"]),
            ("entertainment", ["spotify", "netflix", "hulu", "movie", "cinema", "game"]),
            ("bills", ["rent", "utility", "electric", "water", "internet", "insurance"]),
            ("health", ["pharmacy", "doctor", "hospital", "medical", "dental", "gym"]),
            ("education", ["school", "college", "course", "book", "tuition", "udemy"]),
        ]

        for (category, keywords) in mapping {
            if keywords.contains(where: { lower.contains($0) }) {
                return category
            }
        }
        return "other"
    }

    private func demoPayload() -> [String: Any] {
        let now = Date()
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"
        func day(_ offset: Int) -> String {
            let date = Calendar.current.date(byAdding: .day, value: offset, to: now) ?? now
            return dateFormatter.string(from: date)
        }

        return [
            "profile": [
                "displayName": "Demo User",
                "email": "demo@spendwise.app",
                "homeCurrency": "USD",
                "hostCurrency": "USD",
                "hasSeenOnboarding": true,
            ],
            "expenses": [
                ["date": day(-1), "amount": 18.75, "type": "expense", "category": "food", "note": "Coffee + breakfast"],
                ["date": day(-2), "amount": 44.20, "type": "expense", "category": "transport", "note": "Ride share"],
                ["date": day(-3), "amount": 128.00, "type": "expense", "category": "bills", "note": "Utility bill"],
                ["date": day(-4), "amount": 2400.00, "type": "income", "category": "salary", "note": "Monthly salary"],
            ],
            "recurring": [
                ["amount": 15.99, "category": "entertainment", "frequency": "monthly", "note": "Streaming"],
                ["amount": 120.0, "category": "bills", "frequency": "monthly", "note": "Electricity"],
            ],
            "budget": [
                "overall": 1800.0,
                "currency": "USD",
                "categories": [
                    "food": 350.0,
                    "transport": 220.0,
                    "shopping": 260.0,
                    "bills": 520.0,
                    "other": 180.0,
                ],
            ],
        ]
    }

    @objc private func handleKeyboardWillShow(_ notification: Notification) {
        isTabBarHiddenForKeyboard = true
        updateTabBarVisibility(animated: true, notification: notification)
    }

    @objc private func handleKeyboardWillHide(_ notification: Notification) {
        isTabBarHiddenForKeyboard = false
        updateTabBarVisibility(animated: true, notification: notification)
    }

    private func updateTabBarVisibility(animated: Bool, notification: Notification? = nil) {
        let shouldHide = isTabBarHiddenForKeyboard || isTabBarHiddenForModal || isTabBarHiddenForRoute
        guard shouldHide != isTabBarCurrentlyHidden else { return }
        isTabBarCurrentlyHidden = shouldHide

        if animated {
            animateNativeTabBar(hidden: shouldHide, notification: notification)
            return
        }

        guard let container = tabContainerView else { return }
        container.alpha = shouldHide ? 0 : 1
        container.transform = shouldHide ? CGAffineTransform(translationX: 0, y: 120) : .identity
    }

    private func animateNativeTabBar(hidden: Bool, notification: Notification?) {
        guard let container = tabContainerView else { return }

        let duration = (notification?.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
        let curveRaw = (notification?.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 7
        let options = UIView.AnimationOptions(rawValue: curveRaw << 16)

        UIView.animate(
            withDuration: duration,
            delay: 0,
            options: [options, .beginFromCurrentState],
            animations: {
                container.alpha = hidden ? 0 : 1
                container.transform = hidden
                    ? CGAffineTransform(translationX: 0, y: 120)
                    : .identity
            },
            completion: nil
        )
    }
}

private final class SheenOverlayView: UIView {
    private let gradient = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        backgroundColor = .clear
        gradient.colors = [
            UIColor.white.withAlphaComponent(0.18).cgColor,
            UIColor.white.withAlphaComponent(0.04).cgColor,
            UIColor.clear.cgColor,
        ]
        gradient.locations = [0, 0.22, 0.58]
        gradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer.addSublayer(gradient)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
    }
}

private enum NativeToastType: String {
    case success
    case error
    case info

    var iconName: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        }
    }

    var tintColor: UIColor {
        switch self {
        case .success: return UIColor.systemGreen
        case .error: return UIColor.systemRed
        case .info: return UIColor.systemBlue
        }
    }
}

private struct NativeToastPayload {
    let message: String
    let type: NativeToastType
    let duration: TimeInterval
}

private final class NativeToastBannerView: UIView {
    init(payload: NativeToastPayload) {
        super.init(frame: .zero)
        layer.shadowColor = payload.type.tintColor.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)

        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterialDark))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.layer.cornerRadius = 16
        blur.layer.cornerCurve = .continuous
        blur.clipsToBounds = true
        blur.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        blur.layer.borderWidth = 1
        addSubview(blur)

        NSLayoutConstraint.activate([
            blur.leadingAnchor.constraint(equalTo: leadingAnchor),
            blur.trailingAnchor.constraint(equalTo: trailingAnchor),
            blur.topAnchor.constraint(equalTo: topAnchor),
            blur.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        let iconView = UIImageView(image: UIImage(systemName: payload.type.iconName))
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.tintColor = payload.type.tintColor
        iconView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)

        let messageLabel = UILabel()
        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.text = payload.message
        messageLabel.numberOfLines = 2
        messageLabel.textColor = .white
        messageLabel.font = UIFont.systemFont(ofSize: 14, weight: .medium)

        let stack = UIStackView(arrangedSubviews: [iconView, messageLabel])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 10
        stack.alignment = .center
        blur.contentView.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -14),
            stack.topAnchor.constraint(equalTo: blur.contentView.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private enum NativeCSVImportError: LocalizedError {
    case unreadableFile
    case emptyFile
    case missingDateColumn
    case noTransactions

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "Could not read the selected file."
        case .emptyFile:
            return "The selected file is empty."
        case .missingDateColumn:
            return "Could not find a date column in this CSV."
        case .noTransactions:
            return "No valid transactions were found."
        }
    }
}

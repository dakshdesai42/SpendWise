import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var authService: AuthService
    @State private var showOnboarding = false

    var body: some View {
        Group {
            if authService.isLoading {
                splashScreen
            } else if authService.isAuthenticated {
                MainTabView()
                    .fullScreenCover(isPresented: $showOnboarding) {
                        OnboardingView {
                            Task {
                                try? await authService.updateProfile(["hasSeenOnboarding": true])
                            }
                            showOnboarding = false
                        }
                    }
                    .onAppear {
                        if authService.profile?.hasSeenOnboarding == false {
                            showOnboarding = true
                        }
                    }
            } else {
                LoginView()
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: authService.isAuthenticated)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: authService.isLoading)
    }

    private var splashScreen: some View {
        ZStack {
            Color.surfacePrimary.ignoresSafeArea()
            VStack(spacing: 16) {
                Text("💰")
                    .font(.system(size: 64))
                    .scaleEffect(1.0)
                    .onAppear {
                        withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {}
                    }
                Text("SpendWise")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(.textPrimary)
                ProgressView()
                    .tint(.accentPrimary)
            }
        }
        .transition(.opacity)
    }
}

// MARK: - Main Tab View

struct MainTabView: View {
    @Namespace private var tabNamespace
    @State private var selectedTab: AppTab = .dashboard
    @State private var previousTab: AppTab = .dashboard

    enum AppTab: String, CaseIterable {
        case dashboard = "Dashboard"
        case expenses = "Expenses"
        case budgets = "Budgets"
        case settings = "Settings"

        var icon: String {
            switch self {
            case .dashboard: return "house.fill"
            case .expenses: return "list.bullet"
            case .budgets: return "chart.pie.fill"
            case .settings: return "gearshape.fill"
            }
        }

        var index: Int {
            switch self {
            case .dashboard: return 0
            case .expenses: return 1
            case .budgets: return 2
            case .settings: return 3
            }
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Page content with animated transitions
            ZStack {
                ForEach(AppTab.allCases, id: \.self) { tab in
                    if tab == selectedTab {
                        Group {
                            switch tab {
                            case .dashboard: DashboardView()
                            case .expenses: ExpensesView()
                            case .budgets: BudgetsView()
                            case .settings: SettingsView()
                            }
                        }
                        .transition(.asymmetric(
                            insertion: .move(edge: selectedTab.index > previousTab.index ? .trailing : .leading)
                                .combined(with: .opacity),
                            removal: .move(edge: selectedTab.index > previousTab.index ? .leading : .trailing)
                                .combined(with: .opacity)
                        ))
                    }
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: selectedTab)

            // Custom bottom nav
            bottomNav
        }
        .ignoresSafeArea(.keyboard)
    }

    // MARK: - Custom Bottom Navigation

    private var bottomNav: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Button {
                    previousTab = selectedTab
                    selectedTab = tab
                    HapticManager.selection()
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            if selectedTab == tab {
                                Capsule()
                                    .fill(Color.accentPrimary.opacity(0.15))
                                    .frame(width: 48, height: 28)
                                    .matchedGeometryEffect(id: "tab_bg", in: tabNamespace)
                            }
                            Image(systemName: tab.icon)
                                .font(.system(size: 20))
                                .foregroundColor(selectedTab == tab ? .accentPrimary : .textTertiary)
                                .scaleEffect(selectedTab == tab ? 1.1 : 1.0)
                                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selectedTab)
                        }
                        Text(tab.rawValue)
                            .font(.system(size: 10, weight: selectedTab == tab ? .semibold : .medium))
                            .foregroundColor(selectedTab == tab ? .accentPrimary : .textTertiary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                }
            }
        }
        .padding(.bottom, UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.windows.first?.safeAreaInsets.bottom ?? 0
        )
        .background(
            Rectangle()
                .fill(Color.surfacePrimary.opacity(0.95))
                .background(.ultraThinMaterial)
                .overlay(
                    Rectangle()
                        .frame(height: 0.5)
                        .foregroundColor(Color.borderSubtle),
                    alignment: .top
                )
        )
    }
}

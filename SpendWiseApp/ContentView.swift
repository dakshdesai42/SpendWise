import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var authService: AuthService

    var body: some View {
        Group {
            if authService.isLoading {
                splashScreen
            } else if authService.isAuthenticated {
                MainTabView()
            } else {
                LoginView()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: authService.isAuthenticated)
        .animation(.easeInOut(duration: 0.3), value: authService.isLoading)
    }

    private var splashScreen: some View {
        ZStack {
            Color.surfacePrimary.ignoresSafeArea()
            VStack(spacing: 16) {
                Text("💰")
                    .font(.system(size: 64))
                Text("SpendWise")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundColor(.textPrimary)
                ProgressView()
                    .tint(.accentPrimary)
            }
        }
    }
}

// MARK: - Main Tab View

struct MainTabView: View {
    @State private var selectedTab: AppTab = .dashboard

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
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            // Page content
            TabView(selection: $selectedTab) {
                DashboardView()
                    .tag(AppTab.dashboard)
                ExpensesView()
                    .tag(AppTab.expenses)
                BudgetsView()
                    .tag(AppTab.budgets)
                SettingsView()
                    .tag(AppTab.settings)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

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
                    selectedTab = tab
                    HapticManager.selection()
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 20))
                            .foregroundColor(selectedTab == tab ? .accentPrimary : .textTertiary)
                        Text(tab.rawValue)
                            .font(.system(size: 10, weight: .medium))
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

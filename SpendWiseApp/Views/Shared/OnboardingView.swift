import SwiftUI

// MARK: - Onboarding Screen Model

struct OnboardingScreen: Identifiable {
    let id: Int
    let icon: String
    let iconColor: Color
    let title: String
    let description: String
}

// MARK: - Onboarding View

struct OnboardingView: View {
    let onComplete: () -> Void

    @State private var currentScreen = 0
    @State private var direction: Int = 1

    private let screens: [OnboardingScreen] = [
        OnboardingScreen(
            id: 0,
            icon: "creditcard.fill",
            iconColor: .accentPrimary,
            title: "Track Every Expense",
            description: "Log spending in seconds with smart categories, multi-currency support, and recurring bill tracking."
        ),
        OnboardingScreen(
            id: 1,
            icon: "chart.pie.fill",
            iconColor: Color(hex: "#BF5AF2"),
            title: "Budgets & Goals",
            description: "Set monthly budgets, track your progress, and save toward goals that matter to you."
        ),
        OnboardingScreen(
            id: 2,
            icon: "doc.text.fill",
            iconColor: .success,
            title: "Import & Analyze",
            description: "Import bank statements, view spending trends, and get insights that help you spend smarter."
        ),
    ]

    private var isLastScreen: Bool { currentScreen == screens.count - 1 }

    var body: some View {
        ZStack {
            // Background
            Color(hex: "#121214")
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                // Content Area
                screenContent

                Spacer()

                // Progress dots
                progressDots
                    .padding(.bottom, 32)

                // Buttons
                buttonRow
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)
                    .safeAreaBottomPadding()
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Screen Content

    private var screenContent: some View {
        ZStack {
            ForEach(screens) { screen in
                if screen.id == currentScreen {
                    VStack(spacing: 24) {
                        // Icon Circle
                        ZStack {
                            Circle()
                                .fill(screen.iconColor.opacity(0.15))
                                .frame(width: 100, height: 100)
                            Circle()
                                .fill(screen.iconColor.opacity(0.08))
                                .frame(width: 130, height: 130)
                            Image(systemName: screen.icon)
                                .font(.system(size: 40, weight: .medium))
                                .foregroundColor(screen.iconColor)
                        }

                        VStack(spacing: 12) {
                            Text(screen.title)
                                .font(.system(size: 28, weight: .bold))
                                .foregroundColor(.textPrimary)
                                .multilineTextAlignment(.center)

                            Text(screen.description)
                                .font(.system(size: 16))
                                .foregroundColor(.textSecondary)
                                .multilineTextAlignment(.center)
                                .lineSpacing(4)
                                .padding(.horizontal, 32)
                        }
                    }
                    .transition(.asymmetric(
                        insertion: .move(edge: direction > 0 ? .trailing : .leading)
                            .combined(with: .opacity),
                        removal: .move(edge: direction > 0 ? .leading : .trailing)
                            .combined(with: .opacity)
                    ))
                }
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: currentScreen)
    }

    // MARK: - Progress Dots

    private var progressDots: some View {
        HStack(spacing: 8) {
            ForEach(0..<screens.count, id: \.self) { index in
                Capsule()
                    .fill(index == currentScreen ? Color.accentPrimary : Color.white.opacity(0.2))
                    .frame(width: index == currentScreen ? 24 : 8, height: 8)
                    .animation(.spring(response: 0.35, dampingFraction: 0.7), value: currentScreen)
            }
        }
    }

    // MARK: - Buttons

    private var buttonRow: some View {
        HStack(spacing: 12) {
            // Back button
            if currentScreen > 0 {
                Button {
                    goBack()
                } label: {
                    Text("Back")
                        .font(.system(size: 17, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .frame(height: 54)
                        .background(Color.surfaceSecondary)
                        .foregroundColor(.textSecondary)
                        .cornerRadius(16)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.borderSubtle, lineWidth: 1)
                        )
                }
                .transition(.move(edge: .leading).combined(with: .opacity))
            }

            // Next / Get Started button
            Button {
                if isLastScreen {
                    complete()
                } else {
                    goNext()
                }
            } label: {
                Text(isLastScreen ? "Get Started" : "Next")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(Color.accentPrimary)
                    .foregroundColor(.white)
                    .cornerRadius(16)
                    .shadow(color: .accentPrimary.opacity(0.4), radius: 12, y: 4)
            }
            .buttonStyle(ScaleBounceButtonStyle())
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: currentScreen)
    }

    // MARK: - Navigation

    private func goNext() {
        HapticManager.light()
        direction = 1
        currentScreen = min(currentScreen + 1, screens.count - 1)
    }

    private func goBack() {
        HapticManager.light()
        direction = -1
        currentScreen = max(currentScreen - 1, 0)
    }

    private func complete() {
        HapticManager.success()
        onComplete()
    }
}

// MARK: - Preview

#Preview {
    OnboardingView(onComplete: {})
}

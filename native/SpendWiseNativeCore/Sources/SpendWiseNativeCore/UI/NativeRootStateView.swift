#if canImport(SwiftUI)
import SwiftUI

public struct NativeRootStateView: View {
    @State private var isRetrying = false

    @Bindable private var stateStore: AppStateStore
    private let onRetry: (() async -> Void)?

    public init(
        stateStore: AppStateStore,
        onRetry: (() async -> Void)? = nil
    ) {
        self.stateStore = stateStore
        self.onRetry = onRetry
    }

    public var body: some View {
        Group {
            switch stateStore.phase {
            case .authLoading:
                loadingView("Opening SpendWise…")

            case .authRequired:
                authRequiredView

            case .dataLoading:
                loadingView("Syncing account…")

            case .ready:
                readyView

            case .error(let message):
                errorView(message)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.vertical, SpendWiseSpacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .spendWiseScreenBackground()
    }

    private func loadingView(_ message: String) -> some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            ProgressView()
                .tint(SpendWiseColors.accentBlue)
                .controlSize(.large)
            Text(message)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .font(SpendWiseFont.body)
        }
    }

    private var authRequiredView: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "person.circle")
                .font(SpendWiseFont.scaled(size: 48, weight: .light))
                .foregroundStyle(SpendWiseColors.textTertiary)
            Text("Sign in required")
                .foregroundStyle(SpendWiseColors.textPrimary)
                .font(SpendWiseFont.title2)
            Text("No active session found.")
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
                .font(SpendWiseFont.callout)
        }
    }

    private var readyView: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "checkmark.circle.fill")
                .font(SpendWiseFont.scaled(size: 48))
                .foregroundStyle(SpendWiseColors.accentGreen)
            Text("Ready")
                .foregroundStyle(SpendWiseColors.textPrimary)
                .font(SpendWiseFont.title2)
        }
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(SpendWiseFont.scaled(size: 40))
                .foregroundStyle(SpendWiseColors.accentOrange)

            Text(Strings.Auth.somethingWentWrong)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .font(SpendWiseFont.title2)

            Text(message)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
                .font(SpendWiseFont.callout)

            if let onRetry {
                PrimaryButton(Strings.Common.tryAgain, isLoading: isRetrying) {
                    isRetrying = true
                    Task {
                        await onRetry()
                        isRetrying = false
                    }
                }
                .padding(.top, SpendWiseSpacing.sm)
            }
        }
        .frame(maxWidth: 360)
    }
}
#endif

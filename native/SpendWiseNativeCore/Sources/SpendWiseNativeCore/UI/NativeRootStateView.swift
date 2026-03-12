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
                loadingView("Checking session…")

            case .authRequired:
                authRequiredView

            case .dataLoading:
                loadingView("Loading your data…")

            case .ready:
                readyView

            case .error(let message):
                errorView(message)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.xl)
        .padding(.vertical, SpendWiseSpacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SpendWiseColors.background.ignoresSafeArea())
    }

    private func loadingView(_ message: String) -> some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            ProgressView()
                .tint(.white)
                .controlSize(.large)
            Text(message)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .font(SpendWiseFont.body)
        }
    }

    private var authRequiredView: some View {
        VStack(spacing: SpendWiseSpacing.md) {
            Image(systemName: "person.circle")
                .font(.system(size: 48, weight: .light))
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
                .font(.system(size: 48))
                .foregroundStyle(SpendWiseColors.accentGreen)
            Text("Ready")
                .foregroundStyle(SpendWiseColors.textPrimary)
                .font(SpendWiseFont.title2)
        }
    }

    private func errorView(_ message: String) -> some View {
        VStack(spacing: SpendWiseSpacing.lg) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 40))
                .foregroundStyle(SpendWiseColors.accentOrange)

            Text("Something went wrong")
                .foregroundStyle(SpendWiseColors.textPrimary)
                .font(SpendWiseFont.title2)

            Text(message)
                .foregroundStyle(SpendWiseColors.textSecondary)
                .multilineTextAlignment(.center)
                .font(SpendWiseFont.callout)

            if let onRetry {
                Button {
                    guard !isRetrying else { return }
                    isRetrying = true
                    Task {
                        await onRetry()
                        isRetrying = false
                    }
                } label: {
                    HStack(spacing: 8) {
                        if isRetrying {
                            ProgressView()
                                .tint(.white)
                                .controlSize(.small)
                        }
                        Text(isRetrying ? "Retrying…" : "Try Again")
                            .font(SpendWiseFont.body)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(SpendWiseColors.accentBlue)
                    .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                }
                .buttonStyle(.plain)
                .padding(.top, SpendWiseSpacing.sm)
            }
        }
        .frame(maxWidth: 360)
    }
}
#endif

#if canImport(SwiftUI)
import SwiftUI

public enum ToastStyle {
    case success
    case error
    case info

    var color: Color {
        switch self {
        case .success: return SpendWiseColors.accentGreen
        case .error: return SpendWiseColors.accentRed
        case .info: return SpendWiseColors.accentBlue
        }
    }

    var icon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "xmark.circle.fill"
        case .info: return "info.circle.fill"
        }
    }
}

@MainActor
@Observable
public final class ToastManager {
    public struct Toast: Identifiable {
        public let id = UUID()
        public let message: String
        public let style: ToastStyle
    }

    public private(set) var current: Toast?
    private var dismissTask: Task<Void, Never>?

    public init() {}

    public func show(_ message: String, style: ToastStyle = .success) {
        dismissTask?.cancel()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
            current = Toast(message: message, style: style)
        }
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) {
                self?.current = nil
            }
        }
    }
}

public struct ToastOverlay: View {
    @Bindable private var manager: ToastManager

    public init(manager: ToastManager) {
        self.manager = manager
    }

    public var body: some View {
        VStack {
            if let toast = manager.current {
                HStack(spacing: 10) {
                    Image(systemName: toast.style.icon)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(toast.style.color)

                    Text(toast.message)
                        .font(SpendWiseFont.callout)
                        .foregroundStyle(SpendWiseColors.textPrimary)
                        .lineLimit(2)

                    Spacer()
                }
                .padding(.horizontal, SpendWiseSpacing.lg)
                .padding(.vertical, SpendWiseSpacing.md)
                .background(.ultraThinMaterial)
                .background(toast.style.color.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: SpendWiseRadius.md, style: .continuous)
                        .strokeBorder(toast.style.color.opacity(0.2), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.3), radius: 12, y: 4)
                .padding(.horizontal, SpendWiseSpacing.xl)
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            Spacer()
        }
        .padding(.top, SpendWiseSpacing.sm)
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: manager.current?.id)
    }
}
#endif

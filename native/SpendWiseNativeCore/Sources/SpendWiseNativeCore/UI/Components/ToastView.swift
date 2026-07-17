#if canImport(SwiftUI)
import SwiftUI

// MARK: - Toasts
//
// The app's one transient voice. Redesigned to speak the current language:
// a solid surface card with a moonlit hairline (no frosted material — the
// app moved to solid cards), a tinted icon chip, an optional ACTION slot
// (the thing that makes undo possible), and the motion grammar's DROP for
// its entrance with a quiet fade out.
//
// Durations scale with severity: a success can whisper and go; an error —
// or anything carrying an action — must stay long enough to be read and
// acted on. Swipe up dismisses early.

public enum ToastStyle {
    case success
    case error
    case warning
    case info

    var color: Color {
        switch self {
        case .success: return SpendWiseColors.accentGreen
        case .error: return SpendWiseColors.accentRed
        case .warning: return SpendWiseColors.accentOrange
        case .info: return SpendWiseColors.accentBlue
        }
    }

    var icon: String {
        switch self {
        case .success: return "checkmark.circle.fill"
        case .error: return "xmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle.fill"
        }
    }

    /// How long the toast lingers without an action attached.
    var baseDuration: Double {
        switch self {
        case .success: return 2.5
        case .info: return 3.5
        case .warning: return 4.5
        case .error: return 5.5
        }
    }
}

/// One tappable verb on a toast — "Undo", "View", "Retry".
public struct ToastAction {
    public let title: String
    public let handler: @MainActor () -> Void

    public init(title: String, handler: @escaping @MainActor () -> Void) {
        self.title = title
        self.handler = handler
    }
}

@MainActor
@Observable
public final class ToastManager {
    public struct Toast: Identifiable {
        public let id = UUID()
        public let message: String
        public let style: ToastStyle
        public let action: ToastAction?
    }

    public private(set) var current: Toast?
    private var dismissTask: Task<Void, Never>?

    public init() {}

    public func show(
        _ message: String,
        style: ToastStyle = .success,
        action: ToastAction? = nil
    ) {
        dismissTask?.cancel()
        let toast = Toast(message: message, style: style, action: action)
        withAnimation(SpendWiseMotionGrammar.arrive) {
            current = toast
        }

        // Anything actionable earns extra time — an undo the user can't
        // reach in time is worse than a confirmation dialog.
        let duration = action == nil ? style.baseDuration : max(style.baseDuration, 6)
        dismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.dismiss(id: toast.id)
        }
    }

    /// Runs the toast's action and dismisses it immediately.
    public func performAction() {
        guard let toast = current else { return }
        dismissTask?.cancel()
        withAnimation(SpendWiseAnimation.standard) {
            current = nil
        }
        toast.action?.handler()
    }

    public func dismiss(id: UUID? = nil) {
        if let id, current?.id != id { return }
        dismissTask?.cancel()
        withAnimation(SpendWiseAnimation.standard) {
            current = nil
        }
    }
}

public struct ToastOverlay: View {
    @Bindable private var manager: ToastManager
    @State private var dragOffset: CGFloat = 0

    public init(manager: ToastManager) {
        self.manager = manager
    }

    public var body: some View {
        VStack {
            if let toast = manager.current {
                toastCard(toast)
                    .offset(y: min(0, dragOffset))
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                dragOffset = value.translation.height
                            }
                            .onEnded { value in
                                if value.translation.height < -24 {
                                    manager.dismiss()
                                }
                                dragOffset = 0
                            }
                    )
                    // Motion grammar: a toast ARRIVES like a dropped card
                    // and leaves without drama.
                    .transition(SpendWiseMotionGrammar.drop)
            }

            Spacer()
        }
        .padding(.top, SpendWiseSpacing.sm)
        .animation(SpendWiseMotionGrammar.arrive, value: manager.current?.id)
    }

    private func toastCard(_ toast: ToastManager.Toast) -> some View {
        HStack(spacing: SpendWiseSpacing.md) {
            // Icon in a tinted chip — the same identity treatment as
            // category icons and section labels.
            ZStack {
                Circle()
                    .fill(toast.style.color.opacity(0.14))
                Image(systemName: toast.style.icon)
                    .font(SpendWiseFont.scaled(size: 13, weight: .semibold))
                    .foregroundStyle(toast.style.color)
            }
            .frame(width: 28, height: 28)

            Text(toast.message)
                .font(SpendWiseFont.callout)
                .foregroundStyle(SpendWiseColors.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            if toast.action != nil {
                Button {
                    HapticFeedback.light()
                    manager.performAction()
                } label: {
                    Text(toast.action?.title ?? "")
                        .font(SpendWiseFont.caption.weight(.semibold))
                        .foregroundStyle(SpendWiseColors.accentBlue)
                        .padding(.horizontal, SpendWiseSpacing.md)
                        .padding(.vertical, 7)
                        .background(SpendWiseColors.blueSelectedSurface)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().strokeBorder(SpendWiseColors.accentBlue.opacity(0.25), lineWidth: 0.7)
                        )
                }
                .buttonStyle(.spendWiseTappable)
            }
        }
        .padding(.horizontal, SpendWiseSpacing.lg)
        .padding(.vertical, SpendWiseSpacing.md)
        .background(SpendWiseColors.surface)
        .clipShape(RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: SpendWiseRadius.lg, style: .continuous)
                .strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
        )
        .shadow(color: SpendWiseColors.floatingShadow, radius: 14, y: 6)
        .padding(.horizontal, SpendWiseSpacing.xl)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(toast.message)
        .accessibilityHint(toast.action.map { "\($0.title) available" } ?? "")
        .accessibilityAction(named: toast.action?.title ?? "Dismiss") {
            if toast.action != nil {
                manager.performAction()
            } else {
                manager.dismiss()
            }
        }
    }
}
#endif

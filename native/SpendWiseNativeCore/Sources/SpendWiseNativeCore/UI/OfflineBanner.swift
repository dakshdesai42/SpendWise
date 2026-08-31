#if canImport(SwiftUI) && canImport(Network)
import SwiftUI

// MARK: - SyncStatusStrip
//
// THE sync affordance. Lives once, at the app root above the tabs; no
// screen draws its own offline banner or syncing text. Three states:
//
//   offline  → warning banner, distinguishing durable from temporary changes
//   syncing  → a quiet one-line pill while writes confirm
//   idle     → nothing at all. Silence is the success state.
public struct SyncStatusStrip: View {
    @State private var networkMonitor = NetworkMonitor.shared
    @State private var syncCenter = SyncStatusCenter.shared

    public init() {}

    public var body: some View {
        Group {
            if !networkMonitor.isConnected {
                ScreenStatusBanner(
                    syncCenter.pendingMemoryOnlyCount > 0
                        ? "Offline — temporary changes"
                        : Strings.Sync.offlineBanner,
                    detail: offlineDetail,
                    style: .warning
                )
                .padding(.horizontal, SpendWiseSpacing.xl)
                .padding(.top, SpendWiseSpacing.sm)
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if syncCenter.inFlightWrites > 0 || syncCenter.pendingOfflineCount > 0 {
                HStack(spacing: 6) {
                    // Spinner ONLY while writes are actively confirming.
                    // Parked offline changes wait quietly behind a static
                    // glyph — an always-animating spinner burns GPU for
                    // hours and reads as "stuck" anyway.
                    if syncCenter.inFlightWrites > 0 {
                        ProgressView()
                            .controlSize(.mini)
                            .tint(SpendWiseColors.textTertiary)
                    } else {
                        Image(systemName: "icloud.and.arrow.up")
                            .font(SpendWiseFont.scaled(size: 10, weight: .semibold))
                            .foregroundStyle(SpendWiseColors.textTertiary)
                    }
                    Text(syncingLabel)
                        .font(SpendWiseFont.label)
                        .foregroundStyle(SpendWiseColors.textTertiary)
                }
                .padding(.horizontal, SpendWiseSpacing.md)
                .padding(.vertical, 4)
                .background(SpendWiseColors.surface.opacity(0.9))
                .clipShape(Capsule())
                .overlay(
                    Capsule().strokeBorder(SpendWiseColors.surfaceBorder, lineWidth: 0.5)
                )
                .padding(.top, 4)
                .transition(.opacity)
                .accessibilityLabel(syncingLabel)
            }
        }
        .animation(SpendWiseAnimation.standard, value: networkMonitor.isConnected)
        .animation(SpendWiseAnimation.standard, value: syncCenter.inFlightWrites > 0)
        .animation(SpendWiseAnimation.standard, value: syncCenter.pendingOfflineCount)
        .animation(SpendWiseAnimation.standard, value: syncCenter.pendingMemoryOnlyCount)
    }

    private var offlineDetail: String {
        let pending = syncCenter.pendingOfflineCount
        let temporary = syncCenter.pendingMemoryOnlyCount
        if temporary > 0 {
            let subject = pending == temporary
                ? "\(temporary) pending \(temporary == 1 ? "change" : "changes")"
                : "\(temporary) of \(pending) pending changes"
            return "\(subject) \(temporary == 1 ? "is" : "are") only temporary and will be lost if SpendWise closes. Keep the app open until you're online."
        }
        if pending > 0 {
            return "\(pending) \(pending == 1 ? "change is" : "changes are") saved on this device — they'll sync when the connection returns."
        }
        return "New entries stay on this device until the connection returns."
    }

    private var syncingLabel: String {
        let pending = syncCenter.pendingOfflineCount
        let temporary = syncCenter.pendingMemoryOnlyCount
        if temporary > 0 {
            return "\(temporary) temporary \(temporary == 1 ? "change" : "changes") — keep SpendWise open to sync"
        }
        if syncCenter.inFlightWrites > 0 {
            return pending > 0
                ? "Syncing \(pending) saved \(pending == 1 ? "change" : "changes")…"
                : "Syncing…"
        }
        return "\(pending) saved — will sync"
    }
}

/// Legacy name — earlier builds placed `OfflineBanner()` at the root.
/// Kept as a passthrough so nothing breaks; new code uses SyncStatusStrip.
public struct OfflineBanner: View {
    public init() {}
    public var body: some View { SyncStatusStrip() }
}
#endif

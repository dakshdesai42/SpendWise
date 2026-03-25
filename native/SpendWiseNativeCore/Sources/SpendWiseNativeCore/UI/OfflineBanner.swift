#if canImport(SwiftUI) && canImport(Network)
import SwiftUI

/// A subtle banner that appears at the top of the screen when the device is offline.
public struct OfflineBanner: View {
    @State private var networkMonitor = NetworkMonitor.shared

    public init() {}

    public var body: some View {
        if !networkMonitor.isConnected {
            HStack(spacing: 6) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 12, weight: .semibold))
                Text(Strings.Sync.offlineBanner)
                    .font(.system(size: 13, weight: .medium))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(Color.orange.opacity(0.9))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
#endif

#if canImport(Network)
import Foundation
import Network
import Observation

/// Observes network reachability using NWPathMonitor.
/// Publish `isConnected` for SwiftUI views to show/hide an offline banner.
@MainActor
@Observable
public final class NetworkMonitor {
    public static let shared = NetworkMonitor()

    public private(set) var isConnected: Bool = true

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "spendwise.network.monitor")

    public init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in
                self?.isConnected = path.status == .satisfied
            }
        }
        monitor.start(queue: queue)
    }

    deinit {
        monitor.cancel()
    }
}
#endif

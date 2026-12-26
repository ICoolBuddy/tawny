import Foundation
#if os(iOS)
import Network
#endif

/// What kind of connection it is, as the system says. The Watch does not tell: it often goes through the iPhone.
final class Net: @unchecked Sendable {
    static let shared = Net()
    private let lock = NSLock()
    private var constrained = false, expensive = false
    /// Low Data Mode.
    var isConstrained: Bool { lock.withLock { constrained } }
    /// Mobile data, or the hotspot of another phone.
    var isExpensive: Bool { lock.withLock { expensive } }

    #if os(iOS)
    private let monitor = NWPathMonitor()
    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            lock.withLock { self.constrained = path.isConstrained; self.expensive = path.isExpensive }
        }
        monitor.start(queue: DispatchQueue(label: "net"))
    }
    #else
    private init() {}
    #endif
}

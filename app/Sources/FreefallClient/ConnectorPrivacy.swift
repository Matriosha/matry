import Foundation

/// Hold both pixels and accessibility data while Google sign-in or private UI
/// is visible. Drop delayed reads from earlier generations as well.
public final class CapturePrivacy: @unchecked Sendable {
    public init() {}
    private let lock = NSLock()
    private var holds = Set<UUID>()
    private var epoch = 0
    private var resumeAt = -Double.infinity

    public func begin() -> UUID {
        lock.withLock {
            let id = UUID()
            holds.insert(id)
            epoch &+= 1
            return id
        }
    }

    /// Reserve capture for local notes. Any other private view invalidates this lease.
    public func reserveNotes() -> (UUID, Int)? {
        lock.withLock {
            guard holds.isEmpty, ProcessInfo.processInfo.systemUptime > resumeAt else { return nil }
            let id = UUID()
            holds.insert(id)
            epoch &+= 1
            return (id, epoch)
        }
    }

    public func permitsNotes(_ lease: (UUID, Int)) -> Bool {
        lock.withLock { epoch == lease.1 && holds.contains(lease.0) }
    }

    public func end(_ id: UUID) {
        lock.withLock {
            if holds.remove(id) != nil {
                epoch &+= 1
                resumeAt = ProcessInfo.processInfo.systemUptime + 0.75
            }
        }
    }

    public var generation: Int? {
        lock.withLock {
            holds.isEmpty && ProcessInfo.processInfo.systemUptime > resumeAt ? epoch : nil
        }
    }
    public var active: Bool { generation == nil }
}

public enum ConnectorPrivacy {
    public static let shared = CapturePrivacy()
    public static func begin() -> UUID { shared.begin() }
    public static func end(_ id: UUID) { shared.end(id) }
    public static var generation: Int? { shared.generation }
    public static var active: Bool { shared.active }
}

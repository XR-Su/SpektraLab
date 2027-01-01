import Foundation

/// Serializes disk writes and rejects an older deferred snapshot after a newer save was requested.
final class LibraryWriteGate: @unchecked Sendable {
    private let lock = NSLock()
    private var revision: UInt64 = 0

    func issue() -> UInt64 {
        lock.lock()
        defer { lock.unlock() }
        revision &+= 1
        return revision
    }

    @discardableResult func run(_ token: UInt64, _ write: () -> Void) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard token == revision else { return false }
        write()
        return true
    }
}

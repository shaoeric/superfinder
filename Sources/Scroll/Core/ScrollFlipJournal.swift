import CoreGraphics
import Foundation

/// A tiny hand-off between the global scroll tap and SuperFinder's own pinned
/// image windows.
///
/// The tap inverts an event before macOS delivers it. The pin wants the
/// physical wheel direction (so the global setting never changes how zooming
/// feels), so the tap records the timestamp of every event it inverted and the
/// pin looks its own event up. Only timestamps are kept: nothing is logged and
/// no event contents are retained.
final class ScrollFlipJournal {
    static let shared = ScrollFlipJournal()

    private let lock = NSLock()
    private var timestamps: [UInt64] = []
    private let capacity = 64

    /// Called on the event-tap thread.
    func record(timestamp: UInt64) {
        guard timestamp != 0 else { return }
        lock.lock()
        timestamps.append(timestamp)
        if timestamps.count > capacity {
            timestamps.removeFirst(timestamps.count - capacity)
        }
        lock.unlock()
    }

    /// Called on the main thread by the pin that received the event. Consuming
    /// (instead of just reading) keeps the journal from growing and makes a
    /// stale timestamp unable to affect a later event.
    func consume(timestamp: UInt64) -> Bool {
        guard timestamp != 0 else { return false }
        lock.lock()
        defer { lock.unlock() }
        guard let index = timestamps.lastIndex(of: timestamp) else { return false }
        timestamps.remove(at: index)
        return true
    }

    func reset() {
        lock.lock()
        timestamps.removeAll()
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return timestamps.count
    }
}

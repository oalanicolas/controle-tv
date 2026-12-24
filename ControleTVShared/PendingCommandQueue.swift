import Foundation

/// Commands pressed while the TV connection is being (re)established.
/// Entries expire quickly so an old press is never replayed long after the user gave up.
struct PendingCommandQueue {
    static let limit = 10
    static let maxAge: TimeInterval = 8

    private var entries: [(date: Date, action: () -> Void)] = []

    mutating func enqueue(at date: Date = Date(), _ action: @escaping () -> Void) {
        guard entries.count < Self.limit else { return }
        entries.append((date, action))
    }

    /// Empties the queue and returns the actions that are still recent, in order.
    mutating func drain(now: Date = Date()) -> [() -> Void] {
        defer { entries.removeAll() }
        return entries.filter { now.timeIntervalSince($0.date) <= Self.maxAge }.map(\.action)
    }

    mutating func removeAll() { entries.removeAll() }
}

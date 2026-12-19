import Foundation

/// Counts how long each server has had no client connected, but only while you're at your Mac.
///
/// Time does not count while the Mac sleeps, the screen is locked or off, or between two scans
/// further apart than `maxGap` (a scan that resumed after sleep). So waking up after lunch or the
/// next morning never stops a server you were using: only idle time you were around for counts.
public struct IdleTracker: Sendable {
    public static let maxGap: TimeInterval = 30

    public private(set) var idleSeconds: [String: TimeInterval] = [:]
    private var lastTick: Date?

    public init() {}

    /// - Parameters:
    ///   - active: processKey → whether the server has a client connected right now.
    ///   - countable: false while asleep/locked or when connections could not be read.
    public mutating func tick(now: Date, active: [String: Bool], countable: Bool) {
        let delta = lastTick.map { now.timeIntervalSince($0) } ?? 0
        lastTick = now
        let counted = countable && delta > 0 && delta <= Self.maxGap ? delta : 0
        var next: [String: TimeInterval] = [:]
        for (key, isActive) in active {
            next[key] = isActive ? 0 : (idleSeconds[key] ?? 0) + counted
        }
        idleSeconds = next
    }

    /// Forget the gap since the last scan, e.g. right after wake.
    public mutating func resetClock() { lastTick = nil }

    public func idle(_ key: String) -> TimeInterval { idleSeconds[key] ?? 0 }
}

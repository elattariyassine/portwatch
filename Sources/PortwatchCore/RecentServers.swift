import Foundation

/// A dev server that stopped, kept so it can be restarted with one click (survives app restarts and reboots).
public struct RecentServer: Codable, Identifiable, Hashable, Sendable {
    public enum Reason: String, Codable, Sendable { case stopped, idle, exited }

    public var id: UUID = UUID()
    public let project: String
    public let port: Int
    public let command: String
    public let cwd: String
    public let stoppedAt: Date
    public let reason: Reason
    /// Memory it held when it stopped, in KB.
    public var memoryKB: Int?

    public var key: String { "\(cwd):\(port)" }

    public init(project: String, port: Int, command: String, cwd: String, stoppedAt: Date, reason: Reason, memoryKB: Int? = nil) {
        self.project = project
        self.port = port
        self.command = command
        self.cwd = cwd
        self.stoppedAt = stoppedAt
        self.reason = reason
        self.memoryKB = memoryKB
    }

    public init?(_ listener: Listener, reason: Reason, at date: Date) {
        guard let command = listener.launchCommand, let cwd = listener.launchCwd, Restart.canRestart(command) else { return nil }
        self.init(project: listener.project ?? listener.command, port: listener.port, command: command, cwd: cwd,
                  stoppedAt: date, reason: reason, memoryKB: listener.memoryKB)
    }
}

public enum RecentList {
    public static let limit = 8
    public static let maxAge: TimeInterval = 7 * 86400

    /// Adds an entry, replacing an older one for the same folder and port, newest first.
    public static func adding(_ server: RecentServer, to list: [RecentServer], now: Date) -> [RecentServer] {
        pruned([server] + list.filter { $0.key != server.key }, now: now)
    }

    /// Drops entries that are running again or too old.
    public static func pruned(_ list: [RecentServer], running: [Listener] = [], now: Date) -> [RecentServer] {
        let runningKeys = Set(running.map { "\($0.launchCwd ?? $0.cwd ?? ""):\($0.port)" })
        return Array(list.filter { !runningKeys.contains($0.key) && now.timeIntervalSince($0.stoppedAt) < maxAge }.prefix(limit))
    }
}

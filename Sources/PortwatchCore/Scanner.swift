import Foundation

public struct Listener: Identifiable, Hashable, Sendable {
    public var id: String { "\(command):\(port)" }
    /// Lowest pid sharing this socket (nginx-style workers fold into one row).
    public let pid: Int32
    public let processCount: Int
    public let command: String
    public let port: Int
    public let loopbackOnly: Bool
    public var cwd: String?
    public var uptime: Int?
    public var projectRoot: String?
    /// Memory of the whole server tree (runner + server + workers), in KB.
    public var memoryKB: Int?
    /// Command and folder that started this server, used to restart it.
    public var launchCommand: String?
    public var launchCwd: String?
    /// Pid of the runner that started it; rows sharing one runner share its memory.
    public var launchPid: Int32?
    /// Open client connections (browser tabs, HMR sockets); nil when they could not be read.
    public var connections: Int?

    /// Stable key for per-process state (idle time): a restarted server gets a new pid.
    public var processKey: String { "\(pid):\(port)" }
    /// Stable key across restarts (pins): same folder, same port.
    public var serverKey: String { "\(launchCwd ?? cwd ?? command):\(port)" }

    /// Folder name of the project; generic names like "app" get their parent: "centralizr/app".
    public var project: String? {
        guard let path = projectRoot ?? cwd else { return nil }
        let name = (path as NSString).lastPathComponent
        let generic: Set = ["app", "api", "web", "www", "src", "public", "frontend", "backend", "server", "client", "site"]
        guard generic.contains(name.lowercased()) else { return name }
        return ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent + "/" + name
    }
    /// Path below the project root, e.g. "app/public"; nil when running at the root.
    public var subpath: String? {
        guard let cwd, let root = projectRoot, cwd.count > root.count, cwd.hasPrefix(root) else { return nil }
        return String(cwd.dropFirst(root.count + 1))
    }

    /// A dev server: runs from a folder in your home (not ~/Library or ~ itself) on a non-ephemeral port.
    /// Ports >= 49152 are OS-assigned, used by editors and agents, not by servers you started.
    public func isProject(home: String = NSHomeDirectory()) -> Bool {
        guard let cwd, port < 49152 else { return false }
        return cwd.hasPrefix(home + "/") && !cwd.hasPrefix(home + "/Library/")
    }
}

public enum Scanner {
    public static func scan() -> [Listener] {
        var listeners = parseListeners(run("/usr/sbin/lsof", ["-nP", "+c", "0", "-iTCP", "-sTCP:LISTEN", "-F", "pcn"]) ?? "")
        guard !listeners.isEmpty else { return [] }
        let table = ProcessTable(psOutput: run("/bin/ps", ["-axww", "-o", "pid=,ppid=,rss=,etime=,command="]) ?? "")
        let roots = listeners.map { table.launchRoot(of: $0.pid) }
        let pids = Set(listeners.map(\.pid) + roots).map(String.init).joined(separator: ",")
        let cwds = parseCwds(run("/usr/sbin/lsof", ["-a", "-d", "cwd", "-F", "n", "-p", pids]) ?? "")
        // lsof exits 1 with no output when nothing is connected; nil only if it could not run at all.
        let connections = run("/usr/sbin/lsof", ["-nP", "-iTCP", "-sTCP:ESTABLISHED", "-F", "n"])
            .map { parseConnections($0, ports: Set(listeners.map(\.port))) }
        for i in listeners.indices {
            let pid = listeners[i].pid, root = roots[i]
            let cwd = cwds[pid]
            listeners[i].cwd = cwd
            listeners[i].uptime = table.rows[pid]?.uptime
            listeners[i].projectRoot = cwd.flatMap { projectRoot(for: $0) }
            listeners[i].memoryKB = table.rows[root] == nil ? nil : table.treeMemory(of: root)
            listeners[i].launchCommand = table.rows[root]?.command
            listeners[i].launchCwd = cwds[root] ?? cwd
            listeners[i].launchPid = root
            listeners[i].connections = connections.map { $0[listeners[i].port] ?? 0 }
        }
        return listeners
    }

    /// Counts server-side sockets from `lsof -iTCP -sTCP:ESTABLISHED -F n`: local port is one we listen on.
    public static func parseConnections(_ output: String, ports: Set<Int>) -> [Int: Int] {
        var counts: [Int: Int] = [:]
        for line in output.split(separator: "\n") where line.first == "n" {
            guard let arrow = line.range(of: "->") else { continue }
            let local = line[line.index(after: line.startIndex)..<arrow.lowerBound]
            guard let colon = local.lastIndex(of: ":"), let port = Int(local[local.index(after: colon)...]), ports.contains(port) else { continue }
            counts[port, default: 0] += 1
        }
        return counts
    }

    public static func formatMemory(kb: Int) -> String {
        kb >= 1_048_576 ? String(format: "%.1f GB", Double(kb) / 1_048_576) : "\(max(1, kb / 1024)) MB"
    }

    /// Walks up from `path` to the nearest folder holding a .git, stopping at home.
    public static func projectRoot(for path: String, home: String = NSHomeDirectory(), fileManager: FileManager = .default) -> String? {
        var dir = path
        while dir.hasPrefix(home + "/") {
            if fileManager.fileExists(atPath: dir + "/.git") { return dir }
            dir = (dir as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Parses `lsof -F pcn` into one Listener per (command, port); IPv4/IPv6 and worker processes merge.
    public static func parseListeners(_ output: String) -> [Listener] {
        var pid: Int32 = 0, command = ""
        var byKey: [String: Listener] = [:]
        for line in output.split(separator: "\n") {
            let value = String(line.dropFirst())
            switch line.first {
            case "p": pid = Int32(value) ?? 0
            case "c": command = value.replacingOccurrences(of: "\\x20", with: " ")
            case "n":
                guard let colon = value.lastIndex(of: ":"), let port = Int(value[value.index(after: colon)...]) else { continue }
                let host = value[..<colon]
                let loopback = host.hasPrefix("127.") || host == "[::1]" || host == "localhost"
                let key = "\(command):\(port)"
                let old = byKey[key]
                let sameProcess = old?.pid == pid
                byKey[key] = Listener(
                    pid: min(old?.pid ?? pid, pid),
                    processCount: (old?.processCount ?? 0) + (sameProcess ? 0 : 1),
                    command: command,
                    port: port,
                    loopbackOnly: (old?.loopbackOnly ?? true) && loopback
                )
            default: continue
            }
        }
        return byKey.values.sorted { ($0.port, $0.pid) < ($1.port, $1.pid) }
    }

    public static func parseCwds(_ output: String) -> [Int32: String] {
        var pid: Int32 = 0, result: [Int32: String] = [:]
        for line in output.split(separator: "\n") {
            if line.first == "p" { pid = Int32(line.dropFirst()) ?? 0 }
            if line.first == "n" { result[pid] = String(line.dropFirst()) }
        }
        return result
    }

    /// Parses `ps -o pid=,etime=` where etime is [[dd-]hh:]mm:ss.
    public static func parseUptimes(_ output: String) -> [Int32: Int] {
        var result: [Int32: Int] = [:]
        for line in output.split(separator: "\n") {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count == 2, let pid = Int32(parts[0]) else { continue }
            result[pid] = ProcessTable.parseEtime(parts[1])
        }
        return result
    }

    public static func formatUptime(_ seconds: Int) -> String {
        switch seconds {
        case ..<60: "\(seconds)s"
        case ..<3600: "\(seconds / 60)m"
        case ..<86400: "\(seconds / 3600)h \(seconds % 3600 / 60)m"
        default: "\(seconds / 86400)d \(seconds % 86400 / 3600)h"
        }
    }

    /// Runs a tool and returns its stdout; nil only when it could not be started.
    static func run(_ path: String, _ args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

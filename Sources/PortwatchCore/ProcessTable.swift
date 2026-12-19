import Foundation

/// Snapshot of every process from one `ps -axww -o pid=,ppid=,rss=,etime=,command=` call.
public struct ProcessTable: Sendable {
    public struct Row: Sendable, Equatable {
        public let pid: Int32
        public let ppid: Int32
        public let rssKB: Int
        public let uptime: Int
        public let command: String
    }

    public let rows: [Int32: Row]
    private let children: [Int32: [Int32]]

    public init(psOutput: String) {
        var rows: [Int32: Row] = [:]
        var children: [Int32: [Int32]] = [:]
        for line in psOutput.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: true)
            guard parts.count == 5, let pid = Int32(parts[0]), let ppid = Int32(parts[1]), let rss = Int(parts[2]) else { continue }
            rows[pid] = Row(pid: pid, ppid: ppid, rssKB: rss, uptime: Self.parseEtime(parts[3]), command: parts[4].trimmingCharacters(in: .whitespaces))
            children[ppid, default: []].append(pid)
        }
        self.rows = rows
        self.children = children
    }

    /// etime is [[dd-]hh:]mm:ss.
    public static func parseEtime(_ text: Substring) -> Int {
        let dayParts = text.split(separator: "-")
        let days = dayParts.count == 2 ? Int(dayParts[0]) ?? 0 : 0
        let clock = (dayParts.last ?? "").split(separator: ":").compactMap { Int($0) }
        return days * 86400 + clock.reduce(0) { $0 * 60 + $1 }
    }

    /// The command that started a server: climbs from the listening process through package
    /// runners (npm run dev → sh -c vite → node vite) and stops at your shell, terminal or any app.
    public func launchRoot(of pid: Int32) -> Int32 {
        var root = pid
        for _ in 0..<16 {
            guard let parent = parentRow(of: root) else { break }
            if Self.isLauncher(parent.command) {
                root = parent.pid
            } else if Self.isScriptShell(parent.command), let grand = parentRow(of: parent.pid), Self.isLauncher(grand.command) {
                root = grand.pid
            } else {
                break
            }
        }
        return root
    }

    /// A process and all its descendants (a dev server plus its workers).
    public func tree(of pid: Int32) -> [Int32] {
        var result: [Int32] = [], stack = [pid], seen: Set<Int32> = []
        while let next = stack.popLast(), seen.insert(next).inserted {
            if rows[next] != nil { result.append(next) }
            stack += children[next] ?? []
        }
        return result
    }

    /// Memory of a process tree in KB, using `footprint` per pid when it returns one (what Activity Monitor shows),
    /// else resident memory from ps (which misses compressed pages).
    public func treeMemory(of pid: Int32, footprint: (Int32) -> Int? = Self.footprintKB) -> Int {
        tree(of: pid).reduce(0) { $0 + (footprint($1) ?? rows[$1]?.rssKB ?? 0) }
    }

    /// Physical footprint in KB; nil for processes of other users.
    public static func footprintKB(_ pid: Int32) -> Int? {
        var info = rusage_info_v2()
        let ok = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) == 0 }
        }
        return ok ? Int(info.ri_phys_footprint / 1024) : nil
    }

    private func parentRow(of pid: Int32) -> Row? {
        guard let ppid = rows[pid]?.ppid, ppid > 1 else { return nil }
        return rows[ppid]
    }

    static func executableName(_ command: String) -> String {
        let first = command.split(separator: " ").first.map(String.init) ?? ""
        let name = (first as NSString).lastPathComponent
        return name.hasPrefix("-") ? String(name.dropFirst()) : name
    }

    static func isLauncher(_ command: String) -> Bool {
        let name = executableName(command)
        let runners: Set = ["npm", "npx", "pnpm", "yarn", "bun", "bunx", "deno", "composer", "uv", "poetry", "pipenv",
                            "make", "turbo", "nx", "nodemon", "concurrently", "rails", "bundle", "cargo", "go", "air", "mix"]
        return runners.contains(name) || ["node", "python", "php", "ruby"].contains { name.hasPrefix($0) }
    }

    /// `sh -c "vite"` between a package runner and the server, not an interactive shell.
    static func isScriptShell(_ command: String) -> Bool {
        ["sh", "bash", "zsh", "dash", "fish"].contains(executableName(command)) && command.contains(" -c ")
    }
}

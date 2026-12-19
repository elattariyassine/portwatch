import AppKit
import PortwatchCore
import ServiceManagement

@MainActor @Observable
final class Model {
    private(set) var projects: [Listener] = []
    private(set) var others: [Listener] = []
    private(set) var recents: [RecentServer] = []
    private(set) var idle = IdleTracker()
    private(set) var updatedAt = Date()
    private(set) var message: String?

    var filter = ""
    var showSettings = false
    var expandedQR: String?

    var showOthers: Bool { didSet { defaults.set(showOthers, forKey: "showOthers") } }
    /// 0 = off.
    var autoStopMinutes: Int { didSet { defaults.set(autoStopMinutes, forKey: "autoStopMinutes"); if autoStopMinutes > 0 { Notifier.shared.requestPermission() } } }
    private(set) var pinned: Set<String> { didSet { defaults.set(Array(pinned), forKey: "pinned") } }

    let presence = Presence()
    private let defaults: UserDefaults
    /// Folder whose subfolders count as projects (tests use a temporary one).
    private let home: String
    /// processKey → why we stopped it, so the "Recently stopped" entry says so.
    private var stopping: [String: RecentServer.Reason] = [:]
    private var lastProjects: [Listener]?
    private var inFlight: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard, home: String = NSHomeDirectory(), startLoop: Bool = true) {
        self.defaults = defaults
        self.home = home
        showOthers = defaults.bool(forKey: "showOthers")
        autoStopMinutes = defaults.integer(forKey: "autoStopMinutes")
        pinned = Set(defaults.stringArray(forKey: "pinned") ?? [])
        recents = (defaults.data(forKey: "recents")).flatMap { try? JSONDecoder().decode([RecentServer].self, from: $0) } ?? []

        presence.onWake = { [weak self] in
            self?.idle.resetClock()
            Task { await self?.refresh() }
        }
        Notifier.shared.onRestart = { [weak self] request in self?.restart(request) }
        guard startLoop else { return }
        Task { [weak self] in
            while let self {
                await self.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // MARK: Derived

    func matches(_ text: String...) -> Bool {
        let query = filter.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty || text.contains { $0.lowercased().contains(query) }
    }
    var visibleProjects: [Listener] { projects.filter { matches($0.project ?? "", $0.command, String($0.port), $0.launchCommand ?? "") } }
    var visibleOthers: [Listener] { others.filter { matches($0.command, String($0.port)) } }
    var visibleRecents: [RecentServer] { recents.filter { matches($0.project, $0.command, String($0.port)) } }
    /// Total memory of dev servers, counting a runner shared by several ports once.
    var projectMemoryKB: Int {
        Dictionary(projects.map { ($0.launchPid ?? $0.pid, $0.memoryKB ?? 0) }, uniquingKeysWith: max).values.reduce(0, +)
    }

    func isPinned(_ listener: Listener) -> Bool { pinned.contains(listener.serverKey) }

    /// Seconds until auto-stop, or nil when it won't happen (off, pinned, in use, unknown).
    func secondsUntilStop(_ listener: Listener) -> TimeInterval? {
        guard autoStopMinutes > 0, !isPinned(listener), listener.connections == 0 else { return nil }
        return max(0, TimeInterval(autoStopMinutes * 60) - idle.idle(listener.processKey))
    }

    // MARK: Scanning

    /// Scans and updates state; callers that arrive mid-scan wait for that scan instead of starting another.
    func refresh() async {
        if let inFlight { return await inFlight.value }
        let task = Task {
            let all = await Task.detached { Scanner.scan() }.value
            apply(all, now: Date())
        }
        inFlight = task
        await task.value
        inFlight = nil
    }

    /// Folds one scan into state. Separate from `refresh` so tests can feed scans with a fake clock.
    func apply(_ all: [Listener], now: Date) {
        let current = all.filter { $0.isProject(home: home) }

        // Servers that vanished since the last scan go to "Recently stopped" (not on the first scan after launch).
        if let last = lastProjects {
            let alive = Set(all.map(\.processKey))
            for gone in last where !alive.contains(gone.processKey) {
                let reason = stopping.removeValue(forKey: gone.processKey) ?? .exited
                if let entry = RecentServer(gone, reason: reason, at: now) {
                    recents = RecentList.adding(entry, to: recents, now: now)
                }
            }
        }
        lastProjects = current
        recents = RecentList.pruned(recents, running: current, now: now)
        defaults.set(try? JSONEncoder().encode(recents), forKey: "recents")

        let connectionsKnown = current.allSatisfy { $0.connections != nil }
        idle.tick(now: now,
                  active: Dictionary(current.map { ($0.processKey, ($0.connections ?? 1) > 0) }, uniquingKeysWith: { $0 || $1 }),
                  countable: presence.isPresent && connectionsKnown)

        projects = current
        others = all.filter { !$0.isProject(home: home) }
        updatedAt = now
        stopIdleServers()
    }

    private func stopIdleServers() {
        guard autoStopMinutes > 0 else { return }
        for server in projects where stopping[server.processKey] == nil {
            guard let remaining = secondsUntilStop(server), remaining <= 0 else { continue }
            if stop(server, reason: .idle) {
                Notifier.shared.notifyIdleStop(server, minutes: autoStopMinutes)
            }
        }
    }

    // MARK: Actions

    /// Sends SIGTERM (or SIGKILL) to the listening process. Returns false if macOS refused.
    @discardableResult
    func stop(_ listener: Listener, reason: RecentServer.Reason = .stopped, force: Bool = false) -> Bool {
        guard Darwin.kill(listener.pid, force ? SIGKILL : SIGTERM) == 0 else {
            let why = errno == EPERM ? "it belongs to another user" : "it already exited"
            show("Couldn't stop \(listener.project ?? listener.command): \(why)")
            return false
        }
        stopping[listener.processKey] = reason
        if expandedQR == listener.id { expandedQR = nil }
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            await refresh()
        }
        return true
    }

    func restart(_ server: RecentServer) {
        restart(RestartRequest(project: server.project, port: server.port, command: server.command, cwd: server.cwd))
    }

    func restart(_ request: RestartRequest) {
        if let owner = (projects + others).first(where: { $0.port == request.port }) {
            show("Port \(request.port) is in use by \(owner.project ?? owner.command)")
            return
        }
        guard FileManager.default.fileExists(atPath: request.cwd) else {
            show("\(request.cwd) no longer exists")
            return
        }
        do {
            let script = try Restart.writeScript(command: request.command, cwd: request.cwd, project: request.project)
            NSWorkspace.shared.open(script)
            show("Restarting \(request.project) in Terminal…")
        } catch {
            show("Couldn't restart: \(error.localizedDescription)")
        }
    }

    func forget(_ server: RecentServer) {
        recents.removeAll { $0.id == server.id }
        defaults.set(try? JSONEncoder().encode(recents), forKey: "recents")
    }

    func clearRecents() {
        recents = []
        defaults.set(try? JSONEncoder().encode(recents), forKey: "recents")
    }

    func togglePin(_ listener: Listener) {
        if pinned.remove(listener.serverKey) == nil { pinned.insert(listener.serverKey) }
    }

    func unpinAll() { pinned = [] }

    func show(_ text: String) {
        message = text
        messageTask?.cancel()
        messageTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { message = nil }
        }
    }

    // MARK: Launch at login

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            do {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                show("Launch at login: \(error.localizedDescription)")
            }
        }
    }
}

struct RestartRequest: Sendable {
    let project: String
    let port: Int
    let command: String
    let cwd: String
}

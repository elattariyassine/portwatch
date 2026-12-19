import AppKit
import Foundation
import Testing
@testable import Portwatch
@testable import PortwatchCore

/// End-to-end: real servers, real `lsof`/`ps` scans, the real Model, a fake clock for idle time.
/// Servers run from a temporary folder that the Model treats as "home"; everything is cleaned up.
@MainActor
@Suite(.serialized)
struct ServerLifecycleTests {

    // MARK: Fixtures

    final class Sandbox {
        let dir: URL
        var processes: [Process] = []

        init() throws {
            dir = URL(fileURLWithPath: ServerLifecycleTests.testHome)
                .appendingPathComponent("portwatch-e2e-\(UUID().uuidString.prefix(8))", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        deinit {
            for process in processes where process.isRunning { process.terminate() }
            try? FileManager.default.removeItem(at: dir)
        }

        func folder(_ name: String) throws -> URL {
            let url = dir.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            return url
        }

        /// Starts `python3 -m http.server` in `folder` on a free port.
        func startPython(in folder: URL, bind: String = "127.0.0.1") throws -> (Process, Int) {
            let port = freePort()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
            process.arguments = ["-m", "http.server", String(port), "--bind", bind]
            process.currentDirectoryURL = folder
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            processes.append(process)
            return (process, port)
        }
    }

    /// A free port in the dev range (OS-assigned ports above 49152 are not treated as dev servers).
    nonisolated static func freePort() -> Int {
        for _ in 0..<200 {
            let port = Int.random(in: 20000..<40000)
            let fd = socket(AF_INET, SOCK_STREAM, 0)
            defer { close(fd) }
            var addr = sockaddr_in()
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = in_port_t(UInt16(port).bigEndian)
            addr.sin_addr.s_addr = INADDR_ANY
            let free = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
            }
            if free { return port }
        }
        fatalError("no free port")
    }

    /// Opens a TCP connection and keeps it open, like a browser tab with HMR.
    nonisolated static func connect(port: Int) -> Int32 {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = in_port_t(UInt16(port).bigEndian)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let ok = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
        }
        precondition(ok, "connect failed")
        return fd
    }

    /// Scans until `condition` holds (servers take a moment to bind or exit).
    static func scanUntil(_ timeout: Duration = .seconds(8), _ condition: ([Listener]) -> Bool) async -> [Listener] {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        var listeners = Scanner.scan()
        while !condition(listeners), clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(200))
            listeners = Scanner.scan()
        }
        return listeners
    }

    /// The real temp folder path: realpath keeps /private/var like lsof reports (Foundation strips /private).
    nonisolated static let testHome: String = {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX))
        return realpath(FileManager.default.temporaryDirectory.path, &buffer).map { String(cString: $0) }!
    }()

    static func makeModel() -> Model {
        let defaults = UserDefaults(suiteName: "portwatch-e2e-\(UUID().uuidString)")!
        return Model(defaults: defaults, home: testHome, startLoop: false)
    }

    // MARK: Tests

    @Test func idleServerIsStoppedRecordedAndRestarted() async throws {
        let sandbox = try Sandbox()
        let folder = try sandbox.folder("idle-shop")
        let (server, port) = try sandbox.startPython(in: folder)
        let model = Self.makeModel()
        model.autoStopMinutes = 1
        let t0 = Date()

        // Found, classified as a project, with memory and the command that started it.
        var scan = await Self.scanUntil { $0.contains { $0.port == port } }
        model.apply(scan, now: t0)
        let found = try #require(model.projects.first { $0.port == port })
        #expect(found.pid == server.processIdentifier)
        #expect(found.project == "idle-shop")
        #expect((found.memoryKB ?? 0) > 1000)
        #expect(found.launchCommand?.contains("http.server \(port)") == true)
        #expect(found.launchCwd == folder.path)
        #expect(found.connections == 0)

        // A connected client keeps it active: no idle time, no stop.
        let client = Self.connect(port: port)
        scan = await Self.scanUntil { $0.first { $0.port == port }?.connections ?? 0 > 0 }
        model.apply(scan, now: t0 + 25)
        model.apply(Scanner.scan(), now: t0 + 50)
        #expect(model.idle.idle(found.processKey) == 0)
        close(client)

        // Client gone (somewhere between t0+50 and t0+75): idle builds up by whole scan intervals.
        scan = await Self.scanUntil { $0.first { $0.port == port }?.connections == 0 }
        model.apply(scan, now: t0 + 75)
        model.apply(Scanner.scan(), now: t0 + 100)
        #expect(model.idle.idle(found.processKey) == 50)
        #expect(model.secondsUntilStop(try #require(model.projects.first { $0.port == port })) == 10)

        // The Mac "sleeps" overnight: the 8-hour gap is not counted, the server keeps running.
        model.apply(Scanner.scan(), now: t0 + 100 + 8 * 3600)
        #expect(model.idle.idle(found.processKey) == 50)
        #expect(server.isRunning)

        // One more awake tick crosses the 60 s limit: Portwatch stops it.
        model.apply(Scanner.scan(), now: t0 + 100 + 8 * 3600 + 25)
        server.waitUntilExit()
        #expect(server.terminationReason == .uncaughtSignal && server.terminationStatus == SIGTERM)

        // Next scan records it under "Recently stopped" with the idle reason.
        scan = await Self.scanUntil { !$0.contains { $0.port == port } }
        model.apply(scan, now: t0 + 100 + 8 * 3600 + 55)
        let recent = try #require(model.recents.first { $0.port == port })
        #expect(recent.reason == .idle && recent.cwd == folder.path && recent.project == "idle-shop")

        // Restart runs the same command in the same folder (here through zsh directly, not Terminal).
        let script = Restart.script(command: recent.command, cwd: recent.cwd, project: recent.project, shell: "/bin/zsh")
        let restart = Process()
        restart.executableURL = URL(fileURLWithPath: "/bin/zsh")
        restart.arguments = ["-c", script]
        restart.standardOutput = FileHandle.nullDevice
        restart.standardError = FileHandle.nullDevice
        try restart.run()
        sandbox.processes.append(restart)
        scan = await Self.scanUntil { $0.contains { $0.port == port } }
        let back = try #require(scan.first { $0.port == port })
        #expect(back.cwd == folder.path)
        model.apply(scan, now: t0 + 100 + 8 * 3600 + 60)
        #expect(!model.recents.contains { $0.port == port }, "running again, so it leaves Recently stopped")
        kill(back.pid, SIGTERM)
    }

    @Test func manualStopAndCrashAreLabelled() async throws {
        let sandbox = try Sandbox()
        let (stopped, stoppedPort) = try sandbox.startPython(in: try sandbox.folder("billing-api"))
        let (crashed, crashedPort) = try sandbox.startPython(in: try sandbox.folder("admin-dashboard"))
        let model = Self.makeModel()

        model.apply(await Self.scanUntil { s in [stoppedPort, crashedPort].allSatisfy { p in s.contains { $0.port == p } } }, now: Date())
        let target = try #require(model.projects.first { $0.port == stoppedPort })
        #expect(model.stop(target))
        kill(crashed.processIdentifier, SIGKILL)
        stopped.waitUntilExit()
        crashed.waitUntilExit()

        model.apply(await Self.scanUntil { s in ![stoppedPort, crashedPort].contains { p in s.contains { $0.port == p } } }, now: Date())
        #expect(model.recents.first { $0.port == stoppedPort }?.reason == .stopped)
        #expect(model.recents.first { $0.port == crashedPort }?.reason == .exited)
    }

    @Test func pinnedAndScreenOffServersAreNeverStopped() async throws {
        let sandbox = try Sandbox()
        let (pinnedServer, pinnedPort) = try sandbox.startPython(in: try sandbox.folder("pinned"))
        let (lockedServer, lockedPort) = try sandbox.startPython(in: try sandbox.folder("screen-off"))
        let model = Self.makeModel()
        model.autoStopMinutes = 1
        var now = Date()

        let scan = await Self.scanUntil { s in [pinnedPort, lockedPort].allSatisfy { p in s.contains { $0.port == p } } }
        model.apply(scan, now: now)
        model.togglePin(try #require(model.projects.first { $0.port == pinnedPort }))

        // Display goes to sleep: ten minutes pass without counting.
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(!model.presence.isPresent)
        for _ in 0..<24 { now += 25; model.apply(Scanner.scan(), now: now) }
        let locked = try #require(model.projects.first { $0.port == lockedPort })
        #expect(model.idle.idle(locked.processKey) == 0)
        #expect(lockedServer.isRunning && pinnedServer.isRunning)

        // Display back on: idle counts again, the unpinned one stops, the pinned one stays.
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        #expect(model.presence.isPresent)
        for _ in 0..<4 { now += 25; model.apply(Scanner.scan(), now: now) }
        lockedServer.waitUntilExit()
        #expect(!lockedServer.isRunning)
        #expect(pinnedServer.isRunning)
        #expect(model.secondsUntilStop(try #require(model.projects.first { $0.port == pinnedPort })) == nil)
    }

    @Test func npmScriptRestartsFromTheRunnerNotThePythonChild() async throws {
        guard let npm = Self.findNPM() else { return }
        let sandbox = try Sandbox()
        let folder = try sandbox.folder("npm-site")
        let port = Self.freePort()
        try #"{"name":"npm-site","scripts":{"dev":"/usr/bin/python3 -m http.server \#(port) --bind 127.0.0.1"}}"#
            .write(to: folder.appendingPathComponent("package.json"), atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: npm)
        process.arguments = ["run", "dev"]
        process.currentDirectoryURL = folder
        process.environment = ["PATH": (npm as NSString).deletingLastPathComponent + ":/usr/bin:/bin", "HOME": NSHomeDirectory(),
                               "npm_config_update_notifier": "false"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        sandbox.processes.append(process)

        let scan = await Self.scanUntil(.seconds(15)) { $0.contains { $0.port == port } }
        let server = try #require(scan.first { $0.port == port })
        #expect(server.pid != process.processIdentifier, "python is a child of npm")
        #expect(server.launchCommand == "npm run dev", "got \(server.launchCommand ?? "nil")")
        #expect(server.launchCwd == folder.path)

        let model = Self.makeModel()
        model.apply(scan, now: Date())
        #expect(model.stop(try #require(model.projects.first { $0.port == port })))
        process.waitUntilExit()   // npm exits once its child is gone
        model.apply(await Self.scanUntil { !$0.contains { $0.port == port } }, now: Date())
        #expect(model.recents.first { $0.port == port }?.command == "npm run dev")
    }

    @Test func restartRefusesABusyPortAndMissingFolder() async throws {
        let sandbox = try Sandbox()
        let (_, port) = try sandbox.startPython(in: try sandbox.folder("busy"))
        let model = Self.makeModel()
        model.apply(await Self.scanUntil { $0.contains { $0.port == port } }, now: Date())

        model.restart(RestartRequest(project: "other", port: port, command: "true", cwd: sandbox.dir.path))
        #expect(model.message?.contains("in use by busy") == true)

        model.restart(RestartRequest(project: "gone", port: Self.freePort(), command: "true", cwd: "/nonexistent/folder"))
        #expect(model.message?.contains("no longer exists") == true)
    }

    @Test func recentsPersistAcrossAppLaunches() async throws {
        let suite = "portwatch-e2e-\(UUID().uuidString)"
        let sandbox = try Sandbox()
        let (server, port) = try sandbox.startPython(in: try sandbox.folder("persisted"))
        let first = Model(defaults: UserDefaults(suiteName: suite)!, home: Self.testHome, startLoop: false)
        first.apply(await Self.scanUntil { $0.contains { $0.port == port } }, now: Date())
        server.terminate()
        server.waitUntilExit()
        first.apply(await Self.scanUntil { !$0.contains { $0.port == port } }, now: Date())

        // A new Model on the same defaults = Portwatch after a reboot.
        let relaunched = Model(defaults: UserDefaults(suiteName: suite)!, home: Self.testHome, startLoop: false)
        #expect(relaunched.recents.first { $0.port == port }?.project == "persisted")
        // The first scan after launch must not invent stops for servers it never saw.
        relaunched.apply(Scanner.scan(), now: Date())
        #expect(relaunched.recents.count == first.recents.count)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    static func findNPM() -> String? {
        let nvm = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".nvm/versions/node")
        let versions = (try? FileManager.default.contentsOfDirectory(atPath: nvm.path))?.sorted() ?? []
        let candidates = versions.reversed().map { nvm.appendingPathComponent("\($0)/bin/npm").path } + ["/opt/homebrew/bin/npm", "/usr/local/bin/npm"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

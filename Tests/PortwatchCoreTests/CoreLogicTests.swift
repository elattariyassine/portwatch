import Foundation
import Testing
@testable import PortwatchCore

// MARK: - Process tree

private let psFixture = """
    1     0  1000 10-00:00:00 /sbin/launchd
  500     1 20000  2:00:00 /Applications/iTerm.app/Contents/MacOS/iTerm2
  600   500  3000  1:59:00 -zsh
  700   600 50000  1:58:00 npm run dev
  710   700  1000  1:58:00 sh -c vite
  720   710 90000  1:58:00 node /Users/me/shop/node_modules/.bin/vite
  730   720 40000  1:58:00 /Users/me/shop/node_modules/esbuild/bin/esbuild --service=0.20.2
  800   600  8000    10:00 python3 -m http.server 8000
  900     1 30000  5:00:00 /Applications/Claude.app/Contents/MacOS/claude
  910   900  2000    20:00 /bin/zsh -c source ~/.snap && npm run dev
  920   910 50000    20:00 npm run dev
  930   920 70000    20:00 next-server (v15.1.0)
"""

@Test func launchRootClimbsRunnersAndStopsAtShells() {
    let table = ProcessTable(psOutput: psFixture)
    #expect(table.launchRoot(of: 720) == 700)          // vite ← sh -c ← npm run dev ← -zsh (stop)
    #expect(table.rows[700]?.command == "npm run dev")
    #expect(table.launchRoot(of: 800) == 800)          // started straight from the shell
    #expect(table.launchRoot(of: 930) == 920)          // agent shell `zsh -c` is not a runner's child: stop at npm
    #expect(table.rows[720]?.uptime == 7080)
}

@Test func treeMemorySumsRunnerServerAndWorkers() {
    let table = ProcessTable(psOutput: psFixture)
    let rssOnly: (Int32) -> Int? = { _ in nil }
    #expect(table.treeMemory(of: 700, footprint: rssOnly) == 50000 + 1000 + 90000 + 40000)
    #expect(table.treeMemory(of: 800, footprint: rssOnly) == 8000)
    #expect(table.treeMemory(of: 4242, footprint: rssOnly) == 0)
    #expect(table.treeMemory(of: 700, footprint: { $0 == 720 ? 300_000 : nil }) == 50000 + 1000 + 300_000 + 40000)
    #expect(ProcessTable.footprintKB(getpid()).map { $0 > 1000 } == true)
}

@Test func countsOnlyServerSideConnections() {
    let output = "p10\nf20\nn127.0.0.1:5173->127.0.0.1:61000\nf21\nn[::1]:5173->[::1]:61001\np99\nf3\nn127.0.0.1:61000->127.0.0.1:5173\nf4\nn10.0.0.2:52000->140.82.1.1:443\n"
    #expect(Scanner.parseConnections(output, ports: [5173, 8000]) == [5173: 2])
}

@Test func formatsMemory() {
    #expect(Scanner.formatMemory(kb: 512) == "1 MB")
    #expect(Scanner.formatMemory(kb: 340 * 1024) == "340 MB")
    #expect(Scanner.formatMemory(kb: 2_202_009) == "2.1 GB")
}

// MARK: - Idle time

@Test func idleCountsOnlyWhileUserIsPresent() {
    var tracker = IdleTracker()
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    tracker.tick(now: t0, active: ["a": false, "b": true], countable: true)
    #expect(tracker.idle("a") == 0)                     // first scan has no previous time

    tracker.tick(now: t0 + 5, active: ["a": false, "b": true], countable: true)
    #expect(tracker.idle("a") == 5 && tracker.idle("b") == 0)

    tracker.tick(now: t0 + 10, active: ["a": false], countable: false)   // screen locked
    #expect(tracker.idle("a") == 5)
    #expect(tracker.idleSeconds["b"] == nil)            // gone servers are forgotten

    tracker.tick(now: t0 + 15, active: ["a": true], countable: true)    // a browser tab connected
    #expect(tracker.idle("a") == 0)
}

@Test func sleepGapDoesNotCountAsIdle() {
    var tracker = IdleTracker()
    let t0 = Date(timeIntervalSince1970: 2_000_000)
    tracker.tick(now: t0, active: ["a": false], countable: true)
    tracker.tick(now: t0 + 5, active: ["a": false], countable: true)
    tracker.tick(now: t0 + 8 * 3600, active: ["a": false], countable: true)   // woke up next morning
    #expect(tracker.idle("a") == 5)
    tracker.tick(now: t0 + 8 * 3600 + 5, active: ["a": false], countable: true)
    #expect(tracker.idle("a") == 10)

    tracker.resetClock()
    tracker.tick(now: t0 + 8 * 3600 + 10, active: ["a": false], countable: true)
    #expect(tracker.idle("a") == 10)
}

@Test func clockGoingBackwardsIsIgnored() {
    var tracker = IdleTracker()
    let t0 = Date(timeIntervalSince1970: 3_000_000)
    tracker.tick(now: t0, active: ["a": false], countable: true)
    tracker.tick(now: t0 - 20, active: ["a": false], countable: true)
    #expect(tracker.idle("a") == 0)
}

// MARK: - Recently stopped

private func listener(port: Int, cwd: String, command: String? = "npm run dev") -> Listener {
    var l = Listener(pid: 1, processCount: 1, command: "node", port: port, loopbackOnly: true)
    l.cwd = cwd
    l.launchCwd = cwd
    l.launchCommand = command
    return l
}

@Test func recentListDedupesPrunesAndCaps() {
    let now = Date()
    var list: [RecentServer] = []
    for port in 3000..<3010 {
        list = RecentList.adding(RecentServer(listener(port: port, cwd: "/Users/me/p\(port)"), reason: .exited, at: now)!, to: list, now: now)
    }
    #expect(list.count == RecentList.limit)
    #expect(list.first?.port == 3009)

    let again = RecentServer(listener(port: 3009, cwd: "/Users/me/p3009"), reason: .idle, at: now)!
    list = RecentList.adding(again, to: list, now: now)
    #expect(list.filter { $0.port == 3009 }.count == 1 && list.first?.reason == .idle)

    let running = [listener(port: 3009, cwd: "/Users/me/p3009")]
    #expect(!RecentList.pruned(list, running: running, now: now).contains { $0.port == 3009 })
    #expect(RecentList.pruned(list, now: now + 8 * 86400).isEmpty)
}

@Test func recentListSurvivesEncoding() throws {
    let server = RecentServer(listener(port: 5173, cwd: "/Users/me/shop"), reason: .stopped, at: Date(timeIntervalSince1970: 0))!
    let decoded = try JSONDecoder().decode([RecentServer].self, from: JSONEncoder().encode([server]))
    #expect(decoded == [server])
}

@Test func unrestartableCommandsAreSkipped() {
    #expect(RecentServer(listener(port: 3000, cwd: "/Users/me/x", command: "next-server (v15.1.0)"), reason: .exited, at: Date()) == nil)
    #expect(RecentServer(listener(port: 3000, cwd: "/Users/me/x", command: nil), reason: .exited, at: Date()) == nil)
    #expect(Restart.canRestart("php artisan serve"))
}

// MARK: - Restart script

@Test func restartScriptQuotesFolderAndRunsCommand() {
    let script = Restart.script(command: "npm run dev", cwd: "/Users/me/it's here", project: "shop", shell: "/bin/zsh")
    #expect(script.hasPrefix("#!/bin/zsh -il\n"))
    #expect(script.contains("cd '/Users/me/it'\\''s here' || exit 1"))
    #expect(script.hasSuffix("\nnpm run dev"))
}

@Test func localAddressLooksLikeIPv4() {
    if let ip = LocalNetwork.ipv4Address() {
        #expect(ip.split(separator: ".").count == 4)
    }
}

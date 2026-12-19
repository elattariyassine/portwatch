import Foundation
import Testing
@testable import PortwatchCore

@Test func parsesAndMergesListeners() {
    let output = "p1980\ncnode\nf6\nn127.0.0.1:3000\nf7\nn[::1]:3000\np42\ncredis-server\nf6\nn*:6379\n"
    let listeners = Scanner.parseListeners(output)
    #expect(listeners.count == 2)
    #expect(listeners[0].port == 3000 && listeners[0].command == "node" && listeners[0].loopbackOnly)
    #expect(listeners[1].port == 6379 && listeners[1].pid == 42 && !listeners[1].loopbackOnly)
}

@Test func foldsWorkersAndDecodesNames() {
    let output = #"p90\ncnginx\nf6\nn127.0.0.1:80\np88\ncnginx\nf6\nn127.0.0.1:80\np7\ncCode\x20Helper\nf1\nn127.0.0.1:61000\n"#
        .replacingOccurrences(of: #"\n"#, with: "\n")
    let listeners = Scanner.parseListeners(output)
    #expect(listeners.map(\.command) == ["nginx", "Code Helper"])
    #expect(listeners[0].pid == 88 && listeners[0].processCount == 2)
}

@Test func classifiesProjects() {
    func make(_ cwd: String, _ port: Int) -> Listener {
        var l = Listener(pid: 1, processCount: 1, command: "node", port: port, loopbackOnly: true)
        l.cwd = cwd
        return l
    }
    #expect(make("/Users/me/code/app", 3000).isProject(home: "/Users/me"))
    #expect(!make("/Users/me/code/app", 61000).isProject(home: "/Users/me"))
    #expect(!make("/Users/me/Library/Herd", 80).isProject(home: "/Users/me"))
    #expect(!make("/Users/me", 4000).isProject(home: "/Users/me"))
    #expect(!make("/", 5000).isProject(home: "/Users/me"))
}

@Test func parsesCwdsAndUptimes() {
    #expect(Scanner.parseCwds("p12\nfcwd\nn/Users/me/app\np13\nfcwd\nn/\n") == [12: "/Users/me/app", 13: "/"])
    #expect(Scanner.parseUptimes("  12       01:05\n  13    02:00:00\n  14 3-00:00:10\n") == [12: 65, 13: 7200, 14: 259_210])
    #expect(Scanner.formatUptime(65) == "1m")
    #expect(Scanner.formatUptime(7260) == "2h 1m")
}

@Test func scanFindsRealListener() throws {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    var len = socklen_t(MemoryLayout<sockaddr_in>.size)
    let bound = withUnsafeMutablePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, len) == 0 && listen(fd, 1) == 0 && getsockname(fd, $0, &len) == 0 }
    }
    try #require(bound)
    let port = Int(UInt16(bigEndian: addr.sin_port))
    let found = Scanner.scan().first { $0.pid == getpid() && $0.port == port }
    #expect(found?.loopbackOnly == true)
    #expect(found?.cwd != nil && found?.uptime != nil)
}

@Test func namesGenericFoldersWithParent() {
    var l = Listener(pid: 1, processCount: 1, command: "php", port: 8000, loopbackOnly: true)
    l.cwd = "/Users/me/centralizr/app/public"
    l.projectRoot = "/Users/me/centralizr/app"
    #expect(l.project == "centralizr/app")
    #expect(l.subpath == "public")
    l.projectRoot = "/Users/me/shop"
    #expect(l.project == "shop")
}

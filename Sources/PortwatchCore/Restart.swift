import Foundation

public enum Restart {
    /// False for commands that cannot be re-run as typed, like process titles that servers set
    /// for themselves ("next-server (v15.1)").
    /// shortcut: `ps` joins argv with spaces, so arguments that contain spaces are not re-quoted; read KERN_PROCARGS2 if that bites.
    public static func canRestart(_ command: String) -> Bool {
        guard let first = command.split(separator: " ").first, !command.contains("\n") else { return false }
        let isTitle = command.hasSuffix(")") && command.contains(" (")
        return !isTitle && !first.contains("(") && !first.contains(":") && !first.hasPrefix("[")
    }

    /// A `.command` script that Terminal runs: cd into the project and start the server again.
    /// Uses an interactive login shell so nvm, asdf, Herd and Homebrew paths from your dotfiles apply.
    public static func script(command: String, cwd: String, project: String, shell: String = loginShell) -> String {
        """
        #!\(shell) -il
        cd \(quote(cwd)) || exit 1
        printf '\\033[1mPortwatch\\033[0m restarting %s\\n$ %s\\n\\n' \(quote(project)) \(quote(command))
        \(command)
        """
    }

    /// The user's login shell from the account database; apps launched from Finder have no $SHELL.
    public static var loginShell: String {
        getpwuid(getuid()).flatMap { String(cString: $0.pointee.pw_shell) } ?? "/bin/zsh"
    }

    public static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Writes the script to Caches and returns its URL.
    public static func writeScript(command: String, cwd: String, project: String) throws -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Portwatch", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safeName = project.replacingOccurrences(of: "/", with: "-")
        let url = dir.appendingPathComponent("restart-\(safeName).command")
        try script(command: command, cwd: cwd, project: project).write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        return url
    }
}

public enum LocalNetwork {
    /// This Mac's IPv4 address on Wi-Fi or Ethernet (en*), for opening a server from a phone.
    public static func ipv4Address() -> String? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }
        var candidates: [(name: String, address: String)] = []
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(entry.pointee.ifa_flags)
            guard let addr = entry.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: entry.pointee.ifa_name)
            guard name.hasPrefix("en") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let address = String(cString: host)
            if !address.hasPrefix("169.254.") { candidates.append((name, address)) }
        }
        return candidates.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.first?.address
    }
}

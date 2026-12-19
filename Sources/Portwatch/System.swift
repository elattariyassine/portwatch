import AppKit
import PortwatchCore
import UserNotifications

/// Whether you're at your Mac: awake, display on, screen unlocked, your session in front.
/// Idle time only counts while this is true.
@MainActor @Observable
final class Presence {
    private(set) var awake = true
    private(set) var displayOn = true
    private(set) var unlocked = true
    private(set) var sessionActive = true
    var isPresent: Bool { awake && displayOn && unlocked && sessionActive }
    var onWake: (() -> Void)?

    @ObservationIgnored private var tokens: [NSObjectProtocol] = []

    init() {
        let workspace = NSWorkspace.shared.notificationCenter
        observe(workspace, NSWorkspace.willSleepNotification) { $0.awake = false }
        observe(workspace, NSWorkspace.didWakeNotification) { $0.awake = true; $0.onWake?() }
        observe(workspace, NSWorkspace.screensDidSleepNotification) { $0.displayOn = false }
        observe(workspace, NSWorkspace.screensDidWakeNotification) { $0.displayOn = true }
        observe(workspace, NSWorkspace.sessionDidResignActiveNotification) { $0.sessionActive = false }
        observe(workspace, NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionActive = true }
        let distributed = DistributedNotificationCenter.default()
        observe(distributed, Notification.Name("com.apple.screenIsLocked")) { $0.unlocked = false }
        observe(distributed, Notification.Name("com.apple.screenIsUnlocked")) { $0.unlocked = true }
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ update: @escaping @MainActor (Presence) -> Void) {
        tokens.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self { update(self) } }
        })
    }
}

/// Local notifications with a Restart button for servers Portwatch stopped.
final class Notifier: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    static let shared = Notifier()
    @MainActor var onRestart: ((RestartRequest) -> Void)?

    private var center: UNUserNotificationCenter? {
        // UNUserNotificationCenter crashes outside an app bundle (swift run, tests).
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    func setUp() {
        guard let center else { return }
        center.delegate = self
        let restart = UNNotificationAction(identifier: "restart", title: "Restart")
        center.setNotificationCategories([UNNotificationCategory(identifier: "stopped", actions: [restart], intentIdentifiers: [])])
    }

    func requestPermission() {
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func notifyIdleStop(_ server: Listener, minutes: Int) {
        guard let center, let command = server.launchCommand, let cwd = server.launchCwd else { return }
        let content = UNMutableNotificationContent()
        let name = server.project ?? server.command
        content.title = "Stopped \(name)"
        let freed = server.memoryKB.map { ", freed \(Scanner.formatMemory(kb: $0))" } ?? ""
        content.body = "Port \(server.port) was idle for \(Settings.label(minutes: minutes))\(freed)."
        content.categoryIdentifier = Restart.canRestart(command) ? "stopped" : ""
        content.userInfo = ["project": name, "port": server.port, "command": command, "cwd": cwd]
        center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard response.actionIdentifier == "restart",
              let project = info["project"] as? String, let port = info["port"] as? Int,
              let command = info["command"] as? String, let cwd = info["cwd"] as? String else { return }
        let request = RestartRequest(project: project, port: port, command: command, cwd: cwd)
        await MainActor.run { onRestart?(request) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

enum Settings {
    static let autoStopChoices = [0, 30, 60, 120, 240]

    static func label(minutes: Int) -> String {
        switch minutes {
        case 0: "Never"
        case ..<60: "\(minutes) min"
        case 60: "1 hour"
        default: "\(minutes / 60) hours"
        }
    }
}

/// Apps to open a project folder in: the first installed editor, and the user's terminal.
enum Apps {
    private static let editors = [
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.microsoft.VSCode",
        "dev.zed.Zed",
        "com.sublimetext.4",
        "com.panic.Nova",
        "com.jetbrains.PhpStorm",
        "com.jetbrains.WebStorm",
        "com.jetbrains.intellij",
    ]

    static let editor: (name: String, url: URL)? = first(of: editors)
    static let terminal: (name: String, url: URL)? = first(of: ["com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "com.apple.Terminal"])

    private static func first(of ids: [String]) -> (name: String, url: URL)? {
        for id in ids {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return (FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""), url)
            }
        }
        return nil
    }

    static func open(folder: String, with app: URL) {
        NSWorkspace.shared.open([URL(fileURLWithPath: folder)], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}

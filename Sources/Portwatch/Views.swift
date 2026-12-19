import AppKit
import CoreImage.CIFilterBuiltins
import PortwatchCore
import SwiftUI

// MARK: - Panel

struct PanelView: View {
    @Bindable var model: Model
    @State private var contentHeight: CGFloat = 200
    @State private var panelHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)
            if model.showSettings {
                SettingsView(model: model)
            } else {
                SearchField(text: $model.filter)
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 2)
                ScrollView {
                    content
                        .background(GeometryReader { Color.clear.preference(key: HeightKey.self, value: $0.size.height) })
                }
                .scrollIndicators(.automatic)
                // A ScrollView has no ideal height inside a MenuBarExtra window, so size it from its content.
                .frame(height: min(max(contentHeight, 60), 520))
                .onPreferenceChange(HeightKey.self) { height in
                    MainActor.assumeIsolated { contentHeight = height }
                }
            }
            Divider().opacity(0.6)
            footer
        }
        .frame(width: 384)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { Color.clear.preference(key: PanelHeightKey.self, value: $0.size.height) })
        .onPreferenceChange(PanelHeightKey.self) { height in
            MainActor.assumeIsolated { panelHeight = height }
        }
        .background(WindowSizer(height: panelHeight))
        .frame(maxHeight: .infinity, alignment: .top)
        .task { await model.refresh() }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text("Portwatch").font(.system(size: 13, weight: .semibold))
                Text(summary).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            IconButton(symbol: model.showSettings ? "xmark" : "gearshape", help: model.showSettings ? "Close settings" : "Settings") {
                withAnimation(.snappy(duration: 0.2)) { model.showSettings.toggle() }
            }
            IconButton(symbol: "arrow.clockwise", help: "Refresh") { Task { await model.refresh() } }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var summary: String {
        let n = model.projects.count
        guard n > 0 else { return "No dev servers running" }
        return "\(n) dev server\(n == 1 ? "" : "s") · \(Scanner.formatMemory(kb: model.projectMemoryKB))"
    }

    @ViewBuilder private var content: some View {
        let projects = model.visibleProjects
        let recents = model.visibleRecents
        let others = model.visibleOthers
        VStack(alignment: .leading, spacing: 1) {
            SectionLabel(title: "Projects", count: projects.count)
            if projects.isEmpty {
                EmptyState(filtering: !model.filter.isEmpty)
            } else {
                ForEach(projects) { ServerRow(listener: $0, isProject: true, model: model) }
            }

            if !recents.isEmpty {
                HStack {
                    SectionLabel(title: "Recently stopped", count: recents.count)
                    Spacer()
                    Button("Clear") { withAnimation { model.clearRecents() } }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 8)
                        .padding(.top, 8)
                }
                ForEach(recents) { RecentRow(server: $0, model: model) }
            }

            othersToggle(count: others.count)
            if model.showOthers || !model.filter.isEmpty {
                ForEach(others) { ServerRow(listener: $0, isProject: false, model: model) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }

    private func othersToggle(count: Int) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.2)) { model.showOthers.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
                    .rotationEffect(.degrees(model.showOthers || !model.filter.isEmpty ? 90 : 0))
                Text("APPS & SERVICES")
                Text("\(count)").foregroundStyle(.tertiary)
                Spacer()
            }
            .font(.system(size: 10, weight: .semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack(spacing: 6) {
            if let message = model.message {
                Image(systemName: "info.circle.fill").foregroundStyle(Color.mint)
                Text(message).lineLimit(1).truncationMode(.middle)
            } else {
                Button {
                    withAnimation(.snappy(duration: 0.2)) { model.showSettings = true }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: model.autoStopMinutes > 0 ? "moon.zzz.fill" : "moon.zzz")
                            .foregroundStyle(model.autoStopMinutes > 0 ? Color.mint : .secondary)
                        Text(model.autoStopMinutes > 0 ? "Stops idle servers after \(Settings.label(minutes: model.autoStopMinutes))" : "Auto-stop is off")
                    }
                }
                .buttonStyle(.plain)
                .help("Change in Settings")
            }
            Spacer()
            Button("Quit") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
                .buttonStyle(.plain)
                .fontWeight(.medium)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .animation(.easeOut(duration: 0.2), value: model.message)
    }
}

private struct PanelHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// MenuBarExtra windows grow with their content but never shrink: the content then floats centered in a
/// too-tall window with a stale shadow. Resize the window to the content, keeping its top edge under the icon.
private struct WindowSizer: NSViewRepresentable {
    let height: CGFloat

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let height = height
        DispatchQueue.main.async {
            guard height > 0, let window = view.window else { return }
            var frame = window.frame
            let target = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: frame.width, height: height)).height
            guard abs(frame.height - target) > 0.5 else { return }
            frame.origin.y += frame.height - target
            frame.size.height = target
            window.setFrame(frame, display: true, animate: false)
            window.invalidateShadow()
        }
    }
}

private struct HeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct SearchField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .medium)).foregroundStyle(.tertiary)
            TextField("Filter by project, port or command", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($focused)
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .help("Clear filter")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 28)
        .background(Color.primary.opacity(focused ? 0.07 : 0.045), in: .rect(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Color.mint.opacity(0.6) : .clear, lineWidth: 1))
    }
}

struct SectionLabel: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title.uppercased())
            Text("\(count)").foregroundStyle(.tertiary)
        }
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.6)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
        .padding(.top, 10)
        .padding(.bottom, 4)
    }
}

struct EmptyState: View {
    let filtering: Bool

    var body: some View {
        VStack(spacing: 6) {
            Image(nsImage: Glyph.menuBar)
                .resizable()
                .frame(width: 24, height: 24)
                .opacity(0.35)
            Text(filtering ? "No matches" : "No dev servers running").font(.system(size: 12, weight: .medium))
            Text(filtering ? "Try a port number or project name." : "Start one in a project folder and it shows up here.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 96)
    }
}

// MARK: - Server row

struct ServerRow: View {
    let listener: Listener
    let isProject: Bool
    let model: Model
    @State private var hovering = false
    @State private var confirmStop = false
    @State private var copied = false

    private var url: URL { URL(string: "http://localhost:\(listener.port)")! }
    private var showingQR: Bool { model.expandedQR == listener.id }
    private var title: String { isProject ? (listener.project ?? listener.command) : listener.command }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                PortPill(port: listener.port, tint: isProject ? .mint : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        if isProject { ActivityDot(connections: listener.connections) }
                        Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        if model.isPinned(listener) {
                            Image(systemName: "pin.fill").font(.system(size: 9)).foregroundStyle(.secondary).help("Kept alive: never auto-stopped")
                        }
                    }
                    subtitle
                }
                .help(listener.launchCommand.map { "\($0)\n\(listener.cwd ?? "")" } ?? listener.cwd ?? "")
                Spacer(minLength: 4)
                trailing
            }
            .padding(.horizontal, 8)
            .frame(height: 46)
            .contentShape(.rect)
            .onTapGesture { NSWorkspace.shared.open(url) }

            if showingQR {
                PhoneCard(listener: listener)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(hovering || showingQR ? Color.primary.opacity(0.055) : .clear, in: .rect(cornerRadius: 9))
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { hovering = inside }
            if !inside { confirmStop = false }
        }
        .contextMenu { menu }
    }

    private var subtitle: some View {
        HStack(spacing: 0) {
            Text(details).foregroundStyle(.secondary)
            if let badge = idleBadge {
                Text(" · ").foregroundStyle(.secondary)
                Text(badge.text).foregroundStyle(badge.urgent ? Color.warn : .secondary)
            }
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .truncationMode(.middle)
        .monospacedDigit()
    }

    private var details: String {
        var parts = [isProject ? listener.command : nil]
        if listener.processCount > 1 { parts.append("\(listener.processCount) processes") }
        parts.append(listener.uptime.map(Scanner.formatUptime))
        parts.append(listener.memoryKB.map { Scanner.formatMemory(kb: $0) })
        if isProject { parts.append(listener.subpath) }
        let text = parts.compactMap { $0 }.joined(separator: " · ")
        return text.isEmpty ? "pid \(listener.pid)" : text
    }

    private var idleBadge: (text: String, urgent: Bool)? {
        guard isProject, listener.connections == 0 else { return nil }
        if let remaining = model.secondsUntilStop(listener), remaining <= 15 * 60, model.idle.idle(listener.processKey) >= 60 {
            return ("stops in \(max(1, Int(remaining / 60)))m", true)
        }
        let idle = Int(model.idle.idle(listener.processKey))
        return idle >= 300 ? ("idle \(Scanner.formatUptime(idle))", false) : nil
    }

    @ViewBuilder private var trailing: some View {
        if hovering {
            HStack(spacing: 2) {
                if isProject {
                    IconButton(symbol: "qrcode", help: "Open on your phone", active: showingQR) {
                        withAnimation(.snappy(duration: 0.22)) { model.expandedQR = showingQR ? nil : listener.id }
                    }
                }
                IconButton(symbol: "safari", help: "Open \(url.absoluteString)") { NSWorkspace.shared.open(url) }
                IconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: "Copy URL") { copyURL() }
                stopButton
            }
            .transition(.opacity)
        } else if !listener.loopbackOnly {
            Image(systemName: "wifi")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.warn)
                .help("Listening on all interfaces: reachable from your network")
        }
    }

    @ViewBuilder private var stopButton: some View {
        if confirmStop {
            Button("Stop") { model.stop(listener) }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(.red, in: .capsule)
                .help("Send SIGTERM to pid \(listener.pid)")
        } else {
            IconButton(symbol: "stop.circle", help: "Stop \(title)", tint: .red) { confirmStop = true }
        }
    }

    @ViewBuilder private var menu: some View {
        Button("Open in Browser") { NSWorkspace.shared.open(url) }
        Button("Copy URL") { copyURL() }
        if isProject {
            Button(showingQR ? "Hide Phone QR Code" : "Open on Phone…") { model.expandedQR = showingQR ? nil : listener.id }
        }
        if let folder = listener.projectRoot ?? listener.cwd {
            Divider()
            if isProject, let editor = Apps.editor { Button("Open in \(editor.name)") { Apps.open(folder: folder, with: editor.url) } }
            if isProject, let terminal = Apps.terminal { Button("Open in \(terminal.name)") { Apps.open(folder: folder, with: terminal.url) } }
            Button("Reveal in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder) }
        }
        Divider()
        if isProject {
            Toggle("Keep Alive (Never Auto-Stop)", isOn: Binding(get: { model.isPinned(listener) }, set: { _ in model.togglePin(listener) }))
        }
        if let command = listener.launchCommand {
            Button("Copy Start Command") { copy(command) }
        }
        Button("Copy PID \(String(listener.pid))") { copy(String(listener.pid)) }
        Divider()
        Button("Stop \(title)") { model.stop(listener) }
        Button("Force Quit \(title)") { model.stop(listener, force: true) }
    }

    private func copyURL() {
        copy(url.absoluteString)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.2)); copied = false }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

struct PortPill: View {
    let port: Int
    let tint: Color

    var body: some View {
        Text(String(port))
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(tint)
            .frame(width: 56, height: 24)
            .background(tint.opacity(0.13), in: .rect(cornerRadius: 6))
    }
}

/// Green when a browser tab or client is connected, hollow when idle.
struct ActivityDot: View {
    let connections: Int?

    var body: some View {
        let active = (connections ?? 0) > 0
        Circle()
            .fill(active ? Color.mint : .clear)
            .strokeBorder(active ? Color.mint : Color.secondary.opacity(0.5), lineWidth: 1.2)
            .frame(width: 7, height: 7)
            .help(active ? "\(connections!) open connection\(connections == 1 ? "" : "s")" : "No open connections")
    }
}

// MARK: - Phone QR

struct PhoneCard: View {
    let listener: Listener
    @State private var copied = false

    var body: some View {
        let ip = LocalNetwork.ipv4Address()
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                if !listener.loopbackOnly, let ip, let image = QRCode.image(for: "http://\(ip):\(listener.port)") {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 112, height: 112)
                        .padding(6)
                        .background(.white, in: .rect(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Scan with your phone").font(.system(size: 12, weight: .semibold))
                        Text(verbatim: "http://\(ip):\(listener.port)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Color.mint)
                            .textSelection(.enabled)
                        Text("Your phone must be on the same Wi-Fi network as this Mac.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Image(systemName: listener.loopbackOnly ? "lock.laptopcomputer" : "wifi.slash")
                        .font(.system(size: 22))
                        .foregroundStyle(.secondary)
                        .frame(width: 40)
                    VStack(alignment: .leading, spacing: 5) {
                        if listener.loopbackOnly {
                            Text("Only reachable from this Mac").font(.system(size: 12, weight: .semibold))
                            Text("Start it on all interfaces to open it on your phone, e.g.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                            Text(hint)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                        } else {
                            Text("Not connected to a network").font(.system(size: 12, weight: .semibold))
                            Text("Join Wi-Fi or Ethernet to open this server on your phone.")
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            if isNext, !listener.loopbackOnly, let ip { nextHint(ip: ip) }
        }
        .padding(10)
        .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 8))
    }

    /// Next.js 15+ blocks dev assets and hot reload for origins not in `allowedDevOrigins`: the page loads on the phone but stays inert.
    private func nextHint(ip: String) -> some View {
        let line = "allowedDevOrigins: ['\(ip)'],"
        return VStack(alignment: .leading, spacing: 5) {
            Text("Next.js: buttons dead on your phone?").font(.system(size: 12, weight: .semibold))
            Text("Allow this Mac's address in next.config, then restart the dev server.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Text(verbatim: line)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.mint)
                    .textSelection(.enabled)
                Spacer(minLength: 0)
                IconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: "Copy next.config line") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(line, forType: .string)
                    copied = true
                    Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 6))
        }
    }

    /// The listener's own title ("next-server (v15…)") or its runner ("next dev"); `npm run dev` alone names neither.
    private var isNext: Bool {
        [listener.command, listener.launchCommand ?? ""].contains { $0.lowercased().contains("next") }
    }

    private var hint: String {
        let command = (listener.launchCommand ?? listener.command).lowercased()
        if command.contains("artisan") { return "php artisan serve --host 0.0.0.0" }
        if isNext { return "next dev -H 0.0.0.0" }
        if command.contains("http.server") { return "python3 -m http.server --bind 0.0.0.0" }
        if command.contains("rails") { return "rails s -b 0.0.0.0" }
        return "vite --host   or   npm run dev -- --host"
    }
}

enum QRCode {
    static func image(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return nil }
        let rep = NSCIImageRep(ciImage: output)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - Recently stopped

struct RecentRow: View {
    let server: RecentServer
    let model: Model
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            PortPill(port: server.port, tint: .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.project).font(.system(size: 13, weight: .medium)).lineLimit(1).foregroundStyle(.primary.opacity(0.85))
                Text("\(reason) \(server.stoppedAt.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .help("\(server.command)\n\(server.cwd)")
            Spacer(minLength: 4)
            if hovering {
                IconButton(symbol: "xmark", help: "Remove from list") { withAnimation { model.forget(server) } }
            }
            Button {
                model.restart(server)
            } label: {
                Label("Restart", systemImage: "arrow.clockwise")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 9)
                    .frame(height: 22)
                    .foregroundStyle(Color.mint)
                    .background(Color.mint.opacity(0.13), in: .capsule)
            }
            .buttonStyle(.plain)
            .help("Run `\(server.command)` in \(server.cwd)")
        }
        .padding(.horizontal, 8)
        .frame(height: 46)
        .background(hovering ? Color.primary.opacity(0.055) : .clear, in: .rect(cornerRadius: 9))
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Restart") { model.restart(server) }
            Button("Copy Start Command") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("cd \(Restart.quote(server.cwd)) && \(server.command)", forType: .string)
            }
            Button("Reveal in Finder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: server.cwd) }
            Divider()
            Button("Remove from List") { model.forget(server) }
        }
    }

    private var reason: String {
        switch server.reason {
        case .stopped: "Stopped"
        case .idle: "Auto-stopped when idle"
        case .exited: "Exited"
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @Bindable var model: Model
    @State private var launchAtLogin = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            group(title: "Stop idle dev servers") {
                HStack {
                    Text("Stop after").font(.system(size: 13))
                    Spacer()
                    Picker("", selection: $model.autoStopMinutes) {
                        ForEach(Settings.autoStopChoices, id: \.self) { Text(Settings.label(minutes: $0)).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .fixedSize()
                }
                Text("A server counts as idle when no browser tab or client is connected. Time only counts while you're at your Mac: sleep, a locked screen or a display that's off never count. You get a notification with a Restart button, and pinned servers (Keep Alive) are never stopped.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            group(title: "General") {
                Toggle(isOn: $launchAtLogin) {
                    Text("Launch at login").font(.system(size: 13))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .onChange(of: launchAtLogin) { _, value in
                    model.launchAtLogin = value
                    launchAtLogin = model.launchAtLogin
                }
                if !model.pinned.isEmpty {
                    HStack {
                        Text("\(model.pinned.count) server\(model.pinned.count == 1 ? "" : "s") kept alive").font(.system(size: 13))
                        Spacer()
                        Button("Unpin All") { model.unpinAll() }.controlSize(.small)
                    }
                }
            }
            HStack {
                Text("Portwatch \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev")")
                Spacer()
                Text("Never uses the network")
            }
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .onAppear { launchAtLogin = model.launchAtLogin }
    }

    private func group(title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .tracking(0.6)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10, content: content)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.045), in: .rect(cornerRadius: 9))
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
    }
}

// MARK: - Buttons

struct IconButton: View {
    let symbol: String
    let help: String
    var tint: Color = .secondary
    var active = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.mint : tint)
                .frame(width: 24, height: 24)
                .background(hovering || active ? Color.primary.opacity(0.09) : .clear, in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        .onHover { hovering = $0 }
    }
}

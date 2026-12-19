import AppKit
import SwiftUI

/// `Portwatch --snapshot out.png [dark] [settings] [qr=PORT] [filter=TEXT]` renders the live panel
/// to a PNG and exits (for checking the UI and landing-page shots; a menu bar panel can't be captured headlessly).
@MainActor
enum Snapshot {
    static func runIfRequested(model: Model) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let path = args[i + 1]
        let options = Array(args.dropFirst(i + 2))
        let value = { (key: String) in options.first { $0.hasPrefix(key + "=") }.map { String($0.dropFirst(key.count + 1)) } }

        Task { @MainActor in
            await model.refresh()
            model.showSettings = options.contains("settings")
            model.filter = value("filter") ?? ""
            if let port = value("qr").flatMap(Int.init) {
                model.expandedQR = model.projects.first { $0.port == port }?.id
            }
            let view = NSHostingView(rootView: PanelView(model: model)
                .background(Color(nsColor: .windowBackgroundColor)))
            view.appearance = NSAppearance(named: options.contains("dark") ? .darkAqua : .aqua)
            view.setFrameSize(NSSize(width: 384, height: 800))
            let window = NSWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.contentView = view
            // Two passes: the scroll area sizes itself from its measured content.
            for _ in 0..<2 {
                try? await Task.sleep(for: .milliseconds(400))
                view.layoutSubtreeIfNeeded()
                view.setFrameSize(view.fittingSize)
            }
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(1) }
            view.cacheDisplay(in: view.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            exit(0)
        }
    }
}

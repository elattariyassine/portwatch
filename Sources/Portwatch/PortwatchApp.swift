import AppKit
import PortwatchCore
import SwiftUI

@main
struct PortwatchApp: App {
    @State private var model: Model

    init() {
        Notifier.shared.setUp()
        let model = Model()
        _model = State(initialValue: model)
        Snapshot.runIfRequested(model: model)
    }

    var body: some Scene {
        MenuBarExtra {
            PanelView(model: model)
        } label: {
            Image(nsImage: Glyph.menuBar)
            if !model.projects.isEmpty { Text("\(model.projects.count)") }
        }
        .menuBarExtraStyle(.window)
    }
}

enum Glyph {
    /// Same drawing as brand/glyph.svg, as a template so it follows the menu bar's light/dark tint.
    @MainActor static let menuBar: NSImage = {
        let svg = """
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="18" height="18">
          <rect x="10" y="1" width="4" height="2.6" rx="1.2" fill="#000"/>
          <circle cx="12" cy="13.5" r="8.6" fill="none" stroke="#000" stroke-width="2.2"/>
          <path d="M8 10.6h8v4.6h-2v1.9h-4v-1.9H8z" fill="#000"/>
        </svg>
        """
        let image = NSImage(data: Data(svg.utf8)) ?? NSImage(systemSymbolName: "network", accessibilityDescription: nil)!
        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        return image
    }()
}

extension Color {
    /// Brand green: deeper in light mode so text on the tinted pill keeps contrast.
    static let mint = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.20, green: 0.83, blue: 0.60, alpha: 1)
            : NSColor(red: 0.02, green: 0.55, blue: 0.38, alpha: 1)
    })
    static let warn = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.98, green: 0.57, blue: 0.24, alpha: 1)
            : NSColor(red: 0.85, green: 0.40, blue: 0.05, alpha: 1)
    })
}

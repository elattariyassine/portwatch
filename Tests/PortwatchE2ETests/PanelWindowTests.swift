import AppKit
import SwiftUI
import Testing
@testable import Portwatch

/// The panel window must follow its content: shrink when Settings or a filter makes it shorter,
/// grow back, and keep its top edge (under the menu bar icon) fixed.
@MainActor
struct PanelWindowTests {
    @Test func windowShrinksAndGrowsWithContentKeepingItsTop() async throws {
        _ = NSApplication.shared
        let model = Model(defaults: UserDefaults(suiteName: "portwatch-ui-\(UUID().uuidString)")!, startLoop: false)
        await model.refresh()

        let window = NSWindow(contentRect: NSRect(x: 200, y: 100, width: 384, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false  // Swift owns it; AppKit releasing it on close double-frees
        window.contentView = NSHostingView(rootView: PanelView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let top = window.frame.maxY

        func settle() async { for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(80)) } }
        func fitted() -> CGFloat { window.contentView!.fittingSize.height }

        await settle()
        let listHeight = window.frame.height
        #expect(listHeight < 900, "an oversized window shrinks to the panel")
        #expect(abs(listHeight - fitted()) < 1)
        #expect(abs(window.frame.maxY - top) < 0.5)

        model.filter = "zz-no-such-server"
        await settle()
        #expect(window.frame.height < listHeight, "filtering shrinks the window")
        #expect(abs(window.frame.height - fitted()) < 1)
        #expect(abs(window.frame.maxY - top) < 0.5)

        model.filter = ""
        model.showSettings = true
        await settle()
        #expect(abs(window.frame.height - fitted()) < 1, "settings fits exactly")
        #expect(abs(window.frame.maxY - top) < 0.5)

        model.showSettings = false
        await settle()
        #expect(abs(window.frame.height - listHeight) < 1, "back to the list height")
        #expect(abs(window.frame.maxY - top) < 0.5)
    }
}

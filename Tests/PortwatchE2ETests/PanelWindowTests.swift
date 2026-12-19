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

        // Start oversized but fully on screen: AppKit moves windows that stick out, which CI's small display would.
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1024, height: 768)
        let startHeight = min(900, visible.height - 40)
        let window = NSWindow(contentRect: NSRect(x: visible.minX + 20, y: visible.minY + 20, width: 384, height: startHeight), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false  // Swift owns it; AppKit releasing it on close double-frees
        window.contentView = NSHostingView(rootView: PanelView(model: model))
        window.orderFrontRegardless()
        defer { window.close() }
        let top = window.frame.maxY

        func settle() async { for _ in 0..<6 { try? await Task.sleep(for: .milliseconds(80)) } }
        func fitted() -> CGFloat { window.contentView!.fittingSize.height }

        await settle()
        let listHeight = window.frame.height
        #expect(listHeight < startHeight, "an oversized window shrinks to the panel")
        #expect(abs(listHeight - fitted()) < 1)
        #expect(abs(window.frame.maxY - top) < 0.5)

        model.filter = "zz-no-such-server"
        await settle()
        if !model.projects.isEmpty {  // with no servers (CI) the list is already the empty state
            #expect(window.frame.height < listHeight, "filtering shrinks the window")
        }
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

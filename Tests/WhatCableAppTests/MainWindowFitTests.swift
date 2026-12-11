import XCTest
import AppKit
import SwiftUI
import WhatCableAppKit
import WhatCablePlugins
@testable import WhatCable

/// The sidebar window's content must fit inside it at every size the window
/// allows. The split view never squeezes the sidebar below where it stands
/// (it opens at its ideal width, and the user can drag it to its maximum),
/// so content narrower than sidebar plus detail minimum was laid out wider
/// than the window and centred, cutting off both edges (seen at 760 pt: the
/// content was 826 pt wide and started at -33 pt).
final class MainWindowFitTests: XCTestCase {

    private func splitView(in view: NSView) -> NSSplitView? {
        (view as? NSSplitView) ?? view.subviews.lazy.compactMap { self.splitView(in: $0) }.first
    }

    /// Builds the window as `AppDelegate.setUpWindowMode` does, shows it
    /// (transparent: size constraints only apply on screen), asks for
    /// `requestedWidth`, optionally drags the sidebar to `sidebarWidth`, and
    /// returns the split view's frame in content coordinates.
    @MainActor
    private func layOut(requestedWidth: CGFloat, sidebarWidth: CGFloat?) -> (content: NSRect, split: NSRect) {
        let host = NSHostingController(
            rootView: ScaledHost {
                MainWindowView()
                    .environmentObject(RefreshSignal.shared)
                    .environment(\.isWindowSurface, true)
            }
        )
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.setContentSize(MainWindowView.defaultContentSize)
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        // A user drag is clamped to the window's minimum; setContentSize is not.
        let allowed = max(requestedWidth, window.contentMinSize.width)
        window.setContentSize(NSSize(width: allowed, height: MainWindowView.defaultContentSize.height))
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let content = window.contentView!
        guard let split = splitView(in: content) else {
            XCTFail("no split view in the sidebar window")
            return (content.bounds, .zero)
        }
        if let sidebarWidth {
            split.setPosition(sidebarWidth, ofDividerAt: 0)
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        }
        return (content.bounds, split.convert(split.bounds, to: content))
    }

    @MainActor
    func testContentFitsAtTheNarrowestWidthWithAnySidebarWidth() {
        _ = NSApplication.shared
        withScratchAppSettingsDefaults {
            AppSettings.shared.useMenuBarMode = false
            // 0 asks for narrower than the minimum: the window must refuse.
            for requested: CGFloat in [0, MainWindowView.minWidth] {
                for sidebar in [nil, MainWindowView.sidebarMinWidth, MainWindowView.sidebarMaxWidth] {
                    let (content, split) = layOut(requestedWidth: requested, sidebarWidth: sidebar)
                    let name = "window \(Int(content.width)) pt, sidebar \(sidebar.map { "\(Int($0))" } ?? "as opened")"
                    XCTAssertGreaterThanOrEqual(split.minX, 0, "\(name): content starts at \(split.minX)")
                    XCTAssertLessThanOrEqual(split.maxX, content.width, "\(name): content is \(split.width) pt wide")
                }
            }
        }
    }
}

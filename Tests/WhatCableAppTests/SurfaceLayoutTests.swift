import CoreGraphics
import Foundation
import Testing
@testable import WhatCable

/// Pins the popover and window shapes of the main content. Before the
/// sidebar window, ContentView chose these from the "Run as" setting; it now
/// chooses them from the surface it is hosted in. These values are the ones
/// the setting-based code produced, so both surfaces behave exactly as before.
@Suite("Surface layout: popover vs window")
struct SurfaceLayoutTests {
    @Test("The popover keeps its caps, centring and popover-only controls")
    func popoverShape() {
        let layout = SurfaceLayout.make(isWindowSurface: false, maxPopoverHeight: 612)
        #expect(layout == SurfaceLayout(
            appliesWindowFloor: false,
            maxWidth: 760,
            minHeight: 200,
            maxHeight: 612,
            topAligned: false,
            showsPopoverControls: true,
            showsQuitInFooter: true
        ))
    }

    @Test("A window is uncapped, top-aligned, floored, with no popover controls")
    func windowShape() {
        let layout = SurfaceLayout.make(isWindowSurface: true, maxPopoverHeight: 612)
        #expect(layout == SurfaceLayout(
            appliesWindowFloor: true,
            maxWidth: .infinity,
            minHeight: nil,
            maxHeight: .infinity,
            topAligned: true,
            showsPopoverControls: false,
            showsQuitInFooter: false
        ))
    }

    @Test("Popover-vs-window choices in the main views read the surface, not the Run-as setting")
    func viewsDoNotBranchOnRunAsSetting() throws {
        // The setting says how the app RUNS; a window can now open in
        // menu-bar mode, so sizing keyed on the setting would give that window
        // the popover's caps. Settings may still read it for its own toggles.
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let content = try String(contentsOf: root.appendingPathComponent("Sources/WhatCable/Views/ContentView.swift"), encoding: .utf8)
        #expect(!content.isEmpty)
        #expect(!content.contains("useMenuBarMode"),
                "ContentView must branch on \\.isWindowSurface, not settings.useMenuBarMode")
        let settings = try String(contentsOf: root.appendingPathComponent("Sources/WhatCable/Views/SettingsView.swift"), encoding: .utf8)
        #expect(!settings.contains("maxHeight: settings.useMenuBarMode"),
                "SettingsView's popover height cap must follow the surface")
        #expect(!settings.contains("alignment: settings.useMenuBarMode"),
                "SettingsView's alignment must follow the surface")
    }
}

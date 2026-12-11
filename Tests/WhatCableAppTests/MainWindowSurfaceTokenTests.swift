import Testing
@testable import WhatCable

@Suite("Main window polling token")
struct MainWindowSurfaceTokenTests {
    @Test("The window reports under its own token, not the popover's")
    func windowTokenIsNotThePopovers() {
        // The popover reports as "main" through WatcherHub.setUIVisible. If
        // the window shared it, closing the popover in menu-bar mode would
        // idle the hub while the window is still on screen.
        #expect(AppDelegate.mainWindowSurface != "main")
        #expect(!AppDelegate.mainWindowSurface.isEmpty)
    }
}

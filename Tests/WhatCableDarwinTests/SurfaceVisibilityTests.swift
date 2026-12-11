import Testing
@testable import WhatCableDarwinBackend

/// The hub polls fast while any UI surface is on screen. In menu-bar mode the
/// sidebar window can now be open alongside the popover, so each reports its
/// own token ("main" for the popover, "main-window" for the window).
@Suite("WatcherHub surface visibility")
struct SurfaceVisibilityTests {
    @Test("Closing the popover keeps the hub live while the window is open")
    func popoverCloseWithWindowOpen() {
        var v = SurfaceVisibility()
        #expect(v.set(true, surface: "main") == true)          // idle -> live
        #expect(v.set(true, surface: "main-window") == false)  // still live
        #expect(v.set(false, surface: "main") == false)        // window keeps it live
        #expect(v.isVisible)
        #expect(v.set(false, surface: "main-window") == true)  // last one: idle
        #expect(!v.isVisible)
    }

    @Test("Closing the window keeps the hub live while the popover is open")
    func windowCloseWithPopoverOpen() {
        var v = SurfaceVisibility()
        _ = v.set(true, surface: "main-window")
        _ = v.set(true, surface: "main")
        #expect(v.set(false, surface: "main-window") == false)
        #expect(v.isVisible)
        #expect(v.set(false, surface: "main") == true)
        #expect(!v.isVisible)
    }

    @Test("Repeating a state is not a change")
    func repeatIsNoChange() {
        var v = SurfaceVisibility()
        #expect(v.set(false, surface: "main") == false)
        #expect(v.set(true, surface: "main") == true)
        #expect(v.set(true, surface: "main") == false)
    }
}

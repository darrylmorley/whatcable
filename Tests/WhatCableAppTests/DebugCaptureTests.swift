#if DEBUG
import Testing
import AppKit
@testable import WhatCable

/// The capture size argument: "WIDTHxHEIGHT" in points, nothing else.
@Suite("Debug capture arguments")
struct DebugCaptureTests {
    @Test("A width x height argument parses")
    func parses() {
        #expect(DebugCapture.size(from: "980x860") == NSSize(width: 980, height: 860))
        #expect(DebugCapture.size(from: "980X860") == NSSize(width: 980, height: 860))
    }

    @Test("Malformed or non-positive sizes are refused")
    func refuses() {
        for bad in ["", "980", "980x", "x860", "0x860", "980x-1", "axb", "980x860x1", "infxinf", "980xnan", "x"] {
            #expect(DebugCapture.size(from: bad) == nil, "\(bad)")
        }
    }

    /// No capture argument, no capture launch: the hooks stay inert.
    @Test("A launch without capture arguments is not a capture launch")
    func inactiveByDefault() {
        #expect(!DebugCapture.isActive(arguments: [:]))
        #expect(!DebugCapture.isActive(arguments: ["useMenuBarMode": "NO"]))
        #expect(DebugCapture.isActive(arguments: ["WCCaptureAppearance": "dark"]))
        #expect(DebugCapture.isActive(arguments: ["WCCapturePopoverPreview": "YES"]))
        #expect(DebugCapture.isActive(arguments: ["WCCaptureWindowSize": "980x860"]))
        #expect(DebugCapture.isActive(arguments: ["WCCaptureScroll": "900"]))
    }

    /// The window lands at the visible area's top-left, clamped to it, so
    /// the title bar is never off screen.
    @Test("Placement is top-left and clamped to the visible area")
    func placement() {
        let visible = NSRect(x: -1512, y: 458, width: 1512, height: 950)
        #expect(DebugCapture.placement(frameSize: NSSize(width: 760, height: 792), requested: NSSize(width: 980, height: 888), visible: visible)
                == NSRect(x: -1512, y: 458 + 950 - 888, width: 980, height: 888))
        #expect(DebugCapture.placement(frameSize: NSSize(width: 760, height: 792), requested: nil, visible: visible)
                == NSRect(x: -1512, y: 458 + 950 - 792, width: 760, height: 792))
        #expect(DebugCapture.placement(frameSize: .zero, requested: NSSize(width: 5000, height: 5000), visible: visible)
                == visible)
    }
}
#endif

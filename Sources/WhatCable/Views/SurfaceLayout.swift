import CoreGraphics

/// How the main content sizes itself on each kind of surface. The menu-bar
/// popover and a resizable window need different caps (issues #159, #281,
/// #454, #600). Decided from the surface (`\.isWindowSurface`), not from the
/// "Run as" setting, because the sidebar window can open in menu-bar mode too.
/// Pure so the two shapes can be pinned by tests.
struct SurfaceLayout: Equatable {
    /// Apply `minimumFloor(height: 200)` (window only, issue #600).
    let appliesWindowFloor: Bool
    let maxWidth: CGFloat
    let minHeight: CGFloat?
    let maxHeight: CGFloat
    /// Pin content to the top (window) rather than centre it (popover).
    let topAligned: Bool
    /// Popover-only controls and options: the pin and detach buttons, the
    /// opt-in solid background (#562), and the "Open WhatCable" footer row.
    let showsPopoverControls: Bool
    /// Quit and the version sit in the content's footer (popover). The
    /// window shows them at the bottom of its sidebar instead.
    let showsQuitInFooter: Bool

    static func make(isWindowSurface: Bool, maxPopoverHeight: CGFloat) -> SurfaceLayout {
        if isWindowSurface {
            return SurfaceLayout(appliesWindowFloor: true, maxWidth: .infinity, minHeight: nil,
                                 maxHeight: .infinity, topAligned: true, showsPopoverControls: false,
                                 showsQuitInFooter: false)
        }
        return SurfaceLayout(appliesWindowFloor: false, maxWidth: 760, minHeight: 200,
                             maxHeight: maxPopoverHeight, topAligned: false, showsPopoverControls: true,
                             showsQuitInFooter: true)
    }
}

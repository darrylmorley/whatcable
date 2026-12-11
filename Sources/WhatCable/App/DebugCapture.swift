#if DEBUG
import AppKit
import SwiftUI
import WhatCableAppKit
import WhatCableDarwinBackend

/// Debug-only screenshot support, so UI captures run on the Mac's built-in
/// display without touching the system appearance, the saved window frame,
/// the keyboard focus or the real popover. Not compiled into release builds.
///
/// Needs a debug build inside an app bundle, because a menu bar app does
/// not run properly as a bare binary, so never run
/// `.build/debug/WhatCable` directly.
/// Release builds, `scripts/smoke-test.sh`'s included, compile all of this
/// out. Launch the bundle with `open -g`: a plain `open` lets Launch
/// Services bring a window-mode app forward before any of this runs.
///
/// Launch arguments (read from the launch arguments only, never from or to
/// the saved preferences):
/// - `-WCCaptureAppearance light|dark`: this app's appearance only.
/// - `-WCCaptureWindowSize 980x860`: the main window's content size, placed
///   on the built-in display. Its frame autosave is switched off first, so
///   the user's saved frame is left as it was.
/// - `-WCCapturePopoverPreview YES`: the popover's content in a borderless
///   window on the built-in display, over the popover material. It shows
///   layout, spacing and icons; it is not the real NSPopover (no arrow, no
///   system corner), so its background and contrast prove nothing about it.
/// - `-WCCaptureScroll 900`: scroll the main window's content down by this
///   many points after launch, so sections below the fold can be captured.
///
/// With any of these set: launch-time activation is skipped (`activateApp`
/// returns early; a later user action such as an update alert may still
/// activate); the main window never claims or writes its saved frame; the
/// first-run welcome window is not shown; and capture windows open on the
/// built-in display, or not at all when there is none. Capture windows are
/// ordered front but never made key, so they draw in the inactive state
/// (grey traffic lights, grey sidebar selection and icons).
@MainActor
enum DebugCapture {
    private static var previewWindow: NSWindow?

    /// The launch arguments alone: a stale value saved with `defaults write`
    /// must not turn every later launch into a capture launch.
    private static var arguments: [String: Any] {
        UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
    }

    static var appearanceArgument: String? { arguments["WCCaptureAppearance"] as? String }
    static var windowSizeArgument: String? { arguments["WCCaptureWindowSize"] as? String }
    static var scrollArgument: Double? { (arguments["WCCaptureScroll"] as? String).flatMap(Double.init) }
    static var wantsPopoverPreview: Bool {
        (arguments["WCCapturePopoverPreview"] as? String).map { ["yes", "true", "1"].contains($0.lowercased()) } ?? false
    }

    /// True when launched for a capture.
    static var isActive: Bool { isActive(arguments: arguments) }

    nonisolated static func isActive(arguments: [String: Any]) -> Bool {
        ["WCCaptureAppearance", "WCCaptureWindowSize", "WCCapturePopoverPreview", "WCCaptureScroll"].contains { arguments[$0] != nil }
    }

    /// "980x860" as a size; nil when malformed, non-finite or not positive.
    nonisolated static func size(from argument: String) -> NSSize? {
        let parts = argument.lowercased().split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let w = Double(parts[0]), let h = Double(parts[1]),
              w.isFinite, h.isFinite, w > 0, h > 0 else { return nil }
        return NSSize(width: w, height: h)
    }

    /// Where a capture window goes: the requested size (or its own),
    /// clamped to the screen's visible area, at the area's top-left. The
    /// title bar always stays on screen.
    nonisolated static func placement(frameSize: NSSize, requested: NSSize?, visible: NSRect) -> NSRect {
        let size = requested ?? frameSize
        let w = min(size.width, visible.width)
        let h = min(size.height, visible.height)
        return NSRect(x: visible.minX, y: visible.maxY - h, width: w, height: h)
    }

    /// The Mac's own screen, if one is connected.
    static var builtInScreen: NSScreen? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
        }
    }

    /// Called once at launch: sets the app's own appearance and opens the
    /// popover preview if asked for.
    static func install() {
        guard isActive else { return }
        switch appearanceArgument?.lowercased() {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }
        if wantsPopoverPreview { showPopoverPreview() }
    }

    /// Called before the main window is first shown, in a capture launch.
    /// Returns false when the window must not be shown at all (no built-in
    /// display). The caller has not claimed the frame autosave name; this
    /// clears it anyway, so nothing can write the saved frame.
    static func prepare(_ window: NSWindow) -> Bool {
        window.setFrameAutosaveName("")
        guard let screen = builtInScreen else { return false }
        let requested = windowSizeArgument.flatMap(size(from:))
        let content = requested.map { window.frameRect(forContentRect: NSRect(origin: .zero, size: $0)).size }
        window.setFrame(placement(frameSize: window.frame.size, requested: content, visible: screen.visibleFrame), display: false)
        if let offset = scrollArgument, offset.isFinite, offset > 0 {
            // After the first layout and the first readings have arrived.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak window] in
                guard let root = window?.contentView else { return }
                scroll(deepestScrollView(in: root), by: offset)
            }
        }
        return true
    }

    /// The scroll view with the tallest document: the port list, not a
    /// sidebar or a text field.
    private static func deepestScrollView(in view: NSView) -> NSScrollView? {
        var best: NSScrollView?
        func walk(_ v: NSView) {
            if let sv = v as? NSScrollView,
               (sv.documentView?.frame.height ?? 0) > (best?.documentView?.frame.height ?? 0) {
                best = sv
            }
            v.subviews.forEach(walk)
        }
        walk(view)
        return best
    }

    private static func scroll(_ scrollView: NSScrollView?, by offset: Double) {
        guard let scrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maxY = max(0, document.frame.height - clip.bounds.height)
        let y = min(offset, maxY)
        clip.scroll(to: NSPoint(x: 0, y: document.isFlipped ? y : maxY - y))
        scrollView.reflectScrolledClipView(clip)
    }

    private static func showPopoverPreview() {
        guard let screen = builtInScreen else { return }
        let host = NSHostingController(
            rootView: ScaledHost {
                ContentView().environmentObject(AppDelegate.refreshSignal)
            }
        )
        host.sizingOptions = [.preferredContentSize]
        let material = NSVisualEffectView()
        material.material = .popover
        material.state = .active
        material.blendingMode = .behindWindow
        material.wantsLayer = true
        material.layer?.cornerRadius = 12
        material.layer?.masksToBounds = true
        let window = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.contentView = material
        host.view.translatesAutoresizingMaskIntoConstraints = false
        material.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: material.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: material.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: material.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: material.bottomAnchor),
        ])
        let visible = screen.visibleFrame
        let fitting = host.view.fittingSize
        let height = min(max(fitting.height, 200), visible.height)
        window.setFrame(NSRect(x: visible.minX + 20, y: visible.maxY - height, width: max(fitting.width, 560), height: height), display: true)
        window.orderFrontRegardless()
        previewWindow = window
        // Live readings, as when the real popover is on screen.
        WatcherHub.shared.setUIVisible(true)
    }
}
#endif

import XCTest
import AppKit
import SwiftUI
import WhatCableAppKit
import WhatCablePlugins
@testable import WhatCable

/// Window-mode sizing for the Pro screens and Settings (public issue #600).
///
/// Two failures this guards:
/// - Cropping: the window could be dragged shorter than the screen's own
///   minimum, hiding Back/Done and the title. In place, `ContentView`'s outer
///   `minHeight: 200` overrode every screen's larger minimum. Detached, an
///   explicit `NSWindow.minSize` set the floor 32pt (the title bar) below the
///   screen's declared one.
/// - Floating header: a screen shorter than a tall window was centred in it,
///   so its header sat mid-window. Detached Negotiation and Display could not
///   be made taller at all (`contentMaxSize` pinned to their fitting height).
///
/// The windows are shown (transparent) because `NSHostingController` only
/// applies its size constraints to a window that is on screen: measured, an
/// off-screen window reports `contentMinSize` 0x0 whatever the content says.
final class ProScreenWindowSizingTests: XCTestCase {

    /// Each screen's own declared SwiftUI minimum height, from its `.frame`.
    private struct Case {
        let id: String
        let minHeight: CGFloat
        let make: () -> AnyView
    }

    private let proScreens: [Case] = [
        Case(id: "pro.power-monitor", minHeight: 420) { AnyView(PowerMonitorWindow()) },
        Case(id: "pro.negotiation", minHeight: 440) { AnyView(NegotiationWindow()) },
        Case(id: "pro.display", minHeight: 440) { AnyView(DisplayWindow()) },
        Case(id: "pro.saved-cables", minHeight: 420) { AnyView(SavedCablesScreen()) },
        Case(id: "pro.network", minHeight: 440) { AnyView(NetworkWindow()) },
    ]

    /// Pro Overview declares no minimum height, so it takes each window's
    /// general floor: 200 in place (the main window's), 520 x 420 detached.
    private let overview = Case(id: "pro.overview", minHeight: 200) { AnyView(ProOverviewScreen()) }
    private let detachedFloor: CGFloat = 420

    /// Tall enough to leave a visible gap above a centred screen, short
    /// enough that a 13-inch display's visible frame does not clamp it.
    private let tallHeight: CGFloat = 900

    /// The header must start within this many points of the top edge. Fixed
    /// layouts measure 10-15pt (header padding); the bug measured 200pt+.
    private let headerTopTolerance: CGFloat = 40

    // MARK: - In place (window mode)

    @MainActor
    func testInPlaceProScreensKeepTheirFloorAndPinTheHeader() {
        _ = NSApplication.shared
        withScratchAppSettingsDefaults {
            AppSettings.shared.useMenuBarMode = false
            for screen in proScreens + [overview] {
                registerIfMissing(screen)
                RefreshSignal.shared.activeProScreen = ProScreenRoute(id: screen.id)
                defer { RefreshSignal.shared.activeProScreen = nil }
                assertSizing(of: makeMainWindow(), name: "in place \(screen.id)", minHeight: screen.minHeight)
            }
        }
    }

    @MainActor
    func testInPlaceSettingsKeepsItsFloorAndPinsTheHeader() {
        _ = NSApplication.shared
        withScratchAppSettingsDefaults {
            AppSettings.shared.useMenuBarMode = false
            RefreshSignal.shared.showSettings = true
            defer { RefreshSignal.shared.showSettings = false }
            // SettingsView declares minHeight 320.
            assertSizing(of: makeMainWindow(), name: "in place Settings", minHeight: 320)
        }
    }

    // MARK: - Sidebar window

    /// The real window root (sidebar plus ContentView): the screens keep
    /// their own height floor and top-pinned header, and the window cannot be
    /// narrower than the widest sidebar plus detail minimum.
    @MainActor
    func testSidebarWindowKeepsWidthFloorAndScreenHeightFloors() {
        _ = NSApplication.shared
        withScratchAppSettingsDefaults {
            AppSettings.shared.useMenuBarMode = false
            for screen in proScreens + [overview] {
                registerIfMissing(screen)
                RefreshSignal.shared.activeProScreen = ProScreenRoute(id: screen.id)
                defer { RefreshSignal.shared.activeProScreen = nil }
                let window = makeSidebarWindow()
                // No header-position scan: its corner sample lands on the
                // sidebar, not the detail. The in-place tests above cover the
                // pinned header on the same ContentView.
                assertSizing(of: window, name: "sidebar window \(screen.id)", minHeight: screen.minHeight, scansHeader: false)
                XCTAssertGreaterThanOrEqual(
                    window.contentMinSize.width, MainWindowView.minWidth,
                    "sidebar window \(screen.id): can shrink to \(window.contentMinSize.width)pt wide"
                )
            }
        }
    }

    /// The sidebar column honours MainWindowView's 190 minimum (AppKit's
    /// default is 140) and opens at least that wide. A modifier placed after
    /// `.navigationSplitViewColumnWidth` (`.toolbar(removing:)`) once reset
    /// it to the default, so the sidebar opened at 144pt.
    @MainActor
    func testSidebarColumnKeepsItsWidth() {
        _ = NSApplication.shared
        withScratchAppSettingsDefaults {
            let window = makeSidebarWindow()
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.orderFrontRegardless()
            defer { window.close() }
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            func splitView(in view: NSView) -> NSSplitView? {
                (view as? NSSplitView) ?? view.subviews.lazy.compactMap(splitView(in:)).first
            }
            guard let split = splitView(in: window.contentView!),
                  let item = (split.delegate as? NSSplitViewController)?.splitViewItems.first else {
                return XCTFail("no split view in the sidebar window")
            }
            XCTAssertEqual(item.minimumThickness, MainWindowView.sidebarMinWidth, "sidebar minimum")
            guard let sidebarView = split.arrangedSubviews.first else {
                return XCTFail("split view has no columns yet")
            }
            XCTAssertGreaterThanOrEqual(sidebarView.frame.width, MainWindowView.sidebarMinWidth, "sidebar opening width")
        }
    }

    /// The sidebar opens wide enough for every English tool name on one line
    /// at text size 1.0, with a PRO badge beside it (a free user's sidebar).
    /// A name cut off at the default size is a fault. This guards the
    /// constant's arithmetic only: the badge and row-chrome figures were
    /// measured on screen, and the names mirror `registerSidebarTools` in
    /// Sources/WhatCablePlugins/Core/Bootstrap.swift, so a new or renamed
    /// tool belongs here too.
    func testSidebarIdealWidthFitsEveryToolName() {
        let font = NSFont.systemFont(ofSize: WXType.body.size)
        let names = ["Power Monitor", "Negotiation Diagnostics", "Display Diagnostics", "Saved Cables"]
        let longest = names.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max()!
        XCTAssertGreaterThan(longest, 140, "fixture guard: Negotiation Diagnostics measures about 145 pt")
        let badge: CGFloat = 42     // ProBadge plus the HStack spacing and spacer
        let rowChrome: CGFloat = 71 // icon, list insets and padding, measured on screen
        let room: CGFloat = 8
        XCTAssertGreaterThanOrEqual(MainWindowView.sidebarIdealWidth, (longest + badge + rowChrome + room).rounded(.up))
        XCTAssertGreaterThanOrEqual(MainWindowView.sidebarMaxWidth, MainWindowView.sidebarIdealWidth)
    }

    /// A content size saved by the old, narrower window is widened on open;
    /// a wide enough one is kept, and height is never touched.
    func testRestoredNarrowFrameIsWidened() {
        XCTAssertEqual(MainWindowView.minWidth, 881)
        XCTAssertEqual(MainWindowView.widenedToMinimum(NSSize(width: 760, height: 500)), NSSize(width: 881, height: 500))
        XCTAssertEqual(MainWindowView.widenedToMinimum(NSSize(width: 1000, height: 300)), NSSize(width: 1000, height: 300))
        XCTAssertGreaterThanOrEqual(MainWindowView.defaultContentSize.width, MainWindowView.minWidth)
    }

    /// A widened frame keeps its right edge on its display.
    func testWidenedFrameStaysOnScreen() {
        let visible = NSRect(x: 0, y: 0, width: 1440, height: 900)
        // Inside: unchanged.
        let inside = NSRect(x: 100, y: 100, width: 751, height: 600)
        XCTAssertEqual(MainWindowView.keptOnScreen(inside, in: visible), inside)
        // Right edge exactly at the display edge: unchanged.
        let flush = NSRect(x: 689, y: 100, width: 751, height: 600)
        XCTAssertEqual(MainWindowView.keptOnScreen(flush, in: visible), flush)
        // Overhangs by 51: shifted left by 51.
        let over = NSRect(x: 740, y: 100, width: 751, height: 600)
        XCTAssertEqual(MainWindowView.keptOnScreen(over, in: visible), NSRect(x: 689, y: 100, width: 751, height: 600))
        // Wider than the display: pinned to its left edge.
        let wide = NSRect(x: 50, y: 100, width: 1600, height: 600)
        XCTAssertEqual(MainWindowView.keptOnScreen(wide, in: visible).origin.x, 0)
        // A second display to the right (origin 1440): shifts within it.
        let right = NSRect(x: 1440, y: 0, width: 1440, height: 900)
        let overRight = NSRect(x: 2700, y: 100, width: 751, height: 600)
        XCTAssertEqual(MainWindowView.keptOnScreen(overRight, in: right), NSRect(x: 2129, y: 100, width: 751, height: 600))
    }

    /// The display a restored frame belongs to is the one it mostly covers,
    /// not the first it touches (the primary is listed first).
    func testDisplayChoiceUsesLargestOverlap() {
        let primary = NSRect(x: 0, y: 0, width: 1440, height: 900)
        let secondary = NSRect(x: 1440, y: 0, width: 1920, height: 1080)
        // 100pt on the primary, 600pt on the secondary.
        let straddling = NSRect(x: 1340, y: 100, width: 700, height: 600)
        XCTAssertEqual(MainWindowView.displayIndex(for: straddling, among: [primary, secondary]), 1)
        XCTAssertEqual(MainWindowView.displayIndex(for: NSRect(x: 10, y: 10, width: 700, height: 600), among: [primary, secondary]), 0)
        XCTAssertNil(MainWindowView.displayIndex(for: NSRect(x: 5000, y: 5000, width: 700, height: 600), among: [primary, secondary]))
    }

    // MARK: - Detached ("open in a separate window")

    @MainActor
    func testDetachedProScreensKeepTheirFloorGrowAndPinTheHeader() {
        _ = NSApplication.shared
        withScratchAppSettingsDefaults {
            for screen in proScreens + [overview] {
                let window = DetachedProWindowManager.makeWindow(for: screen.make(), title: screen.id)
                assertSizing(of: window, name: "detached \(screen.id)", minHeight: max(screen.minHeight, detachedFloor))
            }
        }
    }

    /// The detached floor grows with the Settings font slider, read when the
    /// window opens, so large text can't be squeezed into a 520 x 420 window.
    @MainActor
    func testDetachedFloorScalesWithFontSize() {
        _ = NSApplication.shared
        withScratchAppSettingsDefaults {
            AppSettings.shared.fontSize = 1.4
            defer { AppSettings.shared.fontSize = 1.0 }
            for screen in proScreens + [overview] {
                let window = DetachedProWindowManager.makeWindow(for: screen.make(), title: screen.id)
                window.isReleasedWhenClosed = false
                window.alphaValue = 0
                window.orderFrontRegardless()
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                XCTAssertGreaterThanOrEqual(window.contentMinSize.width, 520 * 1.4, "detached \(screen.id): min width at 1.4x")
                XCTAssertGreaterThanOrEqual(window.contentMinSize.height, 420 * 1.4, "detached \(screen.id): min height at 1.4x")
                window.close()
            }
        }
    }

    // MARK: - Helpers

    /// Same host as `AppDelegate.setUpWindowMode`.
    @MainActor
    private func makeMainWindow() -> NSWindow {
        let host = NSHostingController(
            rootView: ScaledHost {
                // The window's root sets this (AppDelegate.setUpWindowMode,
                // MainWindowView); the layout keys on it, not "Run as".
                ContentView()
                    .environmentObject(RefreshSignal.shared)
                    .environment(\.isWindowSurface, true)
            }
        )
        let window = NSWindow(contentViewController: host)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(NSSize(width: 760, height: 540))
        return window
    }

    /// Same root as `AppDelegate.setUpWindowMode` builds for the window.
    @MainActor
    private func makeSidebarWindow() -> NSWindow {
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
        window.setContentSize(NSSize(width: 980, height: 540))
        return window
    }

    /// The tests build `ContentView` directly, so the plugin bootstrap has not
    /// run. Register the same builders `bootstrapPlugins` does, once.
    @MainActor
    private func registerIfMissing(_ screen: Case) {
        guard PluginRegistry.shared.proScreen(id: screen.id, portCard: nil) == nil else { return }
        PluginRegistry.shared.register(proScreen: screen.id) { _ in screen.make() }
    }

    @MainActor
    private func assertSizing(of window: NSWindow, name: String, minHeight: CGFloat,
                              scansHeader: Bool = true,
                              file: StaticString = #filePath, line: UInt = #line) {
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.orderFrontRegardless()
        defer { window.close() }
        // Let the hosting controller push its constraints to the window.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertGreaterThanOrEqual(
            window.contentMinSize.height, minHeight,
            "\(name): window can shrink to \(window.contentMinSize.height)pt, below the screen's own \(minHeight)pt minimum",
            file: file, line: line
        )
        XCTAssertGreaterThan(
            window.contentMaxSize.height, tallHeight,
            "\(name): window cannot grow past \(window.contentMaxSize.height)pt",
            file: file, line: line
        )

        guard scansHeader else { return }
        window.setContentSize(NSSize(width: 760, height: tallHeight))
        window.layoutIfNeeded()
        guard let view = window.contentView else {
            return XCTFail("\(name): window has no content view", file: file, line: line)
        }
        let top = firstContentRowFromTop(of: view) / window.backingScaleFactor
        // Row 0 would mean the corner sample landed on content, so the scan
        // proved nothing about where the header is.
        XCTAssertGreaterThan(top, 0, "\(name): background sample hit content", file: file, line: line)
        XCTAssertLessThan(
            top, headerTopTolerance,
            "\(name): header starts \(top)pt below the top edge of a \(tallHeight)pt window",
            file: file, line: line
        )
    }

    /// Renders the view and returns the first pixel row, counted from the
    /// top, that has anything other than the background colour (sampled at
    /// the top-left corner, which the header's padding leaves empty).
    @MainActor
    private func firstContentRowFromTop(of view: NSView) -> CGFloat {
        view.layoutSubtreeIfNeeded()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return .infinity }
        view.cacheDisplay(in: view.bounds, to: rep)
        let background = rep.colorAt(x: 2, y: 2)
        for y in 0..<rep.pixelsHigh {
            for x in stride(from: 0, to: rep.pixelsWide, by: 2) where rep.colorAt(x: x, y: y) != background {
                return CGFloat(y)
            }
        }
        return CGFloat(rep.pixelsHigh)
    }
}

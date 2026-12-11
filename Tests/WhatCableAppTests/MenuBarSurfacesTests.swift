import XCTest
import AppKit
@testable import WhatCable

/// The popover and the sidebar window share one navigation state in
/// menu-bar mode. Review of PR #823 found Settings in the window vanished
/// when the popover closed, and "Settings…" popped the popover over an open
/// window.
final class MenuBarSurfacesTests: XCTestCase {
    func testRequestShowsInTheWindowOnlyWhenItIsOpenAndThePopoverIsClosed() {
        XCTAssertTrue(MenuBarSurfaces.showsInWindow(popoverShown: false, windowShowing: true))
        XCTAssertFalse(MenuBarSurfaces.showsInWindow(popoverShown: true, windowShowing: true))
        XCTAssertFalse(MenuBarSurfaces.showsInWindow(popoverShown: false, windowShowing: false))
        XCTAssertFalse(MenuBarSurfaces.showsInWindow(popoverShown: true, windowShowing: false))
    }

    func testPopoverCloseKeepsSettingsWhileTheWindowIsShowing() {
        XCTAssertFalse(MenuBarSurfaces.popoverCloseResetsNavigation(windowShowing: true))
        XCTAssertTrue(MenuBarSurfaces.popoverCloseResetsNavigation(windowShowing: false))
    }

    func testWindowCloseResetsSettingsUnlessThePopoverIsShowingThem() {
        XCTAssertTrue(MenuBarSurfaces.windowCloseResetsNavigation(popoverShown: false))
        XCTAssertFalse(MenuBarSurfaces.windowCloseResetsNavigation(popoverShown: true))
    }
}

/// Only the status item's popover opening collapses the Details rows.
final class StatusPopoverMatchTests: XCTestCase {
    @MainActor
    func testOnlyTheStatusPopoverMatches() {
        let status = NSPopover()
        let other = NSPopover()
        XCTAssertTrue(MenuBarSurfaces.isStatusPopover(status, statusPopover: status))
        XCTAssertFalse(MenuBarSurfaces.isStatusPopover(other, statusPopover: status))
        XCTAssertFalse(MenuBarSurfaces.isStatusPopover(nil, statusPopover: status))
        XCTAssertFalse(MenuBarSurfaces.isStatusPopover(other, statusPopover: nil))
    }
}

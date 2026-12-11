import AppKit
import SwiftUI
import Testing
@testable import WhatCable

/// The popover reports whole-point sizes, so its window can't flip between
/// two roundings of a half point on each refresh.
@Suite("Popover whole-point size")
struct WholePointSizeTests {

    @Test("Fractional sides round up; whole sides are unchanged")
    func roundsUp() {
        #expect(WholePointSize.roundedUp(NSSize(width: 560, height: 586.5)) == NSSize(width: 560, height: 587))
        #expect(WholePointSize.roundedUp(NSSize(width: 559.2, height: 586.01)) == NSSize(width: 560, height: 587))
        #expect(WholePointSize.roundedUp(NSSize(width: 560, height: 612)) == NSSize(width: 560, height: 612))
    }

    @MainActor
    @Test("The hosting controller reports its preferred size in whole points")
    func controllerReportsWholePoints() {
        let host = WholePointHostingController(rootView: EmptyView())
        host.preferredContentSize = NSSize(width: 560, height: 586.5)
        #expect(host.preferredContentSize == NSSize(width: 560, height: 587))
        // NSPopover reads it through Objective-C, so check that path too.
        #expect((host.value(forKey: "preferredContentSize") as? NSSize) == NSSize(width: 560, height: 587))
    }
}

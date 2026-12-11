import XCTest
@testable import WhatCable

/// The popover's "Open WhatCable" row reaches the app's delegate through
/// `AppDelegate.shared`. It once used `NSApp.delegate as? AppDelegate`, which
/// is always nil under `@NSApplicationDelegateAdaptor` (`NSApp.delegate` is
/// SwiftUI's own object), so the row did nothing when clicked.
final class OpenMainWindowRowTests: XCTestCase {
    @MainActor
    func testTheOpenRowFindsTheDelegateSwiftUICreated() {
        let delegate = AppDelegate()
        XCTAssertTrue(AppDelegate.shared === delegate,
                      "AppDelegate.shared must be the instance SwiftUI created, or \"Open WhatCable\" does nothing")
    }
}

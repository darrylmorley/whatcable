import AppKit
import SwiftUI

/// The popover's hosting controller. It reports its SwiftUI content's
/// preferred size rounded up to whole points.
///
/// SwiftUI's ideal height is often fractional (586.5 measured on a
/// one-port popover). NSPopover sizes its window from it and rounds the
/// half point differently on successive layout passes, so with a ~1 Hz
/// refresh (the menu-bar watts) the open popover's window flipped between
/// 612 and 613 pt and its bottom edge bobbed. A whole-point size rounds the
/// same way every time. Positioning is untouched.
final class WholePointHostingController<Content: View>: NSHostingController<Content> {
    override var preferredContentSize: NSSize {
        get { WholePointSize.roundedUp(super.preferredContentSize) }
        set { super.preferredContentSize = newValue }
    }
}

enum WholePointSize {
    /// The size with each side rounded up to a whole point.
    static func roundedUp(_ size: NSSize) -> NSSize {
        NSSize(width: size.width.rounded(.up), height: size.height.rounded(.up))
    }
}

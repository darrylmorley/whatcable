import AppKit

/// Menu-bar mode can show two surfaces at once: the popover and the sidebar
/// window opened from its "Open WhatCable" row. Both are driven by the one
/// `RefreshSignal`, so these rules decide which surface a request shows on,
/// and when the popover may reset the navigation state they share.
enum MenuBarSurfaces {
    /// A navigation request (Settings, a Pro screen, a notification click)
    /// shows in the sidebar window when it is open and the popover is
    /// closed; otherwise the popover opens. The route was chosen in the
    /// window, so popping the popover over it would show the same screen
    /// twice.
    static func showsInWindow(popoverShown: Bool, windowShowing: Bool) -> Bool {
        !popoverShown && windowShowing
    }

    /// Closing the popover resets Settings and the test-kit consent screen,
    /// so it reopens on the port list. Not while the sidebar window is
    /// showing: the same flags drive it, and resetting them would close
    /// Settings in the window mid-edit.
    static func popoverCloseResetsNavigation(windowShowing: Bool) -> Bool {
        !windowShowing
    }

    /// Closing the sidebar window resets the same flags, unless the popover
    /// is showing them: otherwise Settings set in the window would be waiting
    /// in the popover the next time it opened.
    static func windowCloseResetsNavigation(popoverShown: Bool) -> Bool {
        !popoverShown
    }

    /// Whether an `NSPopover.willShowNotification` is the status item's
    /// popover opening. Only that resets the port cards' Details rows: any
    /// other popover in the app (a Pro screen's, a plugin button's) left
    /// them alone.
    @MainActor
    static func isStatusPopover(_ object: Any?, statusPopover: NSPopover?) -> Bool {
        guard let statusPopover, let opening = object as? NSPopover else { return false }
        return opening === statusPopover
    }
}

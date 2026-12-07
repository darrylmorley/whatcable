import Foundation

/// What may be holding a wired Ethernet adapter back. Codes only: the wording
/// belongs to the screen, and stays hedged (the network side is a cable, a
/// switch or a router the app cannot see).
public enum NetworkBottleneck: Equatable, Sendable {
    /// The adapter's USB link is no faster than its Ethernet link, so traffic
    /// is capped by USB: a USB 2 link (often a USB 2 cable) under a gigabit
    /// adapter, or a 5 Gb/s USB link under 5 Gb/s Ethernet. Equal counts,
    /// because a USB link's rate is before encoding: USB 5 Gb/s uses 8b/10b
    /// and carries at most 4 Gb/s, USB 10 Gb/s 128b/132b, and both lose more
    /// to protocol overhead.
    case usbLinkLimits(usbBitsPerSecond: UInt64, ethernetBitsPerSecond: UInt64)
    /// The Ethernet link negotiated below the fastest speed the adapter
    /// offers. Often expected (a 1 Gb/s switch under a 2.5 Gb/s adapter), so
    /// the wording names the cable, the switch and the router as possible
    /// causes, never the cable alone.
    case belowAdapterMaximum(ethernetBitsPerSecond: UInt64, maximumBitsPerSecond: UInt64)

    /// A verdict only for a wired Ethernet adapter with a live link and a
    /// known speed. A slow USB link is reported first: it is the one a cable
    /// can cause on the Mac's side.
    public static func evaluate(_ adapter: NetworkAdapter) -> NetworkBottleneck? {
        guard adapter.kind == .ethernet, adapter.linkUp == true, let speed = adapter.speed?.bitsPerSecond else { return nil }
        if let usb = adapter.reading.usb?.linkBitsPerSecond, usb > 0, usb <= speed {
            return .usbLinkLimits(usbBitsPerSecond: usb, ethernetBitsPerSecond: speed)
        }
        if let maximum = adapter.supportedSpeeds.last, maximum > speed {
            return .belowAdapterMaximum(ethernetBitsPerSecond: speed, maximumBitsPerSecond: maximum)
        }
        return nil
    }
}

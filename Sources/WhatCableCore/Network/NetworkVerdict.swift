import Foundation

/// One line on a wired Ethernet connection: which part, if any, may be
/// holding it back. Codes only: the wording belongs to the screen and stays
/// hedged, because the network side (cable, switch, router) is out of sight.
public enum NetworkVerdict: Equatable, Sendable {
    /// No Ethernet link.
    case noLink
    /// Half duplex on a live link: unusual on any gigabit-era adapter, often
    /// a damaged network cable or a setting on the switch.
    case halfDuplex(ethernetBitsPerSecond: UInt64)
    /// The adapter's USB link is no faster than its Ethernet link, so USB
    /// caps it. Equal counts: a USB link's rate is before encoding (USB
    /// 5 Gb/s carries at most 4 Gb/s of data).
    case usbLinkLimits(usbBitsPerSecond: UInt64, ethernetBitsPerSecond: UInt64)
    /// Below the chip's top speed: the network cable, the switch or the
    /// router is the slower part.
    case belowTopSpeed(ethernetBitsPerSecond: UInt64, topBitsPerSecond: UInt64)
    /// At the chip's top speed.
    case atTopSpeed(bitsPerSecond: UInt64)

    /// The first that applies, in the order above. Only wired Ethernet gets
    /// one; nil when the link state or speed is unknown, or when the chip's
    /// top speed is unknown and nothing else applies.
    public static func evaluate(_ adapter: NetworkAdapter) -> NetworkVerdict? {
        guard adapter.kind == .ethernet, let up = adapter.linkUp else { return nil }
        guard up else { return .noLink }
        guard let speed = adapter.speed else { return nil }
        let ethernet = speed.bitsPerSecond
        if speed.duplex == .half { return .halfDuplex(ethernetBitsPerSecond: ethernet) }
        if let usb = adapter.reading.usb?.linkBitsPerSecond, usb > 0, usb <= ethernet {
            return .usbLinkLimits(usbBitsPerSecond: usb, ethernetBitsPerSecond: ethernet)
        }
        guard let top = EthernetChips.topSpeed(of: adapter.reading)?.bitsPerSecond else { return nil }
        return ethernet < top
            ? .belowTopSpeed(ethernetBitsPerSecond: ethernet, topBitsPerSecond: top)
            : .atTopSpeed(bitsPerSecond: top)
    }
}

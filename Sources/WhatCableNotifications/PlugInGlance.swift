import Foundation
import WhatCableCore

/// Pure decisions for the plug-in glance lines on a connect or reconnect
/// notification: which Mac port a batch belongs to, whether to hold it
/// until that port has settled, and the text to add. Takes already-settled
/// values (verdict string, optional `LinkSpeed`, port identity) as
/// parameters, the same way `singleDeviceBody` does, so this module never
/// learns how a `PortSummary` is built.
public enum PlugInGlance {
    /// The settled verdict for one port, ready to post.
    public struct PortVerdict: Equatable, Sendable {
        public let verdict: String
        /// The copy-time line, or nil when the port has no data link.
        public let copyTime: String?
        public init(verdict: String, copyTime: String?) {
            self.verdict = verdict
            self.copyTime = copyTime
        }
    }

    /// What the notification queue should do with a batch.
    public enum Lookup: Equatable, Sendable {
        /// Post as today: no lines, no delay.
        case none
        /// The port has not settled yet: wait this long, then look again.
        case wait(Duration)
        /// Settled: post now with these lines.
        case ready(PortVerdict)
    }

    /// A port is settled once this long has passed since the port plug-in:
    /// the same point the popover card stops showing its settling state.
    public static let settleWindow: TimeInterval = PortSummary.emarkerReadWindow

    /// A batch only counts as part of a port plug-in when the port's
    /// connection is at most this old when the batch is ready to post.
    /// Anything older means the devices appeared behind an already-connected
    /// dock or hub, which gets no lines. Wide enough to cover the device
    /// settle, the 5 s cable-label hold and the 2 s post spacing.
    public static let attachWindow: TimeInterval = 15

    /// The one Mac port every group sits on, or nil when the groups span
    /// two or more ports, none, or any group can't be mapped.
    public static func portForBatch(
        _ groups: [USBDeviceChangeGrouper.ChangeGroup],
        portOf: (UInt64) -> String?
    ) -> String? {
        var found: String?
        for group in groups {
            guard let port = portOf(group.rootID) else { return nil }
            if let found, found != port { return nil }
            found = port
        }
        return found
    }

    /// - Parameters:
    ///   - portKey: the batch's port (`portForBatch`), nil if none.
    ///   - connectionAge: seconds since that port's plug-in, nil if unknown.
    ///   - occupied: whether the port still has a connection now.
    ///   - verdict: the settled verdict, read only once the port has settled.
    public static func lookup(
        portKey: String?,
        connectionAge: TimeInterval?,
        occupied: Bool,
        verdict: () -> PortVerdict?
    ) -> Lookup {
        guard portKey != nil, let age = connectionAge, age >= 0, age <= attachWindow else { return .none }
        if age < settleWindow {
            return .wait(.milliseconds(Int64(((settleWindow - age) * 1000).rounded(.up))))
        }
        guard occupied, let settled = verdict() else { return .none }
        return .ready(settled)
    }

    public static func verdict(headline: String, linkSpeed: LinkSpeed?, locale: Locale = .current) -> PortVerdict {
        PortVerdict(verdict: headline, copyTime: linkSpeed.map { CopyTime.line($0.tier, locale: locale) })
    }

    /// The lines that go before today's body: verdict, then copy time.
    public static func bodyPrefix(_ v: PortVerdict?) -> [String] {
        guard let v else { return [] }
        return [v.verdict] + (v.copyTime.map { [$0] } ?? [])
    }

    public static func prefixed(body: String, with prefix: [String]) -> String {
        (prefix + [body]).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

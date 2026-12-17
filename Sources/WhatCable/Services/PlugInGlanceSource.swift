import AppKit
import Combine
import Foundation
import SwiftUI
import WhatCableAppKit
import WhatCableCore
import WhatCableNotifications
import WhatCableDarwinBackend

/// The app side of the plug-in glance. Joins live devices to Mac ports
/// and supplies settled verdicts; the decisions themselves are the pure
/// `PlugInGlance` functions.
@MainActor
enum PlugInGlanceSource {
    /// A port's identity for the glance: its canonical key, or its entry id.
    static func portIdentity(_ port: AppleHPMInterface) -> String {
        port.portKey ?? "id:\(port.id)"
    }

    /// The Mac port a device sits on, using the same attribution the port
    /// cards use (`matchingDevices`). Nil when no port claims it.
    static func portIdentity(ofDevice id: UInt64, ports: [AppleHPMInterface], devices: [USBDevice]) -> String? {
        let claiming = ports.filter { port in port.matchingDevices(from: devices).contains { $0.id == id } }
        guard claiming.count == 1, let port = claiming.first else { return nil }
        return portIdentity(port)
    }

    /// The notification sequencer's lookup for one batch's added groups.
    static func notificationLookup(_ groups: [USBDeviceChangeGrouper.ChangeGroup]) -> PlugInGlance.Lookup {
        let hub = WatcherHub.shared
        let ports = hub.portWatcher.ports
        let devices = hub.deviceWatcher.devices
        let key = PlugInGlance.portForBatch(groups) { portIdentity(ofDevice: $0, ports: ports, devices: devices) }
        let port = key.flatMap { k in ports.first { portIdentity($0) == k } }
        return PlugInGlance.lookup(
            portKey: key,
            connectionAge: port.flatMap { hub.portWatcher.connectionAge(for: $0.id) },
            occupied: port?.connectionActive == true
        ) {
            guard let port, let summary = WidgetDataWriter.shared.liveSummary(forPortID: port.id),
                  summary.status != .empty else { return nil }
            return PlugInGlance.verdict(headline: summary.headline, linkSpeed: summary.linkSpeed)
        }
    }
}


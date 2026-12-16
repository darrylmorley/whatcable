import Foundation
import WhatCableCore
import WhatCableDarwinBackend

/// Names the Mac port behind a device or charger event, the same way the
/// port cards do: a device belongs to the port whose `matchingDevices`
/// includes it, the name is the sidebar's short name, and the speed is the
/// port summary's link-speed badge. Built once per settle from the watchers'
/// current values.
@MainActor
struct DeviceEventPortLookup {
    private var byDeviceID: [UInt64: PortRef] = [:]
    private var byPortKey: [String: PortRef] = [:]

    init() {
        let hub = WatcherHub.shared
        let ports = hub.portWatcher.ports
        let devices = hub.deviceWatcher.devices
        let chargerAttached = (hub.powerWatcher.adapter?.watts ?? 0) > 0
        for port in ports {
            guard let key = port.portKey else { continue }
            let matched = port.matchingDevices(from: devices)
            let summary = PortSummary(
                port: port,
                sources: hub.powerWatcher.sources(for: port),
                identities: hub.pdWatcher.identities(for: port),
                devices: matched,
                thunderboltSwitches: hub.tbWatcher.switches,
                usb3Transports: hub.usb3Watcher.transports(for: port),
                trmTransports: hub.trmWatcher.transports.filter { $0.canonicallyMatches(port: port) },
                cioCapability: hub.trmWatcher.cioCapabilities.first { $0.canonicallyMatches(port: port) },
                accessoryIdentity: hub.uvdmWatcher.identities.first { $0.canonicallyMatches(port: port) },
                isConnectedOverride: !matched.isEmpty || chargerAttached ? true : nil
            )
            let ref = PortRef(
                name: MainWindowView.shortName(for: port, among: ports),
                key: key,
                speed: summary.linkSpeed?.badge
            )
            if byPortKey[key] == nil { byPortKey[key] = ref }
            for d in matched where byDeviceID[d.id] == nil { byDeviceID[d.id] = ref }
        }
    }

    func port(for device: USBDevice) -> PortRef? { byDeviceID[device.id] }
    func port(forKey key: String) -> PortRef? { byPortKey[key] }
}

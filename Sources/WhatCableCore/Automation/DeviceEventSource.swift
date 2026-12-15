import Foundation

/// Turns the sequencer's settles into device and charger events. It keeps
/// its own known devices and charger ports, separate from the sequencer's,
/// and diffs each settle against them, so a settle that runs twice for one
/// physical change emits nothing the second time. Lives in memory for the
/// app session.
public final class DeviceEventSource {
    public private(set) var knownDevices: [UInt64: RecordedDevice] = [:]
    public private(set) var knownChargers: [String: DeviceEvent] = [:]
    /// Charger connects held back because the charger had no agreed power
    /// level (no watts) yet, by port key, with the time each must go out by.
    /// The contract lands about 2 s after the charger first appears.
    public private(set) var pendingChargers: [String: Date] = [:]

    /// How long a charger connect waits for its watts before it goes out
    /// with null.
    public static let chargerWattsWait: TimeInterval = 3

    public init() {}

    /// The earliest time a held charger connect must go out, if any is held.
    public var nextChargerDeadline: Date? { pendingChargers.values.min() }

    /// Seeds the record from the launch baseline. Emits nothing.
    public func prime(
        devices: [USBDevice], chargerSources: [PowerSource],
        portFor: (USBDevice) -> PortRef?, portForKey: (String) -> PortRef?, now: Date
    ) {
        knownDevices = DeviceEventDiff.record(devices, portFor: portFor, now: now)
        knownChargers = DeviceEventDiff.recordChargers(chargerSources, portForKey: portForKey, now: now)
        pendingChargers = [:]
    }

    /// Drops every held charger connect without sending it.
    public func dropPendingChargers() { pendingChargers = [:] }

    public func ingest(
        _ input: SettledInput,
        portFor: (USBDevice) -> PortRef?, portForKey: (String) -> PortRef?, now: Date
    ) -> [DeviceEvent] {
        switch input {
        case .devices(let current):
            let r = DeviceEventDiff.devices(known: knownDevices, current: current, portFor: portFor, now: now)
            knownDevices = r.next
            return r.events
        case .chargers(let current):
            let before = knownChargers
            let r = DeviceEventDiff.chargers(known: knownChargers, current: current, portForKey: portForKey, now: now)
            knownChargers = r.next
            var out: [DeviceEvent] = []
            var released: Set<String> = []
            for e in r.events {
                guard let key = e.portKey else { out.append(e); continue }
                if e.event == .connected {
                    if e.watts == nil {
                        pendingChargers[key] = now.addingTimeInterval(Self.chargerWattsWait)
                    } else {
                        out.append(e)
                    }
                } else if e.event == .disconnected {
                    // Gone before its watts arrived: the held connect still
                    // goes out, ahead of the disconnect.
                    if pendingChargers.removeValue(forKey: key) != nil {
                        out.append(DeviceEvent(
                            event: .connected, kind: e.kind, name: e.name, vendorID: e.vendorID,
                            productID: e.productID, serial: e.serial, port: e.port, portKey: e.portKey,
                            speed: e.speed, watts: e.watts, maxWatts: e.maxWatts,
                            timestamp: before[key]?.timestamp ?? e.timestamp))
                        released.insert(key)
                    }
                    out.append(e)
                }
            }
            // A held charger whose watts this settle brought in.
            for key in pendingChargers.keys.sorted() where !released.contains(key) {
                if let rec = knownChargers[key], rec.watts != nil {
                    pendingChargers[key] = nil
                    out.append(rec)
                }
            }
            return out
        }
    }

    /// Sends every held charger connect whose wait is over, with the watts
    /// from `current` (a fresh read) when they are there by now, else null.
    public func releaseDueChargers(
        current: [PowerSource], portForKey: (String) -> PortRef?, now: Date
    ) -> [DeviceEvent] {
        var out: [DeviceEvent] = []
        for (key, deadline) in pendingChargers.sorted(by: { $0.key < $1.key }) where deadline <= now {
            pendingChargers[key] = nil
            guard let rec = knownChargers[key] else { continue }
            let sources = current.filter { $0.portKey == key }
            let fresh = sources.isEmpty ? nil
                : DeviceEventDiff.chargerEvent(portKey: key, sources: sources, port: portForKey(key), now: now)
            let e = DeviceEvent(
                event: rec.event, kind: rec.kind, name: fresh?.name ?? rec.name, vendorID: nil, productID: nil, serial: nil,
                port: fresh?.port ?? rec.port, portKey: rec.portKey, speed: fresh?.speed ?? rec.speed,
                watts: rec.watts ?? fresh?.watts, maxWatts: fresh?.maxWatts ?? rec.maxWatts, timestamp: rec.timestamp)
            knownChargers[key] = e
            out.append(e)
        }
        return out
    }
}

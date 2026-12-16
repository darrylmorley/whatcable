import Foundation

/// The event source's record of one known device: the fields its
/// disconnected event will carry (the device is gone from the registry by
/// then), plus the location ID used to spot a reconnect.
public struct RecordedDevice: Equatable, Sendable {
    public let locationID: UInt32
    public let fields: DeviceEvent

    public init(locationID: UInt32, fields: DeviceEvent) {
        self.locationID = locationID
        self.fields = fields
    }
}

/// Pure diffs that turn one settle into device and charger events. Plain
/// values in, events and the next record out; no live hardware reads.
public enum DeviceEventDiff {

    /// The connected-event fields for a device, built from already-fetched
    /// values.
    public static func connectedEvent(for device: USBDevice, port: PortRef?, now: Date) -> DeviceEvent {
        DeviceEvent(
            event: .connected, kind: .device,
            name: device.productName,
            vendorID: DeviceEvent.hex4(device.vendorID),
            productID: DeviceEvent.hex4(device.productID),
            serial: device.serialNumber,
            port: port?.name, portKey: port?.key, speed: port?.speed,
            watts: nil, timestamp: now
        )
    }

    /// Same fields, flipped to a disconnected event at `now`.
    public static func disconnected(_ e: DeviceEvent, now: Date) -> DeviceEvent {
        DeviceEvent(
            event: .disconnected, kind: e.kind, name: e.name, vendorID: e.vendorID,
            productID: e.productID, serial: e.serial, port: e.port, portKey: e.portKey,
            speed: e.speed, watts: e.watts, maxWatts: e.maxWatts, timestamp: now
        )
    }

    /// The record for a device list, with no events (the launch baseline).
    public static func record(_ devices: [USBDevice], portFor: (USBDevice) -> PortRef?, now: Date) -> [UInt64: RecordedDevice] {
        var out: [UInt64: RecordedDevice] = [:]
        for d in devices where out[d.id] == nil {
            out[d.id] = RecordedDevice(locationID: d.locationID, fields: connectedEvent(for: d, port: portFor(d), now: now))
        }
        return out
    }

    /// One event per device added or removed since `known`. Within this one
    /// settle, a removed device and an added device with the same location
    /// ID and the same product name are a reconnect: neither gives an event,
    /// and the record moves to the new registry id.
    public static func devices(
        known: [UInt64: RecordedDevice],
        current: [USBDevice],
        portFor: (USBDevice) -> PortRef?,
        now: Date
    ) -> (events: [DeviceEvent], next: [UInt64: RecordedDevice]) {
        var seen = Set<UInt64>()
        let unique = current.filter { seen.insert($0.id).inserted }
        let currentIDs = Set(unique.map(\.id))

        var removed = known.filter { !currentIDs.contains($0.key) }
        var added: [USBDevice] = []
        var next: [UInt64: RecordedDevice] = [:]

        for d in unique {
            if let rec = known[d.id] {
                next[d.id] = refreshed(rec, port: portFor(d))
            } else if let hit = removed
                        .filter({ isReconnect($0.value, d) })
                        .min(by: { $0.key < $1.key }) {
                // Reconnect: no events, record re-keyed under the new id.
                removed[hit.key] = nil
                next[d.id] = RecordedDevice(locationID: d.locationID, fields: connectedEvent(for: d, port: portFor(d), now: now))
            } else {
                added.append(d)
            }
        }

        var events: [DeviceEvent] = []
        for (_, rec) in removed.sorted(by: { $0.key < $1.key }) {
            events.append(disconnected(rec.fields, now: now))
        }
        for d in added {
            let e = connectedEvent(for: d, port: portFor(d), now: now)
            next[d.id] = RecordedDevice(locationID: d.locationID, fields: e)
            events.append(e)
        }
        return (events, next)
    }

    /// Same location and name, and the same identity: a different unit of
    /// the same model swapped in is a disconnect plus a connect.
    static func isReconnect(_ rec: RecordedDevice, _ d: USBDevice) -> Bool {
        rec.locationID == d.locationID
            && rec.fields.name == d.productName
            && rec.fields.vendorID == DeviceEvent.hex4(d.vendorID)
            && rec.fields.productID == DeviceEvent.hex4(d.productID)
            && rec.fields.serial == DeviceEvent.normalisedSerial(d.serialNumber)
    }

    /// Port fields can resolve after a device is first seen (link speed
    /// lands later). Keep the record current so a disconnect carries them.
    static func refreshed(_ rec: RecordedDevice, port: PortRef?) -> RecordedDevice {
        guard let port else { return rec }
        let f = rec.fields
        return RecordedDevice(locationID: rec.locationID, fields: DeviceEvent(
            event: f.event, kind: f.kind, name: f.name, vendorID: f.vendorID, productID: f.productID,
            serial: f.serial, port: port.name, portKey: port.key, speed: port.speed ?? f.speed,
            watts: f.watts, maxWatts: f.maxWatts, timestamp: f.timestamp))
    }

    /// The connected-event fields for the charger on one port.
    public static func chargerEvent(portKey: String, sources: [PowerSource], port: PortRef?, now: Date) -> DeviceEvent {
        let preferred = PowerSource.preferredChargingSource(in: sources) ?? sources.first
        let watts = preferred?.winning.map { $0.maxPowerMW / 1000 }
        let maxMW = sources.flatMap(\.options).map(\.maxPowerMW).max()
        return DeviceEvent(
            event: .connected, kind: .charger,
            name: preferred?.name, vendorID: nil, productID: nil, serial: nil,
            port: port?.name, portKey: port?.key ?? portKey, speed: port?.speed,
            watts: watts, maxWatts: maxMW.map { $0 / 1000 }, timestamp: now
        )
    }

    /// The sources for a fresh read at a charger's deadline: the raw
    /// registry read, plus the watcher's source for any port the raw read
    /// has none for (M1 Pro/Max publish no node; the watcher synthesizes one).
    public static func freshChargerSources(raw: [PowerSource], watcher: [PowerSource]) -> [PowerSource] {
        let rawKeys = Set(raw.map(\.portKey))
        return raw + watcher.filter { !rawKeys.contains($0.portKey) }
    }

    public static func recordChargers(_ sources: [PowerSource], portForKey: (String) -> PortRef?, now: Date) -> [String: DeviceEvent] {
        Dictionary(grouping: sources, by: \.portKey).reduce(into: [:]) { out, pair in
            out[pair.key] = chargerEvent(portKey: pair.key, sources: pair.value, port: portForKey(pair.key), now: now)
        }
    }

    /// One event per port key that gained or lost a charger power source.
    public static func chargers(
        known: [String: DeviceEvent],
        current: [PowerSource],
        portForKey: (String) -> PortRef?,
        now: Date
    ) -> (events: [DeviceEvent], next: [String: DeviceEvent]) {
        let grouped = Dictionary(grouping: current, by: \.portKey)
        var events: [DeviceEvent] = []
        var next: [String: DeviceEvent] = [:]
        for key in known.keys.sorted() where grouped[key] == nil {
            events.append(disconnected(known[key]!, now: now))
        }
        for key in grouped.keys.sorted() {
            if let rec = known[key] {
                let fresh = chargerEvent(portKey: key, sources: grouped[key]!, port: portForKey(key), now: rec.timestamp)
                next[key] = DeviceEvent(event: rec.event, kind: rec.kind, name: fresh.name ?? rec.name, vendorID: nil, productID: nil,
                                        serial: nil, port: fresh.port ?? rec.port, portKey: fresh.portKey ?? rec.portKey,
                                        speed: fresh.speed ?? rec.speed, watts: fresh.watts ?? rec.watts, maxWatts: fresh.maxWatts ?? rec.maxWatts, timestamp: rec.timestamp)
            } else {
                let e = chargerEvent(portKey: key, sources: grouped[key]!, port: portForKey(key), now: now)
                next[key] = e
                events.append(e)
            }
        }
        return (events, next)
    }
}

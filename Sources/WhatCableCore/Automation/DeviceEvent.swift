import Foundation

/// One device or charger connecting or disconnecting, as handed to the
/// device-event extension point (`PluginRegistry.register(deviceEvent:)`).
/// Its JSON encoding is the event JSON, version 1: every field is always
/// present, and an unknown value is written as `null`, never left out.
/// Hardware identifiers (serial, vendor and product ID, port key) are passed
/// in full.
public struct DeviceEvent: Codable, Equatable, Sendable {
    public enum Event: String, Codable, Sendable { case connected, disconnected }
    public enum Kind: String, Codable, Sendable { case device, charger }

    public static let currentVersion = 1

    public let version: Int
    public let event: Event
    public let kind: Kind
    /// Device product name, or the charger's power source name.
    public let name: String?
    /// Four-digit lowercase hex. Nil for chargers.
    public let vendorID: String?
    public let productID: String?
    public let serial: String?
    /// The sidebar's short port name, e.g. "USB-C 2".
    public let port: String?
    /// The canonical port key (`AppleHPMInterface.portKey`).
    public let portKey: String?
    /// The port's link-speed badge ("480M", "5G" ... "80G").
    public let speed: String?
    /// Chargers only: the winning contract's watts, rounded down.
    public let watts: Int?
    /// Chargers only: the highest power the charger offers, in watts,
    /// rounded down. Set even when the Mac draws from another charger and
    /// this one has no winning contract.
    public let maxWatts: Int?
    public let timestamp: Date

    public init(
        event: Event, kind: Kind, name: String?, vendorID: String?, productID: String?,
        serial: String?, port: String?, portKey: String?, speed: String?, watts: Int?,
        maxWatts: Int? = nil, timestamp: Date
    ) {
        self.version = Self.currentVersion
        self.event = event
        self.kind = kind
        self.name = name
        self.vendorID = vendorID
        self.productID = productID
        self.serial = Self.normalisedSerial(serial)
        self.port = port
        self.portKey = portKey
        self.speed = speed
        self.watts = watts
        self.maxWatts = maxWatts
        self.timestamp = timestamp
    }

    enum CodingKeys: String, CodingKey {
        case version, event, kind, name, vendorID, productID, serial, port, portKey, speed, watts, maxWatts, timestamp
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        event = try c.decode(Event.self, forKey: .event)
        kind = try c.decode(Kind.self, forKey: .kind)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        vendorID = try c.decodeIfPresent(String.self, forKey: .vendorID)
        productID = try c.decodeIfPresent(String.self, forKey: .productID)
        serial = try c.decodeIfPresent(String.self, forKey: .serial)
        port = try c.decodeIfPresent(String.self, forKey: .port)
        portKey = try c.decodeIfPresent(String.self, forKey: .portKey)
        speed = try c.decodeIfPresent(String.self, forKey: .speed)
        watts = try c.decodeIfPresent(Int.self, forKey: .watts)
        maxWatts = try c.decodeIfPresent(Int.self, forKey: .maxWatts)
        timestamp = try c.decode(Date.self, forKey: .timestamp)
    }

    /// `encode`, not `encodeIfPresent`, so a nil field writes JSON null.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(version, forKey: .version)
        try c.encode(event, forKey: .event)
        try c.encode(kind, forKey: .kind)
        try c.encode(name, forKey: .name)
        try c.encode(vendorID, forKey: .vendorID)
        try c.encode(productID, forKey: .productID)
        try c.encode(serial, forKey: .serial)
        try c.encode(port, forKey: .port)
        try c.encode(portKey, forKey: .portKey)
        try c.encode(speed, forKey: .speed)
        try c.encode(watts, forKey: .watts)
        try c.encode(maxWatts, forKey: .maxWatts)
        try c.encode(timestamp, forKey: .timestamp)
    }

    /// An empty serial, or one made only of zeros, counts as none.
    public static func normalisedSerial(_ raw: String?) -> String? {
        guard let s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if s.allSatisfy({ $0 == "0" }) { return nil }
        return s
    }

    /// Four-digit lowercase hex, e.g. 0x04E8 -> "04e8".
    public static func hex4(_ value: UInt16) -> String {
        String(format: "%04x", value)
    }

    /// The encoder that produces the event JSON: ISO 8601 UTC timestamps
    /// with no fractional seconds, sorted keys, slashes left unescaped.
    public static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }

    public static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// The event JSON as UTF-8 data.
    public func jsonData() -> Data {
        // Encoding a value of plain strings, ints and a date can't fail.
        (try? Self.makeEncoder().encode(self)) ?? Data("{}".utf8)
    }

    public var jsonString: String { String(decoding: jsonData(), as: UTF8.self) }
}

/// A Mac port, as the event JSON names it.
public struct PortRef: Equatable, Sendable {
    public let name: String
    public let key: String
    public let speed: String?

    public init(name: String, key: String, speed: String?) {
        self.name = name
        self.key = key
        self.speed = speed
    }
}

/// What `DeviceDiffSequencer` hands its `onSettle` callback at each settle
/// point: the settled device list, or the current charger sources.
public enum SettledInput {
    case devices([USBDevice])
    case chargers([PowerSource])
}

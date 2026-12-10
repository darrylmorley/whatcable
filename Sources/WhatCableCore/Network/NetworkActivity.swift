import Foundation

/// Live use and stability, worked out from two readings of the same adapter.
public enum NetworkActivity {
    public struct Rates: Equatable, Sendable {
        public let inBitsPerSecond: UInt64
        public let outBitsPerSecond: UInt64
    }

    /// Bits per second in and out between two readings, by the real time
    /// between them. Nil when either has no counters or read time, when they
    /// are not the same adapter (a replug gives a new registry entry ID), or
    /// when a counter went backwards (a reset). An idle link reads 0.
    public static func rates(from previous: NetworkAdapterReading, to current: NetworkAdapterReading) -> Rates? {
        guard previous.bsdName == current.bsdName, previous.registryEntryID == current.registryEntryID,
              let before = previous.counters, let after = current.counters,
              let start = previous.readAt, let end = current.readAt, end > start,
              after.bytesIn >= before.bytesIn, after.bytesOut >= before.bytesOut else { return nil }
        let seconds = end - start
        func rate(_ bytes: UInt64) -> UInt64 { UInt64((Double(bytes) * 8 / seconds).rounded()) }
        return Rates(inBitsPerSecond: rate(after.bytesIn - before.bytesIn),
                     outBitsPerSecond: rate(after.bytesOut - before.bytesOut))
    }

    /// Live rates per adapter across the watcher's readings. A reading less
    /// than `minimumInterval` after the baseline (an IOKit notification
    /// landing just after a poll) is not used, so a single packet over a few
    /// milliseconds never reads as a spike. The last good rate stays until
    /// the adapter goes away or is replugged.
    public struct RateTracker: Equatable, Sendable {
        public static let minimumInterval: Double = 1
        var baseline: [String: NetworkAdapterReading] = [:]
        public private(set) var rates: [String: Rates] = [:]

        public init() {}

        public mutating func observe(_ readings: [NetworkAdapterReading]) {
            var nextBaseline: [String: NetworkAdapterReading] = [:]
            var nextRates: [String: Rates] = [:]
            for reading in readings {
                let name = reading.bsdName
                guard let base = baseline[name], base.registryEntryID == reading.registryEntryID else {
                    nextBaseline[name] = reading
                    continue
                }
                if let start = base.readAt, let end = reading.readAt, end - start < Self.minimumInterval {
                    nextBaseline[name] = base
                    nextRates[name] = rates[name]
                    continue
                }
                nextBaseline[name] = reading
                nextRates[name] = NetworkActivity.rates(from: base, to: reading) ?? rates[name]
            }
            baseline = nextBaseline
            rates = nextRates
        }
    }

    /// Counts each adapter's link going from up to down, per interface, from
    /// the readings it is shown. A new registry entry ID (a replug) starts
    /// the adapter's count again.
    public struct DropCounter: Equatable, Sendable {
        struct Seen: Equatable, Sendable {
            var entryID: UInt64?
            var up: Bool?
            var drops: Int
        }
        var seen: [String: Seen] = [:]

        public init() {}

        public mutating func observe(_ adapters: [NetworkAdapter]) {
            for adapter in adapters {
                let name = adapter.reading.bsdName, id = adapter.reading.registryEntryID
                guard var entry = seen[name], entry.entryID == id else {
                    seen[name] = Seen(entryID: id, up: adapter.linkUp, drops: 0)
                    continue
                }
                if entry.up == true, adapter.linkUp == false { entry.drops += 1 }
                if let up = adapter.linkUp { entry.up = up }
                seen[name] = entry
            }
        }

        public func drops(_ bsdName: String) -> Int { seen[bsdName]?.drops ?? 0 }
    }
}

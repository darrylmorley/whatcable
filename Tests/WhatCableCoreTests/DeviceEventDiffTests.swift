import Foundation
import Testing
@testable import WhatCableCore

private func dev(_ id: UInt64, loc: UInt32, name: String = "Drive", vid: UInt16 = 0x04E8, pid: UInt16 = 0x4001, serial: String? = "S1") -> USBDevice {
    USBDevice(id: id, locationID: loc, vendorID: vid, productID: pid, vendorName: nil, productName: name,
              serialNumber: serial, usbVersion: nil, speedRaw: nil, busPowerMA: nil, currentMA: nil, rawProperties: [:])
}

private func charger(_ id: UInt64, port: Int, name: String = "USB-PD", mw: Int?) -> PowerSource {
    let opt = mw.map { PowerOption(voltageMV: 20000, maxCurrentMA: $0 / 20, maxPowerMW: $0) }
    return PowerSource(id: id, name: name, parentPortType: 2, parentPortNumber: port,
                       options: opt.map { [$0] } ?? [], winning: opt)
}

private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let usbc2 = PortRef(name: "USB-C 2", key: "2/2", speed: "10G")
private func anyPort(_ d: USBDevice) -> PortRef? { usbc2 }
private func noPort(_ d: USBDevice) -> PortRef? { nil }

@Suite struct DeviceEventDiffTests {
    @Test func singleDevice() {
        let r = DeviceEventDiff.devices(known: [:], current: [dev(1, loc: 0x100)], portFor: anyPort, now: t0)
        #expect(r.events.count == 1)
        let e = r.events[0]
        #expect(e.event == .connected && e.kind == .device)
        #expect(e.name == "Drive" && e.vendorID == "04e8" && e.productID == "4001" && e.serial == "S1")
        #expect(e.port == "USB-C 2" && e.portKey == "2/2" && e.speed == "10G" && e.watts == nil)
        #expect(r.next.keys.sorted() == [1])
    }

    @Test func dockBatchGivesOneEventPerDevice() {
        let batch = [dev(1, loc: 0x100, name: "Hub"), dev(2, loc: 0x110, name: "Ethernet"), dev(3, loc: 0x120, name: "Drive")]
        let r = DeviceEventDiff.devices(known: [:], current: batch, portFor: anyPort, now: t0)
        #expect(r.events.map(\.name) == ["Hub", "Ethernet", "Drive"])
    }

    @Test func reconnectWithinOneSettleGivesNothing() {
        let known = DeviceEventDiff.record([dev(1, loc: 0x100)], portFor: anyPort, now: t0)
        let r = DeviceEventDiff.devices(known: known, current: [dev(9, loc: 0x100)], portFor: anyPort, now: t0)
        #expect(r.events.isEmpty)
        #expect(r.next.keys.sorted() == [9])
        // A later unplug still has the device's data.
        let gone = DeviceEventDiff.devices(known: r.next, current: [], portFor: noPort, now: t0)
        #expect(gone.events.map(\.event) == [.disconnected])
        #expect(gone.events[0].serial == "S1")
    }

    @Test func wholeDockReconnectGivesNothing() {
        let before = [dev(1, loc: 0x100, name: "Hub"), dev(2, loc: 0x110, name: "Ethernet"), dev(3, loc: 0x120, name: "Drive")]
        let after = [dev(11, loc: 0x100, name: "Hub"), dev(12, loc: 0x110, name: "Ethernet"), dev(13, loc: 0x120, name: "Drive")]
        let known = DeviceEventDiff.record(before, portFor: anyPort, now: t0)
        let r = DeviceEventDiff.devices(known: known, current: after, portFor: anyPort, now: t0)
        #expect(r.events.isEmpty)
        #expect(r.next.keys.sorted() == [11, 12, 13])
    }

    @Test func sameLocationDifferentNameIsNotAReconnect() {
        let known = DeviceEventDiff.record([dev(1, loc: 0x100, name: "A")], portFor: anyPort, now: t0)
        let r = DeviceEventDiff.devices(known: known, current: [dev(2, loc: 0x100, name: "B")], portFor: anyPort, now: t0)
        #expect(r.events.map(\.event) == [.disconnected, .connected])
    }

    @Test func dropAndReturnAcrossTwoSettles() {
        let known = DeviceEventDiff.record([dev(1, loc: 0x100)], portFor: anyPort, now: t0)
        let a = DeviceEventDiff.devices(known: known, current: [], portFor: anyPort, now: t0)
        let b = DeviceEventDiff.devices(known: a.next, current: [dev(2, loc: 0x100)], portFor: anyPort, now: t0)
        #expect(a.events.map(\.event) == [.disconnected])
        #expect(b.events.map(\.event) == [.connected])
    }

    @Test func repeatedSettleGivesNoDuplicates() {
        let src = DeviceEventSource()
        let first = src.ingest(.devices([dev(1, loc: 0x100)]), portFor: anyPort, portForKey: { _ in nil }, now: t0)
        let second = src.ingest(.devices([dev(1, loc: 0x100)]), portFor: anyPort, portForKey: { _ in nil }, now: t0)
        #expect(first.count == 1)
        #expect(second.isEmpty)
    }

    @Test func disconnectUsesRecordedData() {
        // Recorded with a port; at unplug time no port claims it any more.
        let known = DeviceEventDiff.record([dev(1, loc: 0x100, serial: "XYZ")], portFor: anyPort, now: t0)
        let later = t0.addingTimeInterval(60)
        let r = DeviceEventDiff.devices(known: known, current: [], portFor: noPort, now: later)
        let e = r.events[0]
        #expect(e.event == .disconnected && e.serial == "XYZ" && e.vendorID == "04e8" && e.port == "USB-C 2")
        #expect(e.timestamp == later)
        #expect(r.next.isEmpty)
    }

    @Test func chargerAddedAndRemovedWithWatts() {
        let lookup: (String) -> PortRef? = { $0 == "2/1" ? PortRef(name: "USB-C 1", key: "2/1", speed: nil) : nil }
        let add = DeviceEventDiff.chargers(known: [:], current: [charger(1, port: 1, mw: 96_500)], portForKey: lookup, now: t0)
        #expect(add.events.count == 1)
        let e = add.events[0]
        #expect(e.kind == .charger && e.event == .connected && e.watts == 96 && e.name == "USB-PD")
        #expect(e.port == "USB-C 1" && e.portKey == "2/1" && e.vendorID == nil && e.serial == nil)
        // A second source on the same port is not a new charger.
        let same = DeviceEventDiff.chargers(known: add.next, current: [charger(1, port: 1, mw: 96_500), charger(2, port: 1, name: "Brick ID", mw: nil)], portForKey: lookup, now: t0)
        #expect(same.events.isEmpty)
        let gone = DeviceEventDiff.chargers(known: same.next, current: [], portForKey: lookup, now: t0)
        #expect(gone.events.map(\.event) == [.disconnected])
        #expect(gone.events[0].watts == 96)
    }

    @Test func chargerWithoutWinningContractHasNullWatts() {
        let r = DeviceEventDiff.chargers(known: [:], current: [charger(1, port: 1, mw: nil)], portForKey: { _ in nil }, now: t0)
        #expect(r.events[0].watts == nil)
        #expect(r.events[0].port == nil)
    }

    @Test func deviceNoPortClaims() {
        let r = DeviceEventDiff.devices(known: [:], current: [dev(1, loc: 0x100)], portFor: noPort, now: t0)
        #expect(r.events[0].port == nil && r.events[0].portKey == nil && r.events[0].speed == nil)
    }

    @Test(arguments: ["", "0", "0000000000", "  "])
    func emptyOrZeroSerialIsNull(_ serial: String) {
        let r = DeviceEventDiff.devices(known: [:], current: [dev(1, loc: 0x100, serial: serial)], portFor: noPort, now: t0)
        #expect(r.events[0].serial == nil)
    }

    @Test func baselineGivesNoEvents() {
        let src = DeviceEventSource()
        src.prime(devices: [dev(1, loc: 0x100)], chargerSources: [charger(1, port: 1, mw: 60_000)],
                  portFor: anyPort, portForKey: { _ in nil }, now: t0)
        #expect(src.ingest(.devices([dev(1, loc: 0x100)]), portFor: anyPort, portForKey: { _ in nil }, now: t0).isEmpty)
        #expect(src.ingest(.chargers([charger(1, port: 1, mw: 60_000)]), portFor: anyPort, portForKey: { _ in nil }, now: t0).isEmpty)
    }

    // Property: random settle sequences. Ingesting the same settle twice
    // gives nothing the second time, and per id the connected and
    // disconnected counts never differ by more than one.
    @Test func propertyIdempotentAndConserving() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let src = DeviceEventSource()
            var balance: [String: Int] = [:]
            var lastSet: Set<UInt64> = []
            for _ in 0..<12 {
                let ids = (1...8).filter { _ in Bool.random(using: &rng) }.map(UInt64.init)
                // Unique location per id so no reconnect pairing applies.
                let current = ids.map { dev($0, loc: UInt32($0) << 8, name: "D\($0)", serial: "S\($0)") }
                let events = src.ingest(.devices(current), portFor: noPort, portForKey: { _ in nil }, now: t0)
                for e in events {
                    balance[e.serial!, default: 0] += e.event == .connected ? 1 : -1
                    #expect((0...1).contains(balance[e.serial!]!))
                }
                #expect(src.ingest(.devices(current), portFor: noPort, portForKey: { _ in nil }, now: t0).isEmpty)
                lastSet = Set(ids)
            }
            #expect(Set(src.knownDevices.keys) == lastSet)
        }
    }

    @Test func portFieldsRefreshForDisconnect() {
        let known = DeviceEventDiff.record([dev(1, loc: 0x100)], portFor: noPort, now: t0)
        let mid = DeviceEventDiff.devices(known: known, current: [dev(1, loc: 0x100)], portFor: anyPort, now: t0)
        #expect(mid.events.isEmpty)
        let gone = DeviceEventDiff.devices(known: mid.next, current: [], portFor: noPort, now: t0)
        #expect(gone.events[0].portKey == "2/2" && gone.events[0].speed == "10G")
    }

    @Test func swappedUnitIsNotAReconnect() {
        let known = DeviceEventDiff.record([dev(1, loc: 0x100, serial: "A")], portFor: anyPort, now: t0)
        let r = DeviceEventDiff.devices(known: known, current: [dev(2, loc: 0x100, serial: "B")], portFor: anyPort, now: t0)
        #expect(r.events.map(\.event) == [.disconnected, .connected])
    }
}

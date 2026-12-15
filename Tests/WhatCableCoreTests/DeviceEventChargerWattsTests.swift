import Foundation
import Testing
@testable import WhatCableCore

// A charger appears about 2 s before its power contract. Its connect is held until
// the watts are known, for at most DeviceEventSource.chargerWattsWait.

private func charger(port: Int, mw: Int?) -> PowerSource {
    let opt = mw.map { PowerOption(voltageMV: 20000, maxCurrentMA: $0 / 20, maxPowerMW: $0) }
    return PowerSource(id: UInt64(port), name: "USB-PD", parentPortType: 2, parentPortNumber: port,
                       options: opt.map { [$0] } ?? [], winning: opt)
}
private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
private let usbc1 = PortRef(name: "USB-C 1", key: "2/1", speed: nil)
private func key(_ k: String) -> PortRef? { k == "2/1" ? usbc1 : nil }
private func ingest(_ s: DeviceEventSource, _ c: [PowerSource], at t: TimeInterval) -> [DeviceEvent] {
    s.ingest(.chargers(c), portFor: { _ in nil }, portForKey: key, now: t0.addingTimeInterval(t))
}

@Suite struct DeviceEventChargerWattsTests {
    @Test func connectWithWattsGoesOutAtOnce() {
        let s = DeviceEventSource()
        let e = ingest(s, [charger(port: 1, mw: 96_000)], at: 0)
        #expect(e.count == 1 && e[0].watts == 96)
        #expect(s.nextChargerDeadline == nil)
    }

    @Test func heldUntilALaterSettleBringsWatts() {
        let s = DeviceEventSource()
        #expect(ingest(s, [charger(port: 1, mw: nil)], at: 0).isEmpty)
        #expect(s.nextChargerDeadline == t0.addingTimeInterval(3))
        let e = ingest(s, [charger(port: 1, mw: 96_000)], at: 2)
        #expect(e.count == 1)
        #expect(e[0].event == .connected && e[0].watts == 96 && e[0].port == "USB-C 1")
        #expect(e[0].timestamp == t0)
        #expect(s.nextChargerDeadline == nil)
        // Nothing more at the deadline.
        #expect(s.releaseDueChargers(current: [charger(port: 1, mw: 96_000)], portForKey: key, now: t0.addingTimeInterval(3)).isEmpty)
    }

    @Test func releasedAtDeadlineWithFreshReadWatts() {
        let s = DeviceEventSource()
        _ = ingest(s, [charger(port: 1, mw: nil)], at: 0)
        #expect(s.releaseDueChargers(current: [charger(port: 1, mw: 96_000)], portForKey: key, now: t0.addingTimeInterval(2.9)).isEmpty)
        let e = s.releaseDueChargers(current: [charger(port: 1, mw: 96_000)], portForKey: key, now: t0.addingTimeInterval(3))
        #expect(e.count == 1 && e[0].watts == 96)
        // The record keeps the watts for the disconnect.
        let gone = ingest(s, [], at: 10)
        #expect(gone.count == 1 && gone[0].event == .disconnected && gone[0].watts == 96)
    }

    @Test func releasedAtDeadlineWithNullWhenStillNoContract() {
        let s = DeviceEventSource()
        _ = ingest(s, [charger(port: 1, mw: nil)], at: 0)
        let e = s.releaseDueChargers(current: [charger(port: 1, mw: nil)], portForKey: key, now: t0.addingTimeInterval(3))
        #expect(e.count == 1 && e[0].event == .connected && e[0].watts == nil)
        #expect(s.nextChargerDeadline == nil)
    }

    @Test func unpluggedWhileHeldGivesConnectThenDisconnect() {
        let s = DeviceEventSource()
        _ = ingest(s, [charger(port: 1, mw: nil)], at: 0)
        let e = ingest(s, [], at: 1)
        #expect(e.map(\.event) == [.connected, .disconnected])
        #expect(s.nextChargerDeadline == nil)
        #expect(s.releaseDueChargers(current: [], portForKey: key, now: t0.addingTimeInterval(3)).isEmpty)
    }

    // The 0.5 s CC drop is absorbed by the sequencer's 1.5 s charger settle,
    // so the source sees charger (no watts), then charger (watts): one event.
    @Test func ccDropThenContractGivesOneConnect() {
        let s = DeviceEventSource()
        var all = ingest(s, [charger(port: 1, mw: nil)], at: 1.5)
        all += ingest(s, [charger(port: 1, mw: nil)], at: 2.0)
        all += ingest(s, [charger(port: 1, mw: 96_000)], at: 3.5)
        all += s.releaseDueChargers(current: [charger(port: 1, mw: 96_000)], portForKey: key, now: t0.addingTimeInterval(5))
        #expect(all.count == 1 && all[0].event == .connected && all[0].watts == 96)
    }

    // A second charger the Mac does not draw from: options, no winning
    // contract (seen live on USB-C 1 with a dock charging on USB-C 2).
    @Test func secondChargerHasMaxWattsButNullWatts() {
        let opts = [PowerOption(voltageMV: 15000, maxCurrentMA: 3000, maxPowerMW: 45_000),
                    PowerOption(voltageMV: 20000, maxCurrentMA: 3000, maxPowerMW: 60_500)]
        let src = PowerSource(id: 9, name: "USB-PD", parentPortType: 2, parentPortNumber: 1, options: opts, winning: nil)
        let brick = PowerSource(id: 10, name: "Brick ID", parentPortType: 2, parentPortNumber: 1,
                                options: [PowerOption(voltageMV: 5000, maxCurrentMA: 1500, maxPowerMW: 7_500)], winning: nil)
        let s = DeviceEventSource()
        _ = ingest(s, [src, brick], at: 0)
        let e = s.releaseDueChargers(current: [src, brick], portForKey: key, now: t0.addingTimeInterval(3))
        #expect(e.count == 1 && e[0].watts == nil && e[0].maxWatts == 60)
        #expect(e[0].jsonString.contains(#""maxWatts":60"#))
    }

    @Test func winningChargerCarriesBoth() {
        let e = ingest(DeviceEventSource(), [charger(port: 1, mw: 96_000)], at: 0)
        #expect(e[0].watts == 96 && e[0].maxWatts == 96)
    }

    // Review: the held connect keeps its plug-in time, not the unplug time.
    @Test func unpluggedWhileHeldKeepsConnectTime() {
        let s = DeviceEventSource()
        _ = ingest(s, [charger(port: 1, mw: nil)], at: 0)
        let e = ingest(s, [], at: 1)
        #expect(e[0].event == .connected && e[0].timestamp == t0)
        #expect(e[1].event == .disconnected && e[1].timestamp == t0.addingTimeInterval(1))
    }

    // Review: at the deadline, maxWatts comes from the fresh read too.
    @Test func deadlineTakesMaxWattsFromFreshRead() {
        let s = DeviceEventSource()
        let bare = PowerSource(id: 1, name: "USB-PD", parentPortType: 2, parentPortNumber: 1, options: [], winning: nil)
        _ = ingest(s, [bare], at: 0)
        let e = s.releaseDueChargers(current: [charger(port: 1, mw: 96_000)], portForKey: key, now: t0.addingTimeInterval(3))
        #expect(e.count == 1 && e[0].watts == 96 && e[0].maxWatts == 96)
    }

    // Review: a re-prime drops held connects, so no phantom event follows.
    @Test func primeDropsHeldConnects() {
        let s = DeviceEventSource()
        _ = ingest(s, [charger(port: 1, mw: nil)], at: 0)
        s.prime(devices: [], chargerSources: [charger(port: 1, mw: 96_000)],
                portFor: { _ in nil }, portForKey: key, now: t0.addingTimeInterval(1))
        #expect(s.nextChargerDeadline == nil)
        #expect(s.releaseDueChargers(current: [charger(port: 1, mw: 96_000)], portForKey: key, now: t0.addingTimeInterval(3)).isEmpty)
        #expect(ingest(s, [charger(port: 1, mw: 96_000)], at: 4).isEmpty)
    }

    // Review: M1 Pro/Max have no real node, so only the watcher's
    // synthesized source carries the watts.
    @Test func freshSourcesFallBackToWatcherForMissingPorts() {
        let synth = charger(port: 1, mw: 96_000)
        #expect(DeviceEventDiff.freshChargerSources(raw: [], watcher: [synth]) == [synth])
        let raw = charger(port: 1, mw: nil)
        let other = charger(port: 2, mw: 60_000)
        #expect(DeviceEventDiff.freshChargerSources(raw: [raw], watcher: [synth, other]) == [raw, other])
    }

    // Review: a settle that brings a held charger's watts also brings its name.
    @Test func laterSettleRefreshesName() {
        let s = DeviceEventSource()
        let nameless = PowerSource(id: 1, name: "TypeC", parentPortType: 2, parentPortNumber: 1, options: [], winning: nil)
        _ = ingest(s, [nameless], at: 0)
        let e = ingest(s, [charger(port: 1, mw: 96_000)], at: 2)
        #expect(e.count == 1 && e[0].name == "USB-PD" && e[0].watts == 96)
    }
}

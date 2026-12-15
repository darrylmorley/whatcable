import XCTest
@testable import WhatCableNotifications
import WhatCableCore

/// Device triggers: the `onSettle` tap fires at both settle points, before
/// the notifications-off guard and the charger cable-label grace, and a
/// `DeviceEventSource` fed from it emits each change exactly once.
@MainActor
final class DeviceDiffSequencerSettleTapTests: XCTestCase {
    private final class Box {
        var devices: [USBDevice] = []
        var sources: [PowerSource] = []
        var settles: [SettledInput] = []
        var posts = 0
        var notify = true
    }

    private func device(_ id: UInt64) -> USBDevice {
        USBDevice(id: id, locationID: 0x0210_0000 + UInt32(id), vendorID: 1, productID: 2, vendorName: nil,
                  productName: "Drive \(id)", serialNumber: "S\(id)", usbVersion: nil, speedRaw: 3,
                  busPowerMA: nil, currentMA: nil, rawProperties: [:])
    }

    private func source() -> PowerSource {
        PowerSource(id: 1, name: "USB-PD", parentPortType: 17, parentPortNumber: 1, options: [],
                    winning: PowerOption(voltageMV: 20000, maxCurrentMA: 1500, maxPowerMW: 30000))
    }

    private func make(_ clock: ManualClock, _ box: Box) -> DeviceDiffSequencer<ManualClock> {
        DeviceDiffSequencer(
            clock: clock,
            currentDevices: { box.devices },
            currentChargerSources: { box.sources },
            notifyOnChanges: { box.notify },
            post: { _, _, _ in box.posts += 1 },
            launchToken: "tap-test",
            onSettle: { box.settles.append($0) }
        )
    }

    func testDeviceSettleFiresWithNotificationsOff() async {
        let clock = ManualClock()
        let box = Box()
        box.notify = false
        let s = make(clock, box)
        s.primeBaseline(devices: [], chargerSources: [])
        box.devices = [device(1)]
        s.scheduleDeviceDiff()
        await clock.settle()
        await clock.advance(by: .seconds(5))
        let devSettles = box.settles.compactMap { if case let .devices(d) = $0 { return d } else { return nil } }
        XCTAssertEqual(devSettles.last?.map(\.id), [1])
        XCTAssertEqual(box.posts, 0)
    }

    func testNoSettleBeforeBaseline() async {
        let clock = ManualClock()
        let box = Box()
        let s = make(clock, box)
        box.devices = [device(1)]
        s.scheduleDeviceDiff()
        await clock.settle()
        await clock.advance(by: .seconds(5))
        XCTAssertTrue(box.settles.isEmpty)
    }

    func testChargerSettleFiresBeforeTheGraceReturn() async {
        let clock = ManualClock()
        let box = Box()
        let s = make(clock, box)
        s.didPrimeBaseline = true
        // Saved cables exist and the port is still awaiting a name: the
        // grace arms and nothing posts yet.
        s.updateLabelledCables(NotificationDecision.CableLabelFeed(
            hasSavedCables: true, attachedLabelled: [:], attachedLabelledByPort: [:],
            portsAwaitingCableIdentity: ["17/1"], portsWithResolvedCableIdentity: []
        ))
        box.sources = [source()]
        s.reconcileChargers()
        await clock.settle()
        XCTAssertEqual(box.posts, 0, "the grace holds the banner")
        guard case let .chargers(c)? = box.settles.last else { return XCTFail("no charger settle") }
        XCTAssertEqual(c.map(\.portKey), ["17/1"])
    }

    func testEventSourceGivesEachChangeOnceAcrossDoubleSettles() async {
        let clock = ManualClock()
        let box = Box()
        let s = make(clock, box)
        s.didPrimeBaseline = true
        s.updateLabelledCables(NotificationDecision.CableLabelFeed(
            hasSavedCables: true, attachedLabelled: [:], attachedLabelledByPort: [:],
            portsAwaitingCableIdentity: ["17/1"], portsWithResolvedCableIdentity: []
        ))
        box.sources = [source()]
        s.reconcileChargers()          // grace return
        await clock.settle()
        await clock.advance(by: .seconds(10)) // grace re-run
        XCTAssertGreaterThanOrEqual(box.settles.count, 2, "the grace re-run settles a second time")
        let src = DeviceEventSource()
        var events: [DeviceEvent] = []
        for input in box.settles {
            events += src.ingest(input, portFor: { _ in nil }, portForKey: { _ in nil }, now: Date())
        }
        XCTAssertEqual(events.map(\.event), [.connected])
    }
}

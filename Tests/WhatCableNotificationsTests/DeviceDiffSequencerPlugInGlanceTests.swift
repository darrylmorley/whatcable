import XCTest
@testable import WhatCableNotifications
import WhatCableCore

/// The plug-in glance hold in `DeviceDiffSequencer`'s post queue: a connect
/// batch on one freshly plugged Mac port waits until that port has settled
/// (6.0 s after plug-in, never longer), then posts with the verdict and
/// copy-time lines first. Driven by `ManualClock`, end to end through the
/// sequencer's real diff, queue and compose path.
@MainActor
final class DeviceDiffSequencerPlugInGlanceTests: XCTestCase {
    private final class PostedLog { var entries: [NotificationContent] = [] }
    private final class Box<V> { var value: V; init(_ v: V) { value = v } }

    private let verdict = PlugInGlance.PortVerdict(
        verdict: "Fast data link", copyTime: "≈1.3 min per 100 GB at this link speed")

    private func device(_ id: UInt64, _ name: String = "Samsung T7") -> USBDevice {
        USBDevice(
            id: id, locationID: 0x01_10_00_00, vendorID: 0, productID: 0,
            vendorName: nil, productName: name, serialNumber: nil,
            usbVersion: nil, speedRaw: 3, busPowerMA: nil, currentMA: nil,
            rawProperties: [:]
        )
    }

    /// `pluggedAt`: clock offset of the port plug-in. `occupied`: the port's
    /// live state, read at lookup time. `mapped`: whether devices map to it.
    private func make(
        clock: ManualClock, posted: PostedLog,
        pluggedAt: ManualClock.Instant, occupied: Box<Bool>, mapped: Bool = true
    ) -> DeviceDiffSequencer<ManualClock> {
        let v = verdict
        let s = DeviceDiffSequencer(
            clock: clock,
            currentDevices: { [] },
            currentChargerSources: { [] },
            notifyOnChanges: { true },
            post: { _, content, _ in posted.entries.append(content) },
            plugInGlance: { groups in
                let port = PlugInGlance.portForBatch(groups) { _ in mapped ? "port-1" : nil }
                let age = pluggedAt.duration(to: clock.now)
                let seconds = Double(age.components.seconds) + Double(age.components.attoseconds) / 1e18
                return PlugInGlance.lookup(portKey: port, connectionAge: seconds, occupied: occupied.value) { v }
            },
            launchToken: "test-launch"
        )
        s.didPrimeBaseline = true
        s.knownDevices = [:]
        return s
    }

    func testBatchSettlingAt2sIsHeldUntil6sThenPostsWithLinesFirst() async {
        let clock = ManualClock(), posted = PostedLog()
        let plug = clock.now
        let s = make(clock: clock, posted: posted, pluggedAt: plug, occupied: Box(true))
        await clock.advance(by: .seconds(2))
        s.runNowOrDelayForRecentChargerPost([device(1)])
        await clock.settle()
        XCTAssertTrue(posted.entries.isEmpty, "must wait for the port to settle")

        await clock.advance(by: .milliseconds(3999))
        await clock.settle()
        XCTAssertTrue(posted.entries.isEmpty, "must not post before 6.0 s after plug-in")

        await clock.advance(by: .milliseconds(1))
        await clock.settle()
        XCTAssertEqual(posted.entries.count, 1)
        XCTAssertEqual(posted.entries.first?.title, "Connected: Samsung T7")
        XCTAssertEqual(posted.entries.first?.subtitle, "")
        XCTAssertEqual(posted.entries.first?.body,
                       "Fast data link\n≈1.3 min per 100 GB at this link speed\nSuper Speed (5 Gbps)")
        await clock.advance(by: .seconds(30))
    }

    func testBatchAlreadyPast6sPostsAtOnceWithLines() async {
        let clock = ManualClock(), posted = PostedLog()
        let plug = clock.now
        let s = make(clock: clock, posted: posted, pluggedAt: plug, occupied: Box(true))
        await clock.advance(by: .seconds(7))
        s.runNowOrDelayForRecentChargerPost([device(1)])
        await clock.settle()
        XCTAssertEqual(posted.entries.count, 1, "no added delay past the settle point")
        XCTAssertEqual(posted.entries.first?.body,
                       "Fast data link\n≈1.3 min per 100 GB at this link speed\nSuper Speed (5 Gbps)")
        await clock.advance(by: .seconds(30))
    }

    func testPortEmptiedBeforeSettlePostsTodaysContentAt6s() async {
        let clock = ManualClock(), posted = PostedLog()
        let plug = clock.now
        let occupied = Box(true)
        let s = make(clock: clock, posted: posted, pluggedAt: plug, occupied: occupied)
        await clock.advance(by: .seconds(1))
        s.runNowOrDelayForRecentChargerPost([device(1)])
        await clock.settle()
        occupied.value = false
        await clock.advance(by: .seconds(5))
        await clock.settle()
        XCTAssertEqual(posted.entries.count, 1)
        XCTAssertEqual(posted.entries.first?.body, "Super Speed (5 Gbps)", "no lines when the port emptied")
        await clock.advance(by: .seconds(30))
    }

    func testUnmappableBatchPostsImmediatelyAndUnchanged() async {
        let clock = ManualClock(), posted = PostedLog()
        let plug = clock.now
        let s = make(clock: clock, posted: posted, pluggedAt: plug, occupied: Box(true), mapped: false)
        await clock.advance(by: .seconds(1))
        s.runNowOrDelayForRecentChargerPost([device(1)])
        await clock.settle()
        XCTAssertEqual(posted.entries.map(\.title), ["Connected: Samsung T7"])
        XCTAssertEqual(posted.entries.first?.body, "Super Speed (5 Gbps)")
        await clock.advance(by: .seconds(30))
    }

    func testDisconnectIsNeverHeldOrChanged() async {
        let clock = ManualClock(), posted = PostedLog()
        let plug = clock.now
        let s = make(clock: clock, posted: posted, pluggedAt: plug, occupied: Box(true))
        s.knownDevices = [1: .init(id: 1, locationID: 0x01_10_00_00, name: "Samsung T7")]
        await clock.advance(by: .seconds(1))
        s.runNowOrDelayForRecentChargerPost([])
        await clock.settle()
        XCTAssertEqual(posted.entries.map(\.title), ["Disconnected: Samsung T7"])
        XCTAssertEqual(posted.entries.first?.body, "")
        await clock.advance(by: .seconds(30))
    }

    /// Plan: "a charger-only event: unchanged". Differential: the charger
    /// notification is identical with the glance always ready and with it off.
    func testChargerOnlyEventIsUnchanged() async {
        func chargerPosts(glance: PlugInGlance.Lookup) async -> [NotificationContent] {
            let clock = ManualClock(), posted = PostedLog()
            let src = PowerSource(id: 1, name: "USB-PD", parentPortType: 17, parentPortNumber: 1, options: [],
                                  winning: PowerOption(voltageMV: 20000, maxCurrentMA: 1500, maxPowerMW: 30000))
            let sources = Box<[PowerSource]>([])
            let s = DeviceDiffSequencer(
                clock: clock,
                currentDevices: { [] },
                currentChargerSources: { sources.value },
                notifyOnChanges: { true },
                post: { _, content, _ in posted.entries.append(content) },
                plugInGlance: { _ in glance },
                launchToken: "test-launch"
            )
            s.primeBaseline(devices: [], chargerSources: [])
            sources.value = [src]
            s.diffSources([src])
            await clock.settle()
            await clock.advance(by: .seconds(10))
            await clock.settle()
            await clock.advance(by: .seconds(30))
            return posted.entries
        }
        let off = await chargerPosts(glance: .none)
        let on = await chargerPosts(glance: .ready(verdict))
        XCTAssertFalse(off.isEmpty, "the charger must post something to compare")
        XCTAssertEqual(on.map(\.title), off.map(\.title))
        XCTAssertEqual(on.map(\.subtitle), off.map(\.subtitle))
        XCTAssertEqual(on.map(\.body), off.map(\.body))
    }

    /// Plan: "behind a dock (no session)". A drive appearing behind a dock
    /// plugged in 20 s ago posts at once, unchanged.
    func testDriveBehindOldDockPostsAtOnceUnchanged() async {
        let clock = ManualClock(), posted = PostedLog()
        let plug = clock.now
        await clock.advance(by: .seconds(20))
        let s = make(clock: clock, posted: posted, pluggedAt: plug, occupied: Box(true))
        s.runNowOrDelayForRecentChargerPost([device(1)])
        await clock.settle()
        XCTAssertEqual(posted.entries.map(\.title), ["Connected: Samsung T7"])
        XCTAssertEqual(posted.entries.first?.body, "Super Speed (5 Gbps)")
        await clock.advance(by: .seconds(30))
    }
}

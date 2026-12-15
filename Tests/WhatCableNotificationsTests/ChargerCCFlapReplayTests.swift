import XCTest
@testable import WhatCableNotifications
import WhatCableCore

/// Replays a USB-PD charger plug-in through `DeviceDiffSequencer`'s charger
/// path on `ManualClock`, with the default settle windows.
///
/// A charger drops CC once about 0.68 s after it comes up and is back by about
/// 1.20 s (research/probes/connect-capture-2026-12-15-charger.md). The charger
/// settle is a trailing debounce: every publish restarts the 1.5 s timer, and
/// the reconcile compares against the last announced chargers. So a drop
/// before the first announcement posts nothing, however long it lasts. A false
/// "Disconnected" needs a drop that starts after the first announcement and
/// lasts at least the settle window (S4).
///
/// The fixtures copy the small private ones in `DeviceDiffSequencerTests`
/// rather than widening that file's access.
@MainActor
final class ChargerCCFlapReplayTests: XCTestCase {
    private final class PostedLog {
        var entries: [(NotificationCategory, NotificationContent)] = []
        var titles: [String] { entries.map(\.1.title) }
    }

    private final class MutableBox<Value> {
        var value: Value
        init(_ value: Value) { self.value = value }
    }

    /// Single-port charger with a winning 30 W contract.
    private let charger = PowerSource(
        id: 1, name: "USB-PD",
        parentPortType: 2, parentPortNumber: 1,
        options: [],
        winning: PowerOption(voltageMV: 20000, maxCurrentMA: 1500, maxPowerMW: 30000)
    )

    private var clock: ManualClock!
    private var posted: PostedLog!
    private var sources: MutableBox<[PowerSource]>!
    private var sequencer: DeviceDiffSequencer<ManualClock>!

    override func setUp() async throws {
        clock = ManualClock()
        posted = PostedLog()
        sources = MutableBox([])
        let posted = posted!
        let sources = sources!
        sequencer = DeviceDiffSequencer(
            clock: clock,
            currentDevices: { [] },
            currentChargerSources: { sources.value },
            currentDownstreamTBSwitchIDs: { [] },
            notifyOnChanges: { true },
            post: { category, content, _ in posted.entries.append((category, content)) },
            launchToken: "test-launch"
        )
        // Nothing attached at launch.
        sequencer.primeBaseline(devices: [], chargerSources: [])
    }

    override func tearDown() async throws {
        // Drain every outstanding waiter before the clock goes away, so no
        // continuation is left un-resumed.
        await clock.advance(by: .seconds(60))
        sequencer = nil
        clock = nil
    }

    /// The watcher publishing a new charger set, as `NotificationManager`'s
    /// sink does: the live read and the publish agree.
    private func publish(_ set: [PowerSource]) async {
        sources.value = set
        sequencer.diffSources(set)
        await clock.settle()
    }

    /// Advances the clock in 10 ms steps, so every settle timer fires at its
    /// own instant and each wake is drained before the next step.
    private func advance(ms: Int) async {
        for _ in 0..<(ms / 10) {
            await clock.advance(by: .milliseconds(10))
            await clock.settle()
        }
    }

    /// CC up at 0, down at `dropAt`, back at `dropAt + dropFor` (all in ms).
    private func replayPlugIn(dropAt: Int, dropFor: Int) async {
        await publish([charger])
        await advance(ms: dropAt)
        await publish([])
        await advance(ms: dropFor)
        await publish([charger])
    }

    // MARK: - S1: criteria 1 and 2

    /// The capture's timeline: up 0.00, drop 0.68, back 1.20, then holds.
    /// One "Connected", no "Disconnected". Then a real unplug at 10 s gives
    /// exactly one "Disconnected".
    func testChargerPlugInFlapPostsOneConnectedAndARealUnplugOneDisconnected() async {
        await replayPlugIn(dropAt: 680, dropFor: 520)   // now t = 1.20
        await advance(ms: 8_800)                         // t = 10.00
        XCTAssertEqual(posted.titles, ["Charger Connected"])
        XCTAssertEqual(posted.entries.map(\.0), [.charger])

        await publish([])                                // real unplug, stays gone
        await advance(ms: 1_500)                         // t = 11.50: reconcile
        XCTAssertEqual(posted.titles, ["Charger Connected", "Charger Disconnected"])
        await advance(ms: 5_000)
        XCTAssertEqual(
            posted.titles, ["Charger Connected", "Charger Disconnected"],
            "exactly one Disconnected"
        )
    }

    // MARK: - S2: criterion 3

    /// The drop still starts at 0.68 s but ends at 1.40 s, just inside the
    /// 1.5 s settle.
    func testFlapEndingJustInsideTheSettleStillPostsOneConnected() async {
        await replayPlugIn(dropAt: 680, dropFor: 720)   // back at t = 1.40
        await advance(ms: 10_000)
        XCTAssertEqual(posted.titles, ["Charger Connected"])
    }

    // MARK: - S3 / S4: the real edge (plan decision D2)

    /// A drop before the first announcement posts nothing however long it
    /// lasts: drop at 0.68 s lasting 3 s.
    func testLongDropBeforeTheFirstAnnouncementStillPostsOneConnected() async {
        await replayPlugIn(dropAt: 680, dropFor: 3_000)
        await advance(ms: 10_000)
        XCTAssertEqual(posted.titles, ["Charger Connected"])
    }

    /// Where false posts start: a drop at 2.0 s (after the 1.5 s
    /// announcement) lasting 1.6 s (past the settle) reads as an unplug and a
    /// replug. Documents the edge a slower-flapping charger would cross.
    func testDropAfterTheAnnouncementLongerThanTheSettlePostsDisconnectedThenConnected() async {
        await replayPlugIn(dropAt: 2_000, dropFor: 1_600)
        await advance(ms: 10_000)
        XCTAssertEqual(
            posted.titles,
            ["Charger Connected", "Charger Disconnected", "Charger Connected"]
        )
    }
}

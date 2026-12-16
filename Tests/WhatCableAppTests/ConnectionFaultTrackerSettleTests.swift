import XCTest
import WhatCableCore
@testable import WhatCable

/// Replays a USB-PD charger plug-in through `ConnectionFaultTracker`.
///
/// A charger drops CC once about 0.68 s after it comes up and is back by about
/// 1.20 s (research/probes/connect-capture-2026-12-15-charger.md). The port
/// counters move as if it had been unplugged and plugged back in. The capture
/// did not record the Plug Event Count rise, so these tests model it as +2
/// (the corpus ratio of about two plug events per connection) and +4 (worst
/// case, the whole banner threshold).
///
/// Time is a plain `TimeInterval` fed through the tracker's injected clock. No
/// sleeps.
@MainActor
final class ConnectionFaultTrackerSettleTests: XCTestCase {
    private var t: TimeInterval = 0
    private lazy var tracker = ConnectionFaultTracker(now: { [unowned self] in
        Date(timeIntervalSinceReferenceDate: self.t)
    })

    /// Starting Plug Event Count. Lifetime counters are never zero on a port
    /// that has been used, so the tests start from a realistic non-zero value.
    private let basePlugEvents = 10

    /// USB-C port 1. Only `plugEventCount` and `overcurrentCount` vary.
    private func port(plugEvents: Int, overcurrents: Int = 0) -> AppleHPMInterface {
        AppleHPMInterface(
            id: 1,
            serviceName: "Port-USB-C@1",
            className: "AppleHPMInterfaceType10",
            portDescription: "Port-USB-C@1",
            portTypeDescription: "USB-C",
            portNumber: 1,
            connectionActive: true,
            activeCable: nil,
            opticalCable: nil,
            usbActive: nil,
            superSpeedActive: nil,
            usbModeType: nil,
            usbConnectString: nil,
            transportsSupported: ["CC", "USB2", "USB3"],
            transportsActive: ["CC"],
            transportsProvisioned: [],
            plugOrientation: nil,
            plugEventCount: plugEvents,
            connectionCount: nil,
            overcurrentCount: overcurrents,
            pinConfiguration: [:],
            powerCurrentLimits: [],
            firmwareVersion: nil,
            bootFlagsHex: nil,
            rawProperties: [:]
        )
    }

    private var key: String {
        get throws { try XCTUnwrap(port(plugEvents: 0).portKey, "fixture port must have a port key") }
    }

    /// One tick at time `at`. The port is live unless `live` is false; when not
    /// live it is still present (idle), as the watchers report an empty port.
    @discardableResult
    private func tick(at time: TimeInterval, plugEvents: Int, live: Bool = true) throws -> ConnectionDiagnostic? {
        t = time
        let p = port(plugEvents: plugEvents)
        let k = try key
        tracker.ingest(ports: [p], liveKeys: live ? [k] : [])
        return tracker.diagnostic(for: k)
    }

    /// Ticks at `start`, `start + 1`, ... up to and including `end`.
    private func seconds(from start: TimeInterval, to end: TimeInterval) -> [TimeInterval] {
        stride(from: start, through: end + 1e-9, by: 1).map { $0 }
    }

    // MARK: - Criteria 4, 5, 6: plug-in noise after the first poll

    /// Criterion 4 (and 5: this is the test shown failing on the old code).
    /// First live tick at 0.1 s lands before the drop, the drop adds +4 plug
    /// events by the 1.1 s tick, then steady ticks every second to 60 s.
    func testChargerPlugInNoiseOfFourAfterFirstPollShowsNoBanner() throws {
        try assertNoBannerForPlugInNoise(rise: 4)
    }

    /// Criterion 6: the +2 case.
    func testChargerPlugInNoiseOfTwoAfterFirstPollShowsNoBanner() throws {
        try assertNoBannerForPlugInNoise(rise: 2)
    }

    private func assertNoBannerForPlugInNoise(rise: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        for time in seconds(from: 0.1, to: 60.1) {
            let plugEvents = time < 1 ? basePlugEvents : basePlugEvents + rise
            XCTAssertNil(
                try tick(at: time, plugEvents: plugEvents),
                "no banner expected at t=\(time) for plug-in noise of +\(rise)",
                file: file, line: line
            )
            XCTAssertTrue(tracker.diagnostics.isEmpty, "no diagnostic published at t=\(time)", file: file, line: line)
        }
    }

    // MARK: - Criterion 7: real faults after the window still banner

    func testRealFaultAfterTheWindowStillBannersWithElapsedFromGoingLive() throws {
        for time in seconds(from: 0.1, to: 9.1) {
            XCTAssertNil(try tick(at: time, plugEvents: basePlugEvents), "steady counters, t=\(time)")
        }
        let diagnostic = try XCTUnwrap(
            try tick(at: 10.1, plugEvents: basePlugEvents + 4),
            "+4 plug events after the window must banner"
        )
        XCTAssertEqual(diagnostic.fault, .repeatedConnectionEvents(count: 4))
        // Elapsed is 10.0 s (10.1 - 0.1), which reads as "in the last minute".
        XCTAssertEqual(diagnostic, ConnectionDiagnostic(
            delta: SessionDelta(plugEvents: 4, overcurrents: 0), elapsedSeconds: 10.0, isMagSafe: false
        ))
        XCTAssertTrue(diagnostic.detail.contains("in the last minute"), diagnostic.detail)
    }

    /// Pins that the banner's elapsed time counts from going live, not from
    /// the end of the settle window. At t=90.1 the connection has been live
    /// 90.0 s, which rounds to 2 minutes. Measured from the window's end
    /// (3.1 s) it would be 87.0 s, which rounds to 1 minute.
    func testBannerElapsedCountsFromGoingLiveNotFromTheWindowEnd() throws {
        try tick(at: 0.1, plugEvents: basePlugEvents)
        try tick(at: 1.1, plugEvents: basePlugEvents + 2)
        try tick(at: 3.1, plugEvents: basePlugEvents + 2)
        let diagnostic = try XCTUnwrap(try tick(at: 90.1, plugEvents: basePlugEvents + 6))
        XCTAssertEqual(diagnostic.fault, .repeatedConnectionEvents(count: 4))
        XCTAssertTrue(diagnostic.detail.contains("in the last 2 minutes"), diagnostic.detail)
    }

    // MARK: - Criterion 8: idle resets the window

    func testPortThatGoesIdleGetsAFreshWindowWhenItReturns() throws {
        XCTAssertNil(try tick(at: 0, plugEvents: basePlugEvents))
        XCTAssertNil(try tick(at: 1, plugEvents: basePlugEvents, live: false), "idle port never banners")
        XCTAssertNil(try tick(at: 2, plugEvents: basePlugEvents), "back live: new window starts at 2")
        // +4 and +4 more inside the new window (elapsed 1 and 2): absorbed.
        XCTAssertNil(try tick(at: 3, plugEvents: basePlugEvents + 4), "inside the new window")
        XCTAssertNil(try tick(at: 4, plugEvents: basePlugEvents + 8), "inside the new window")
        XCTAssertNil(try tick(at: 5, plugEvents: basePlugEvents + 8), "steady after the window")
        let diagnostic = try XCTUnwrap(try tick(at: 6, plugEvents: basePlugEvents + 12), "+4 after the window")
        XCTAssertEqual(diagnostic.fault, .repeatedConnectionEvents(count: 4))
        // Elapsed 4.0 s, measured from 2 (not from 0).
        XCTAssertEqual(diagnostic, ConnectionDiagnostic(
            delta: SessionDelta(plugEvents: 4, overcurrents: 0), elapsedSeconds: 4.0, isMagSafe: false
        ))
    }

    // MARK: - D1: change-driven ticks

    /// The tracker is fed from `.onChange(of: portWatcher.ports)`, so after a
    /// charger settles there may be no tick until the next real change. The
    /// first tick past the window can be the fault itself; it must compare
    /// against the last in-window baseline, not become the new baseline.
    func testFirstTickPastTheWindowIsComparedNotAbsorbed() throws {
        XCTAssertNil(try tick(at: 0, plugEvents: basePlugEvents))
        XCTAssertNil(try tick(at: 0.7, plugEvents: basePlugEvents + 2))
        XCTAssertNil(try tick(at: 1.2, plugEvents: basePlugEvents + 2))
        let diagnostic = try XCTUnwrap(
            try tick(at: 600, plugEvents: basePlugEvents + 6),
            "the only tick past the window is a real +4 fault and must banner"
        )
        XCTAssertEqual(diagnostic.fault, .repeatedConnectionEvents(count: 4))
    }

    // MARK: - Property test

    /// SplitMix64: small, seeded, deterministic across runs and platforms.
    private struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// For random tick times and counter rises inside the first 3 s, and steady
    /// counters after: no banner at any tick. Then a rise of 4 or more first
    /// seen after the window banners on that tick, with that count.
    func testPropertyNoiseInsideTheWindowNeverBannersAndRealFaultsAfterItDo() throws {
        var rng = SeededGenerator(state: 0xC0FF_EE15_2026_1215)
        let window = ConnectionFaultTracker.baselineSettleSeconds
        for caseIndex in 0..<200 {
            tracker = ConnectionFaultTracker(now: { [unowned self] in
                Date(timeIntervalSinceReferenceDate: self.t)
            })
            let start = Double.random(in: 0...5, using: &rng)
            var plugEvents = Int.random(in: 0...50, using: &rng)

            // First live tick, then 0 to 6 more ticks inside the window.
            XCTAssertNil(try tick(at: start, plugEvents: plugEvents), "case \(caseIndex): first tick")
            let inWindow = (0..<Int.random(in: 0...6, using: &rng))
                .map { _ in Double.random(in: 0.01..<(window - 0.01), using: &rng) }
                .sorted()
            for offset in inWindow {
                plugEvents += Int.random(in: 0...6, using: &rng)
                XCTAssertNil(
                    try tick(at: start + offset, plugEvents: plugEvents),
                    "case \(caseIndex): noise inside the window at +\(offset)"
                )
            }

            // 0 to 5 steady ticks after the window.
            var last = start + window
            for _ in 0..<Int.random(in: 0...5, using: &rng) {
                last += Double.random(in: 0.01...30, using: &rng)
                XCTAssertNil(
                    try tick(at: last, plugEvents: plugEvents),
                    "case \(caseIndex): steady after the window at \(last - start)"
                )
            }

            // A real fault, first seen after the window.
            let rise = Int.random(in: ConnectionDiagnostic.eventThreshold...12, using: &rng)
            last += Double.random(in: 0.01...300, using: &rng)
            let diagnostic = try tick(at: last, plugEvents: plugEvents + rise)
            XCTAssertEqual(
                diagnostic?.fault, .repeatedConnectionEvents(count: rise),
                "case \(caseIndex): +\(rise) after the window must banner"
            )
        }
    }
}

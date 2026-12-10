import XCTest
@testable import WhatCableNotifications

/// Guards the root cause of the `ManualClock` flake family: every wait the
/// sequencer starts must register on the main actor, where `settle()` can
/// see it. A wait through plain `Clock.sleep(for:)` registers on a
/// background thread instead, can land after `settle()` has returned, and
/// then fires one step late once the test advances the clock.
///
/// Red-proof: change any `clock.sequencerSleep(for:)` in
/// `DeviceDiffSequencer` back to `clock.sleep(for:)`. The settle waits armed
/// below then register off the main thread, every time, not only under load.
/// `ManualClock` also fails any test whose wait registers off the main
/// thread, so every sequencer test guards the waits it arms; this test pins
/// the two settle waits by name.
///
/// Toolchain assumption: the package builds in Swift 5 mode, where a call to
/// the non-isolated `Clock.sleep` leaves the main actor. If the package ever
/// adopts `NonisolatedNonsendingByDefault` (or Swift 6 mode with it), that
/// call would stay on the caller's actor, and this test could no longer
/// fail on a reverted site. Re-check the red-proof after such a change.
@MainActor
final class SequencerClockIsolationTests: XCTestCase {
    func testEverySequencerWaitRegistersOnTheMainActor() async {
        let clock = ManualClock()
        let sequencer = DeviceDiffSequencer(
            clock: clock,
            currentDevices: { [] },
            currentChargerSources: { [] },
            notifyOnChanges: { true },
            post: { _, _, _ in },
            launchToken: "test-launch"
        )
        sequencer.didPrimeBaseline = true

        // Arms the charger settle wait and the device settle wait.
        sequencer.diffSources([])
        sequencer.scheduleDeviceDiff()
        await clock.settle()

        XCTAssertEqual(clock.currentRegistrationGeneration(), 2, "both settle waits must be registered once settle() returns")
        XCTAssertEqual(clock.offMainRegistrations, 0, "a sequencer wait registered off the main actor")

        await clock.advance(by: .seconds(10))
    }
}

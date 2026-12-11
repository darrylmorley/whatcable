import XCTest

/// `advance(by:)` must not return while a task it woke has yet to run past
/// its wait. Before this was enforced, `settle()` stopped as soon as an
/// empty main-actor barrier ran without a new registration; a woken task's
/// own hop to the main actor could arrive after that barrier, so a test
/// asserting right after `advance` passed only by timing. Measured: 18 to
/// 22 such early returns per run of this target, and one CI failure
/// (ChargerCableLabelGraceTests, the banner not yet posted).
final class ManualClockSettleTests: XCTestCase {
    /// Counts woken tasks that have finished their work after the wait.
    private final class Done: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    /// Checked from a nonisolated context, straight after `advance` returns,
    /// with no main-actor hop in between that could hide the gap by luck.
    private nonisolated func advanceThenCountFinished(_ clock: ManualClock, _ done: Done) async -> Int {
        await clock.advance(by: .seconds(1))
        return done.value
    }

    @MainActor
    func testAdvanceReturnsOnlyAfterEveryWokenTaskHasRun() async {
        let trials = 3000
        var early = 0
        for _ in 0..<trials {
            let clock = ManualClock()
            // Two waits, as the sequencer arms (charger and device settle).
            // The work after the wait (a post, in the sequencer) is what a
            // test asserts on, so that is what must have run.
            let done = Done()
            let first = Task { @MainActor in try? await clock.sequencerSleep(for: .seconds(1)); done.add() }
            let second = Task { @MainActor in try? await clock.sequencerSleep(for: .seconds(1)); done.add() }
            await clock.settle()
            // A trial is early when fewer than both woken tasks had finished
            // their post-wait work by the time `advance` returned.
            early += await advanceThenCountFinished(clock, done) < 2 ? 1 : 0
            await first.value
            await second.value
        }
        XCTAssertEqual(early, 0, "advance returned before its woken tasks ran in \(early)/\(trials) trials")
    }
}

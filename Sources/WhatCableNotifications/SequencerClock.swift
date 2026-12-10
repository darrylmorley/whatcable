import Foundation

/// The clock `DeviceDiffSequencer` waits on: a `Clock` with one extra wait,
/// `sequencerSleep(for:)`, that is isolated to the main actor.
///
/// Why it exists: a call to `Clock.sleep(for:)` from a `@MainActor` task runs
/// the clock's sleep on a background thread (the requirement is not
/// isolated, so Swift switches executors before the clock's code runs). For
/// a real clock that changes nothing. For the tests' `ManualClock` it meant
/// the wait registered on a background thread, after the main-actor flush a
/// test uses to wait for it, so under load a timer could register after the
/// test had already moved the clock and fire one step late. Isolating the
/// wait to the main actor keeps registration in the same queue the flush
/// waits on.
///
/// The default implementation is the clock's own `sleep(for:)`, so
/// `ContinuousClock` (the app) behaves exactly as before.
public protocol SequencerClock: Clock where Duration == Swift.Duration {
    @MainActor func sequencerSleep(for duration: Swift.Duration) async throws
}

extension SequencerClock {
    @MainActor public func sequencerSleep(for duration: Swift.Duration) async throws {
        try await sleep(for: duration)
    }
}

extension ContinuousClock: SequencerClock {}

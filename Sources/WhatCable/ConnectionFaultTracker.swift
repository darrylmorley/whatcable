import Foundation
import WhatCableCore

/// Watches each live port's fault counters across one connection and turns
/// rises into `ConnectionDiagnostic` banners for the `PortCard`. This is the
/// stateful half of the mid-session fault banner: `SessionDelta` /
/// `ConnectionDiagnostic` are pure
/// and clock-free in `WhatCableCore`; this object owns the per-port baseline
/// (taken when a port goes live, then moved to each reading for the first
/// `baselineSettleSeconds`) and the clock, and resets when the port goes idle.
/// No persistence: a discarded baseline is gone.
///
/// `@MainActor` because it is observed by SwiftUI and only ever touched from
/// the main run loop's refresh tick. Marking the whole class `@MainActor` is
/// the Swift way of saying "all of this runs on the main thread", which is
/// what an `ObservableObject` driving the UI wants.
@MainActor
final class ConnectionFaultTracker: ObservableObject {
    private struct Baseline {
        let counters: ConnectionCounters
        let start: Date
    }

    /// The current banner per port key. Published so the `PortCard` updates the
    /// moment a fault appears or clears.
    @Published private(set) var diagnostics: [String: ConnectionDiagnostic] = [:]

    /// Plug-in noise window. A USB-PD charger drops CC once about 0.7 s after
    /// attach and is back by about 1.2 s, and the port counters move as if it
    /// had been unplugged (research/probes/connect-capture-2026-12-15-charger.md).
    /// That is one capture: one charger, one Mac. A charger that flaps later
    /// than this window is not covered. Polls can be up to 1 s apart, so that
    /// noise has landed by about 2.2 s.
    /// Until this many seconds after a port goes live, the baseline follows
    /// the counters and no banner is shown. A real fault in this window is
    /// deliberately hidden.
    static let baselineSettleSeconds: TimeInterval = 3

    private var baselines: [String: Baseline] = [:]
    /// Injectable clock so tests can drive elapsed time without sleeping.
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) {
        self.now = now
    }

    /// Fold one refresh tick.
    ///
    /// - Parameters:
    ///   - ports: every port the watchers currently see.
    ///   - liveKeys: the port keys the app considers genuinely connected (its
    ///     authoritative `isPortLive` signal, stricter than the raw
    ///     `connectionActive` flag). A port not in `liveKeys` has its baseline
    ///     discarded, which is the spec's "reset on `connectionActive` false".
    func ingest(ports: [AppleHPMInterface], liveKeys: Set<String>) {
        var nextDiagnostics: [String: ConnectionDiagnostic] = [:]
        var presentKeys: Set<String> = []

        for port in ports {
            guard let key = port.portKey else { continue }
            presentKeys.insert(key)
            let current = ConnectionCounters(port: port)

            guard liveKeys.contains(key) else {
                // Port idle: drop its baseline so the next connection starts
                // clean and two cables never share counter history.
                baselines[key] = nil
                continue
            }

            guard let baseline = baselines[key] else {
                // First live tick for this connection: this reading is the
                // baseline, never itself a fault.
                baselines[key] = Baseline(counters: current, start: now())
                continue
            }

            let elapsed = now().timeIntervalSince(baseline.start)
            guard elapsed >= Self.baselineSettleSeconds else {
                // Still settling: absorb plug-in noise, keep the original start
                // so the banner's "in the last N minutes" still counts from
                // going live. The first tick past the window is compared
                // against the last in-window reading, never absorbed: ticks
                // come only when a port value changes, so that tick can be the
                // first real fault itself.
                baselines[key] = Baseline(counters: current, start: baseline.start)
                continue
            }

            let delta = SessionDelta(baseline: baseline.counters, current: current)
            // Same MagSafe predicate `isPortLive` and `AppleHPMInterface.from`
            // use, so all three agree on what counts as a MagSafe port.
            let isMagSafe = port.portTypeDescription?.hasPrefix("MagSafe") == true
            if let diagnostic = ConnectionDiagnostic(
                delta: delta,
                elapsedSeconds: elapsed,
                isMagSafe: isMagSafe
            ) {
                nextDiagnostics[key] = diagnostic
            }
        }

        // Forget baselines for ports that vanished entirely (an unplug can
        // remove the IOKit node), so the dictionary can't grow without bound.
        baselines = baselines.filter { presentKeys.contains($0.key) }

        // Only republish when the banners actually changed. Between minute
        // boundaries a steady fault produces an identical diagnostic, so this
        // skips the reassignment and the view stays put. When the "in the last
        // N minutes" window does tick over, the detail string changes and we
        // republish on purpose, so the window stays current.
        if nextDiagnostics != diagnostics {
            diagnostics = nextDiagnostics
        }
    }

    func diagnostic(for portKey: String?) -> ConnectionDiagnostic? {
        guard let portKey else { return nil }
        return diagnostics[portKey]
    }
}

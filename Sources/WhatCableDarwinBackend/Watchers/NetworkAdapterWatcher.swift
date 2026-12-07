import Foundation
import Combine
import IOKit
import WhatCableCore
import os.log

/// Live network adapters on a cable (`Kind.isOnCable`) for the Network
/// screen; the Mac's Wi-Fi, virtual machines and internal links are read
/// but not published. Runs only while something
/// observes it: `observe(_:)` starts it, and the last `stopObserving(_:)`
/// stops it, so the menu bar app pays nothing for it otherwise.
///
/// While running it re-reads when an interface appears or goes (IOKit
/// notifications on `IONetworkInterface`) and every 2 s, because link up,
/// link down and a renegotiated speed publish no IOKit notification. Reads
/// run off the main thread; `adapters` is published on main.
@MainActor
public final class NetworkAdapterWatcher: ObservableObject {
    @Published public private(set) var adapters: [NetworkAdapter] = []

    nonisolated private static let log = Logger(subsystem: "uk.whatcable.whatcable", category: "network-adapters")

    private let read: @Sendable () -> [NetworkAdapterReading]
    private let interval: Duration
    private let usesNotifications: Bool

    private var observers: Set<String> = []
    private var notifyPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private var pollTask: Task<Void, Never>?
    private var readInFlight = false
    private var followUpQueued = false
    /// Bumped by `stop()`, so a read that finishes after it is dropped.
    private var runGeneration = 0

    public convenience init() {
        self.init(read: { NetworkAdapterReader.readAll() }, interval: .seconds(2), usesNotifications: true)
    }

    /// Tests inject the read, a short interval, and no IOKit notifications.
    init(read: @escaping @Sendable () -> [NetworkAdapterReading], interval: Duration, usesNotifications: Bool) {
        self.read = read
        self.interval = interval
        self.usesNotifications = usesNotifications
    }

    public var isRunning: Bool { pollTask != nil }

    /// Start watching on behalf of `token` (one per window). Idempotent.
    public func observe(_ token: String) {
        let first = observers.isEmpty
        observers.insert(token)
        if first { start() }
    }

    /// Stop watching on behalf of `token`; the watcher stops when no
    /// observer is left. Never stops it for anyone else.
    public func stopObserving(_ token: String) {
        guard observers.remove(token) != nil, observers.isEmpty else { return }
        stop()
    }

    private func start() {
        if usesNotifications { registerNotifications() }
        refresh()
        let interval = interval
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                self.refresh()
            }
        }
    }

    private func stop() {
        pollTask?.cancel()
        pollTask = nil
        if addedIterator != 0 { IOObjectRelease(addedIterator); addedIterator = 0 }
        if removedIterator != 0 { IOObjectRelease(removedIterator); removedIterator = 0 }
        if let port = notifyPort { IONotificationPortDestroy(port); notifyPort = nil }
        runGeneration += 1
        readInFlight = false
        followUpQueued = false
        adapters = []
    }

    /// Ask for a fresh read. A request while one runs queues one more.
    public func refresh() {
        guard !observers.isEmpty else { return }
        guard !readInFlight else { followUpQueued = true; return }
        readInFlight = true
        let read = self.read
        let generation = runGeneration
        Task { @MainActor [weak self] in
            let readings = await Task.detached(priority: .userInitiated) { read() }.value
            guard let self, generation == self.runGeneration else { return }
            let next = readings.map(NetworkAdapter.init).filter(\.kind.isOnCable)
            if next != self.adapters { self.adapters = next }
            self.readInFlight = false
            if self.followUpQueued {
                self.followUpQueued = false
                self.refresh()
            }
        }
    }

    // MARK: - IOKit notifications

    private func registerNotifications() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, DispatchQueue.main)
        notifyPort = port
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOServiceMatchingCallback = { refcon, iterator in
            guard let refcon else { return }
            let watcher = Unmanaged<NetworkAdapterWatcher>.fromOpaque(refcon).takeUnretainedValue()
            // Drain at once to re-arm the notification; the 2 s poll covers a
            // drain that leaves it deaf.
            if !wcDrainIterator(iterator) { NetworkAdapterWatcher.log.error("network interface notification may not re-arm") }
            Task { @MainActor [weak watcher] in watcher?.refresh() }
        }
        for (type, slot) in [(kIOMatchedNotification, 0), (kIOTerminatedNotification, 1)] {
            var iterator: io_iterator_t = 0
            guard IOServiceAddMatchingNotification(port, type, IOServiceMatching(NetworkAdapterReader.interfaceClass),
                                                   callback, selfPtr, &iterator) == KERN_SUCCESS else { continue }
            // The first drain arms it; the initial set is read by refresh().
            if !wcDrainIterator(iterator) { Self.log.error("network interface notification may not arm; the 2 s poll covers it") }
            if slot == 0 { addedIterator = iterator } else { removedIterator = iterator }
        }
    }
}

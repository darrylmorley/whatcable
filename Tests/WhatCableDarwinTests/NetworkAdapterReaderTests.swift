import Foundation
import Darwin
import Testing
import WhatCableCore
@testable import WhatCableDarwinBackend

@Suite("Network adapter reader")
struct NetworkAdapterReaderTests {

    /// Values printed by clang from the SDK's own `SIOCGIFXMEDIA` and
    /// `SIOCGIFMEDIA` macros (2026-12-07). Swift cannot import them.
    @Test("The media ioctl numbers match the SDK's macros")
    func ioctlNumbers() {
        #expect(NetworkAdapterReader.getExtendedMedia == 0xC02C_6948)
        #expect(NetworkAdapterReader.getMedia == 0xC02C_6938)
    }

    @Test("Every counter lands in its field")
    func countersMap() {
        var d = if_data64()
        d.ifi_ipackets = 1; d.ifi_opackets = 2; d.ifi_ibytes = 5_000_000_000; d.ifi_obytes = 4
        d.ifi_ierrors = 5; d.ifi_oerrors = 6; d.ifi_collisions = 7
        #expect(NetworkAdapterReader.counters(d) == .init(packetsIn: 1, packetsOut: 2, bytesIn: 5_000_000_000, bytesOut: 4,
                                                          errorsIn: 5, errorsOut: 6, collisions: 7))
    }

    /// Live check, off by default: `WC_LIVE_NETWORK=1 swift test --filter
    /// NetworkAdapterReaderTests`. Compares each interface's link state with
    /// `ifconfig`, and its bytes in with `netstat` (read just after, so it
    /// may only be higher, and by little).
    @Test("Live: the reader agrees with ifconfig",
          .enabled(if: ProcessInfo.processInfo.environment["WC_LIVE_NETWORK"] == "1"))
    func liveMatchesIfconfig() throws {
        let readings = NetworkAdapterReader.readAll()
        #expect(!readings.isEmpty)
        var compared = 0
        var countersCompared = 0
        for r in readings {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/sbin/ifconfig")
            p.arguments = ["-v", r.bsdName]
            let pipe = Pipe()
            p.standardOutput = pipe
            try p.run(); p.waitUntilExit()
            let text = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let adapter = NetworkAdapter(r)
            let status = text.split(separator: "\n").first { $0.contains("status:") }.map(String.init) ?? "-"
            let media = text.split(separator: "\n").first { $0.contains("media:") }.map(String.init) ?? "-"
            print("LIVE \(r.bsdName) bytesIn=\(r.counters?.bytesIn ?? 0) pktsOut=\(r.counters?.packetsOut ?? 0) kind=\(adapter.kind) up=\(String(describing: adapter.linkUp)) speed=\(adapter.speed.map { "\($0.bitsPerSecond)" } ?? "-") usb=\(r.usb.map { String(format: "%04x:%04x %@", $0.vendorID, $0.productID, "\($0.linkBitsPerSecond ?? 0)") } ?? "-") | \(status.trimmingCharacters(in: .whitespaces)) | \(media.trimmingCharacters(in: .whitespaces))")
            if let ours = r.counters?.bytesIn, let theirs = Self.netstatBytesIn(r.bsdName) {
                #expect(theirs >= ours && theirs - ours < 50_000_000, "\(r.bsdName): \(ours) vs netstat \(theirs)")
                countersCompared += 1
            }
            if status.contains("status: active") { #expect(adapter.linkUp == true, "\(r.bsdName)"); compared += 1 }
            if status.contains("status: inactive") { #expect(adapter.linkUp == false, "\(r.bsdName)"); compared += 1 }
        }
        #expect(compared > 0)
        #expect(countersCompared > 0)
    }

    static func netstatBytesIn(_ name: String) -> UInt64? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/netstat")
        p.arguments = ["-I", name, "-b", "-n"]
        let pipe = Pipe()
        p.standardOutput = pipe
        guard (try? p.run()) != nil else { return nil }
        p.waitUntilExit()
        let lines = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?.split(separator: "\n") ?? []
        // Header: Name Mtu Network Address Ipkts Ierrs Ibytes ...; the <Link#> row comes first.
        guard lines.count > 1 else { return nil }
        let cols = lines[1].split(separator: " ", omittingEmptySubsequences: true)
        return cols.count > 6 ? UInt64(cols[6]) : nil
    }
}

@MainActor @Suite("Network adapter watcher", .serialized, .timeLimit(.minutes(1)))
struct NetworkAdapterWatcherTests {

    final class FakeRead: @unchecked Sendable {
        let lock = NSLock()
        var calls = 0
        var readings = [NetworkAdapterReading(bsdName: "en12", controllerClass: "IOSkywalkLegacyEthernet",
                                              registryLinkStatus: 3, mediaActive: 0x0010_0030)]
        func read() -> [NetworkAdapterReading] { lock.lock(); defer { lock.unlock() }; calls += 1; return readings }
        var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
    }

    /// Returns once `condition` holds. No stopwatch of its own: the watcher
    /// and this loop both run on the main actor, which the full parallel
    /// suite can keep busy for well over 10 s, so any fixed limit here
    /// fails a correct watcher (2 s failed on 2026-12-07, 10 s on
    /// 2026-12-17). A watcher that never gets there is caught by the
    /// suite's `.timeLimit`.
    func waitFor(_ condition: () -> Bool) async -> Bool {
        while !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    func watcher(_ fake: FakeRead, interval: Duration = .seconds(60)) -> NetworkAdapterWatcher {
        NetworkAdapterWatcher(read: { fake.read() }, interval: interval, usesNotifications: false)
    }

    /// WhatCable shows what is on a cable: the Mac's own Wi-Fi, virtual
    /// machines and internal links are read but never published.
    @Test("Only adapters on a cable are published")
    func onlyCableAdapters() async {
        let fake = FakeRead()
        fake.readings = [
            NetworkAdapterReading(bsdName: "en12", controllerClass: "IOSkywalkLegacyEthernet",
                                  usb: .init(vendorID: 0x0BDA, productID: 0x8153)),
            NetworkAdapterReading(bsdName: "en2", controllerClass: "AppleThunderboltIPPort"),
            NetworkAdapterReading(bsdName: "anri3", controllerClass: "AppleUSBNCM11Data",
                                  interfaceClass: "AppleUSBHostNCMRestrictedEthernetInterface"),
            NetworkAdapterReading(bsdName: "en0", controllerClass: "IO80211Controller"),
            NetworkAdapterReading(bsdName: "vmenet0", controllerClass: "IOUserEthernetController"),
            NetworkAdapterReading(bsdName: "en4", controllerClass: "AppleUSBDeviceNCM11Data"),
        ]
        let w = watcher(fake)
        w.observe("a")
        #expect(await waitFor { !w.adapters.isEmpty })
        #expect(w.adapters.map(\.reading.bsdName) == ["en12", "en2", "anri3"])
        w.stopObserving("a")
    }

    @Test("When nothing is on a cable, a completed read publishes nothing")
    func allFiltered() async {
        let fake = FakeRead()
        fake.readings = [NetworkAdapterReading(bsdName: "en0", controllerClass: "IO80211Controller"),
                         NetworkAdapterReading(bsdName: "vmenet0", controllerClass: "IOUserEthernetController")]
        let w = watcher(fake, interval: .milliseconds(20))
        w.observe("a")
        // Two reads done means the first one's result has been applied.
        #expect(await waitFor { fake.count >= 2 })
        #expect(w.adapters.isEmpty)
        w.stopObserving("a")
    }

    @Test("Nothing is read until someone observes")
    func idleUntilObserved() async {
        let fake = FakeRead()
        let w = watcher(fake)
        w.refresh()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(fake.count == 0)
        #expect(!w.isRunning)
    }

    @Test("Observing reads at once and publishes adapters")
    func observeReads() async {
        let fake = FakeRead()
        let w = watcher(fake)
        w.observe("network-window")
        #expect(w.isRunning)
        #expect(await waitFor { w.adapters.count == 1 })
        #expect(w.adapters.first?.speed?.bitsPerSecond == 1_000_000_000)
        w.stopObserving("network-window")
    }

    @Test("It stops only when the last observer leaves, and clears what it showed")
    func lastObserverStops() async {
        let fake = FakeRead()
        let w = watcher(fake)
        w.observe("a")
        w.observe("b")
        #expect(await waitFor { !w.adapters.isEmpty })
        w.stopObserving("a")
        #expect(w.isRunning, "b still observes")
        w.stopObserving("unknown")
        #expect(w.isRunning)
        w.stopObserving("b")
        #expect(!w.isRunning)
        #expect(w.adapters.isEmpty)
    }

    @Test("It keeps reading on its interval while observed")
    func polls() async {
        let fake = FakeRead()
        let w = watcher(fake, interval: .milliseconds(20))
        w.observe("a")
        #expect(await waitFor { fake.count >= 3 })
        w.stopObserving("a")
        let after = fake.count
        try? await Task.sleep(for: .milliseconds(100))
        #expect(fake.count <= after + 1, "no reads once stopped (one may already be running)")
    }

    @Test("A read that finishes after stop is dropped")
    func staleReadDropped() async {
        let fake = FakeRead()
        let gate = DispatchSemaphore(value: 0)
        let w = NetworkAdapterWatcher(read: { gate.wait(); return fake.read() }, interval: .seconds(60), usesNotifications: false)
        w.observe("a")
        w.stopObserving("a")
        gate.signal()
        try? await Task.sleep(for: .milliseconds(100))
        #expect(w.adapters.isEmpty)
    }
}

@Suite("Network adapters: live port join")
struct NetworkAdapterLivePortJoinTests {
    /// Off by default: `WC_LIVE_NETWORK=1 swift test --filter
    /// NetworkAdapterLivePortJoinTests`. Prints each adapter on a cable and
    /// the port it joins, for comparison with `whatcable --json`.
    @Test("Live: each adapter on a cable joins a port",
          .enabled(if: ProcessInfo.processInfo.environment["WC_LIVE_NETWORK"] == "1"))
    func liveJoin() async throws {
        let snapshot = try await DarwinSnapshotProvider().snapshot()
        let context = CableSnapshotContext(snapshot: snapshot)
        let claims = NetworkAdapterPortJoin.claims(from: context)
        // The screen builds claims from the watchers' values, not a snapshot:
        // both builders must agree on the same registry.
        #expect(NetworkAdapterPortJoin.claims(ports: snapshot.ports, devices: snapshot.usbDevices,
                                              thunderboltSwitches: snapshot.thunderboltSwitches) == claims)
        let adapters = NetworkAdapterReader.readAll().map(NetworkAdapter.init).filter(\.kind.isOnCable)
        #expect(!adapters.isEmpty)
        var checked = 0
        for adapter in adapters {
            let portID = NetworkAdapterPortJoin.portID(for: adapter, claims: claims)
            // Only what the join places: an adapter on USB, or Thunderbolt
            // networking. Built-in Ethernet (Mac mini, Studio) and PCIe in a
            // dock have no port to join, by design.
            let joinable = adapter.reading.usb?.registryEntryID != nil || adapter.kind == .thunderboltNetworking
            if adapter.linkUp == true, joinable {
                checked += 1
                #expect(portID != nil, "\(adapter.reading.bsdName) is up on a cable but joined no port")
            }
            let port = snapshot.ports.first { $0.id == portID }
            print("JOIN \(adapter.reading.bsdName) kind=\(adapter.kind) up=\(String(describing: adapter.linkUp)) root=\(adapter.reading.thunderboltRootName ?? "-") usbID=\(adapter.reading.usb?.registryEntryID.map { String($0, radix: 16) } ?? "-") -> \(port?.serviceName ?? "no port")")
        }
        #expect(checked > 0, "no live USB or Thunderbolt network adapter to check the join against")
        // A Realtek RTL8153 (0BDA:8153), if one is plugged in: its chip's top
        // speed, the real driver, and never the driver's 2.5G/5G media list.
        for adapter in adapters where adapter.reading.usb?.vendorID == 0x0BDA && adapter.reading.usb?.productID == 0x8153 {
            #expect(EthernetChips.topSpeed(of: adapter.reading)?.bitsPerSecond == 1_000_000_000)
            #expect(adapter.reading.driverName == "AppleUserECM")
            #expect(adapter.reading.isBuiltIn == false)
            #expect(adapter.reading.readAt != nil)
            if adapter.speed?.bitsPerSecond == 1_000_000_000 {
                #expect(NetworkVerdict.evaluate(adapter) == .atTopSpeed(bitsPerSecond: 1_000_000_000))
            }
            print("CHIP \(adapter.reading.bsdName) top=\(String(describing: EthernetChips.topSpeed(of: adapter.reading))) driver=\(adapter.reading.driverName ?? "-") verdict=\(String(describing: NetworkVerdict.evaluate(adapter)))")
        }
        for claim in claims { print("CLAIM port=\(snapshot.ports.first { $0.id == claim.portID }?.serviceName ?? "?") root=\(claim.thunderboltRootName ?? "-") devices=\(claim.deviceIDs.count)") }
    }
}

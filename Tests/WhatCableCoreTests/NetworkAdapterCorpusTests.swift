import Foundation
import Testing
@testable import WhatCableCore

/// Corpus-replay sweep for the network adapter model for the Network screen, over every
/// format 1 registry snapshot in `research-data/runs`. Each network
/// controller (an entry with `IOLinkStatus`) becomes a `NetworkAdapterReading`
/// built from the registry alone: its class, its interface child's BSD name
/// and class, `IOLinkSpeed`, `IOLinkStatus`, `IOActiveMedium`, and the
/// nearest USB device above it (`idVendor`, `idProduct`, `UsbLinkSpeed`).
///
/// What it holds, on real machines:
/// - every Realtek or ASIX USB adapter is Ethernet, and every Apple USB device
///   (bar Apple's own USB Ethernet Adapter, 05AC:1402) is not;
/// - the Mac's internal links, virtual machine interfaces and Wi-Fi are never
///   Ethernet;
/// - the media decoder agrees with each Ethernet driver: where
///   `IOActiveMedium` decodes and `IOLinkSpeed` is not 0, they name the same
///   speed (two fields the driver writes separately), and every Ethernet
///   driver writes `IOLinkSpeed` in bits per second (the Mac's internal links
///   write megabits per second, pinned separately);
/// - no adapter whose speed is unknown gets a verdict.
///
/// The data folder is private and absent on a fresh clone, so the non-empty
/// guards arm only when runs are present.
@Suite("Network adapters: corpus sweep")
struct NetworkAdapterCorpusTests {

    struct Found {
        var reading: NetworkAdapterReading
        var activeMediumWord: UInt32?
        var run: String
    }

    /// Every network controller in one snapshot, as a reading.
    static func readings(in snapshot: RegistrySnapshot, run: String) -> [Found] {
        var parentOf: [UInt64: UInt64] = [:]
        for link in snapshot.links where link.plane == "IOService" && parentOf[link.id] == nil {
            if let parent = link.parent { parentOf[link.id] = parent }
        }
        var out: [Found] = []
        for entry in snapshot.entries.values.sorted(by: { $0.id < $1.id }) {
            let p = entry.properties
            guard let status = p["IOLinkStatus"]?.unsigned, let cls = entry.className else { continue }
            var bsdName: String?
            var interfaceClass: String?
            for child in snapshot.children(of: entry.id, in: "IOService") {
                if let child = snapshot.entries[child], case let .string(name)? = child.properties["BSD Name"] {
                    bsdName = name
                    interfaceClass = child.className
                    break
                }
            }
            var usb: NetworkAdapterReading.USBLink?
            var cursor = parentOf[entry.id]
            var steps = 0
            while let id = cursor, steps < 64, usb == nil {
                if let e = snapshot.entries[id], let speed = e.properties["UsbLinkSpeed"]?.unsigned {
                    var name: String?
                    if case let .string(n)? = e.properties["USB Product Name"] { name = n }
                    usb = .init(vendorID: Int(e.properties["idVendor"]?.unsigned ?? 0),
                                productID: Int(e.properties["idProduct"]?.unsigned ?? 0),
                                productName: name, linkBitsPerSecond: speed)
                }
                cursor = parentOf[id]
                steps += 1
            }
            var word: UInt32?
            if case let .string(text)? = p["IOActiveMedium"], !text.isEmpty { word = UInt32(text, radix: 16) }
            let reading = NetworkAdapterReading(
                bsdName: bsdName ?? "", controllerClass: cls, interfaceClass: interfaceClass,
                registryLinkSpeed: p["IOLinkSpeed"]?.unsigned, registryLinkStatus: UInt32(truncatingIfNeeded: status),
                mediaActive: word, usb: usb)
            out.append(Found(reading: reading, activeMediumWord: word, run: run))
        }
        return out
    }

    static let all: [Found] = {
        SnapshotCorpus.allRuns().flatMap { run -> [Found] in
            guard let file = try? SnapshotCorpus.load(run: run, probe: "50_registry_snapshot"),
                  let snapshot = try? RegistrySnapshot(file) else { return [] }
            return readings(in: snapshot, run: run.lastPathComponent)
        }
    }()

    @Test("USB adapters and Apple devices are sorted by maker")
    func usbMakers() {
        var ethernet = 0
        var apple = 0
        for found in Self.all {
            guard let usb = found.reading.usb else { continue }
            let kind = NetworkAdapter.kind(of: found.reading)
            if usb.vendorID == 0x0BDA || usb.vendorID == 0x0B95 {
                ethernet += 1
                #expect(kind == .ethernet, "\(found.run) \(found.reading.controllerClass) \(usb.productName ?? "")")
            }
            if usb.vendorID == 0x05AC && usb.productID != 0x1402 {
                apple += 1
                #expect(kind != .ethernet, "\(found.run) \(found.reading.controllerClass) \(usb.productName ?? "")")
            }
        }
        if !SnapshotCorpus.allRuns().isEmpty {
            #expect(ethernet > 0, "no Realtek or ASIX adapter found: the sweep read nothing")
            #expect(apple > 0, "no Apple USB device found: the sweep read nothing")
        }
    }

    @Test("Internal links, virtual machines and Wi-Fi are never Ethernet")
    func notEthernet() {
        var checked = 0
        for found in Self.all {
            let r = found.reading
            let internalLink = r.controllerClass.hasPrefix("AppleUSBDeviceNCM")
            let vm = r.controllerClass == "IOUserEthernetController" || r.bsdName.hasPrefix("vmenet")
            let wifi = r.controllerClass.hasPrefix("IO80211") || r.controllerClass.hasPrefix("AppleBCMWLAN")
            guard internalLink || vm || wifi else { continue }
            checked += 1
            #expect(NetworkAdapter.kind(of: r) != .ethernet, "\(found.run) \(r.controllerClass) \(r.bsdName)")
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(checked > 0) }
    }

    @Test("The media decoder agrees with each Ethernet driver's own link speed")
    func decoderAgreesWithDriver() {
        var compared = 0
        for found in Self.all where NetworkAdapter.kind(of: found.reading) == .ethernet {
            guard let word = found.activeMediumWord, let media = EthernetMedia.decode(word),
                  let registry = found.reading.registryLinkSpeed, registry > 0 else { continue }
            compared += 1
            #expect(media.bitsPerSecond == registry,
                    "\(found.run) \(found.reading.controllerClass): \(String(word, radix: 16)) vs \(registry)")
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(compared > 0, "no Ethernet adapter had both a media word and a speed") }
    }

    /// The registry fallback in `NetworkLinkSpeed.resolve` reads `IOLinkSpeed`
    /// as bits per second. Every Ethernet adapter in the corpus writes it so:
    /// no non-zero value below 10 Mb/s, the slowest Ethernet there is.
    @Test("Every Ethernet driver writes IOLinkSpeed in bits per second")
    func ethernetSpeedUnits() {
        var checked = 0
        for found in Self.all where NetworkAdapter.kind(of: found.reading) == .ethernet {
            guard let registry = found.reading.registryLinkSpeed, registry > 0 else { continue }
            checked += 1
            #expect(registry >= 10_000_000, "\(found.run) \(found.reading.controllerClass): \(registry)")
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(checked > 0) }
    }

    /// Why the cross-check above is limited to Ethernet: the Mac's internal
    /// USB device links (`AppleUSBDeviceNCM*`) write `IOLinkSpeed` 100 with a
    /// 100BaseTX media word, so their unit is megabits per second (21 of 21
    /// such entries with both, 2026-12-07). They are never shown as adapters.
    @Test("The Mac's internal links write IOLinkSpeed in megabits per second")
    func internalLinkUnits() {
        var checked = 0
        for found in Self.all where NetworkAdapter.kind(of: found.reading) == .internalLink {
            guard let word = found.activeMediumWord, let media = EthernetMedia.decode(word),
                  let registry = found.reading.registryLinkSpeed, registry > 0 else { continue }
            checked += 1
            #expect(registry * 1_000_000 == media.bitsPerSecond, "\(found.run) \(found.reading.controllerClass): \(registry)")
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(checked > 0) }
    }

    @Test("No adapter with an unknown speed gets a verdict")
    func noVerdictWithoutSpeed() {
        var unknown = 0
        for found in Self.all {
            let adapter = NetworkAdapter(found.reading)
            guard adapter.speed == nil else { continue }
            unknown += 1
            #expect(NetworkBottleneck.evaluate(adapter) == nil, "\(found.run) \(found.reading.controllerClass)")
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(unknown > 0) }
    }
}

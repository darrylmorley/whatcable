import Foundation
import Testing
@testable import WhatCableCore

/// Corpus-replay sweep for the network adapter model for the Network screen, over every
/// format 1 registry snapshot in `research-data/runs`. Each network
/// controller (an entry with `IOLinkStatus`) is handed to the app's own
/// parser, `NetworkAdapterReading.init(registry:)`, with the nodes the live
/// reader copies: the controller, its interface child (BSD name), and the
/// nearest USB device above it.
///
/// What it holds, on real machines:
/// - every Realtek or ASIX USB adapter is Ethernet, and every Apple USB device
///   (bar Apple's own USB Ethernet Adapter, 05AC:1402) is not;
/// - the Mac's internal links, virtual machine interfaces and Wi-Fi are never
///   Ethernet;
/// - the parser keeps every controller that has a BSD name;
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
        /// Every `acioN` root the run's snapshot names.
        var acioRoots: Set<String> = []
    }

    /// A recorded value as IOKit would hand it over: numbers as `NSNumber`,
    /// strings as `String`. Other types are not read by the parser.
    static func live(_ value: TypedValue?) -> Any? {
        switch value {
        case let .string(text)?: return text
        case .int?: return value?.unsigned.map { NSNumber(value: $0) }
        case let .bool(flag)?: return NSNumber(value: flag)
        case let .data(bytes, _)?: return bytes
        default: return nil
        }
    }

    static func dictionary(_ properties: TypedValue, keys: [String]) -> [String: Any] {
        var out: [String: Any] = [:]
        for key in keys { if let v = live(properties[key]) { out[key] = v } }
        return out
    }

    /// Every network controller in one snapshot, run through the app's own
    /// parser (`NetworkAdapterReading.init(registry:)`).
    /// Also returns how many controllers have a named interface child,
    /// counted without the parser, so a parser that drops one is caught.
    static func readings(in snapshot: RegistrySnapshot, run: String) -> (found: [Found], named: Int) {
        var parentOf: [UInt64: UInt64] = [:]
        var nameOf: [UInt64: String] = [:]
        for link in snapshot.links where link.plane == "IOService" && parentOf[link.id] == nil {
            if let parent = link.parent { parentOf[link.id] = parent }
            if let name = link.name { nameOf[link.id] = name }
        }
        var out: [Found] = []
        var named = 0
        for entry in snapshot.entries.values.sorted(by: { $0.id < $1.id }) {
            let p = entry.properties
            guard p["IOLinkStatus"]?.unsigned != nil, let cls = entry.className else { continue }
            if snapshot.children(of: entry.id, in: "IOService").contains(where: {
                if case let .string(name)? = snapshot.entries[$0]?.properties["BSD Name"] { return !name.isEmpty }
                return false
            }) { named += 1 }
            var interfaceClass: String?
            var interface: [String: Any] = [:]
            for child in snapshot.children(of: entry.id, in: "IOService") {
                if let child = snapshot.entries[child], case .string? = child.properties["BSD Name"] {
                    interfaceClass = child.className
                    interface = dictionary(child.properties, keys: NetworkRegistryNodes.interfaceKeys)
                    break
                }
            }
            var usbDevice: [String: Any]?
            var usbDeviceEntryID: UInt64?
            var acioRoot: String?
            var hops = 0
            var up = parentOf[entry.id]
            while let id = up, hops < 32, acioRoot == nil {
                if let name = nameOf[id], Self.isAcioRoot(name) { acioRoot = name }
                up = parentOf[id]
                hops += 1
            }
            var pcieRoot: String?
            hops = 0
            up = parentOf[entry.id]
            while let id = up, hops < 32, pcieRoot == nil {
                if let name = nameOf[id], Self.isRoot(name, prefix: "apciec") { pcieRoot = name }
                up = parentOf[id]
                hops += 1
            }
            var pciDevice: [String: Any]?
            hops = 0
            up = parentOf[entry.id]
            while let id = up, hops < 8, pciDevice == nil {
                if let e = snapshot.entries[id],
                   NetworkAdapterReading.pciWord(live(e.properties[NetworkRegistryNodes.pciClassKey]))
                    == NetworkRegistryNodes.pciEthernetClass {
                    pciDevice = dictionary(e.properties, keys: NetworkRegistryNodes.pciDeviceKeys)
                }
                up = parentOf[id]
                hops += 1
            }
            let driver = parentOf[entry.id].flatMap { snapshot.entries[$0] }
                .map { dictionary($0.properties, keys: NetworkRegistryNodes.driverKeys) }
            var cursor = parentOf[entry.id]
            var steps = 0
            while let id = cursor, steps < 64 {
                if let e = snapshot.entries[id], e.properties["UsbLinkSpeed"]?.unsigned != nil {
                    usbDevice = dictionary(e.properties, keys: NetworkRegistryNodes.usbDeviceKeys)
                    usbDeviceEntryID = id
                    break
                }
                cursor = parentOf[id]
                steps += 1
            }
            let nodes = NetworkRegistryNodes(
                controllerClass: cls,
                controller: dictionary(p, keys: NetworkRegistryNodes.controllerKeys),
                interfaceClass: interfaceClass, interface: interface, usbDevice: usbDevice,
                usbDeviceEntryID: usbDeviceEntryID, thunderboltRootName: acioRoot,
                pcieTunnelRootName: usbDevice == nil ? pcieRoot : nil, driver: driver,
                pciDevice: usbDevice == nil ? pciDevice : nil, controllerEntryID: entry.id)
            guard let reading = NetworkAdapterReading(registry: nodes) else { continue }
            var word: UInt32?
            if case let .string(text)? = p["IOActiveMedium"], !text.isEmpty { word = UInt32(text, radix: 16) }
            out.append(Found(reading: reading, activeMediumWord: word, run: run,
                             acioRoots: Set(nameOf.values.filter { Self.isAcioRoot($0) })))
        }
        return (out, named)
    }

    static let swept: (found: [Found], named: Int) = {
        var found: [Found] = []
        var named = 0
        for run in SnapshotCorpus.allRuns() {
            guard let file = try? SnapshotCorpus.load(run: run, probe: "50_registry_snapshot"),
                  let snapshot = try? RegistrySnapshot(file) else { continue }
            let one = readings(in: snapshot, run: run.lastPathComponent)
            found += one.found
            named += one.named
        }
        return (found, named)
    }()

    static var all: [Found] { swept.found }

    /// `acio` plus digits only, as the backend's `RegistryRootNaming` checks.
    static func isAcioRoot(_ name: String) -> Bool { isRoot(name, prefix: "acio") }

    static func isRoot(_ name: String, prefix: String) -> Bool {
        name.hasPrefix(prefix) && name.count > prefix.count
            && name.dropFirst(prefix.count).allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// The Thunderbolt join needs the `acioN` root above each Thunderbolt IP
    /// port, found within the reader's 32-hop bound.
    @Test("Every Thunderbolt IP port hangs under an acioN root within 32 hops")
    func thunderboltRoots() {
        var checked = 0
        for found in Self.all where found.reading.controllerClass == "AppleThunderboltIPPort" {
            checked += 1
            #expect(found.reading.thunderboltRootName != nil, "\(found.run) \(found.reading.bsdName)")
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(checked > 0, "no Thunderbolt IP port in the corpus") }
    }

    @Test("The parser keeps every controller that has a named interface")
    func parserKeepsNamedControllers() {
        #expect(Self.swept.found.count == Self.swept.named)
        if !SnapshotCorpus.allRuns().isEmpty { #expect(Self.swept.named > 0) }
    }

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
            guard adapter.speed == nil, adapter.linkUp != false else { continue }
            unknown += 1
            #expect(NetworkVerdict.evaluate(adapter) == nil, "\(found.run) \(found.reading.controllerClass)")
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(unknown > 0) }
    }

    // MARK: - Ethernet in a Thunderbolt dock (PCIe)

    static var dockEthernet: [Found] {
        all.filter { $0.reading.usb == nil && $0.reading.pcieTunnelRootName != nil && $0.reading.pci != nil }
    }

    @Test("Every dock PCIe Ethernet controller has its IDs, a known chip and an apciecN with a matching acioN")
    func dockEthernetJoins() {
        let docks = Self.dockEthernet
        for found in docks {
            let reading = found.reading
            #expect(EthernetChips.topSpeed(of: reading)?.source == .chip, "\(found.run) \(String(describing: reading.pci))")
            // The join maps apciecN to acioN by digit: the snapshot must name
            // that acioN, so a port's host switch can sit under it.
            let acio = found.acioRoots.first {
                ThunderboltTopology.apciecRootName(fromAcioRootName: $0) == reading.pcieTunnelRootName
            }
            #expect(acio != nil, "\(found.run) \(reading.pcieTunnelRootName ?? "-")")
            #expect(NetworkAdapter(reading).kind == .ethernet)
        }
        // 6 of 150 format 1 runs on 2026-12-08.
        if !SnapshotCorpus.allRuns().isEmpty { #expect(docks.count >= 6, "found \(docks.count)") }
    }

    @Test("Ethernet built into the Mac has no PCIe tunnel root, so it joins no port")
    func builtInHasNoTunnel() {
        var checked = 0
        for found in Self.all where found.reading.isBuiltIn == true && NetworkAdapter(found.reading).kind == .ethernet {
            checked += 1
            #expect(found.reading.pcieTunnelRootName == nil, "\(found.run) \(found.reading.bsdName)")
            #expect(found.reading.usb == nil)
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(checked > 0) }
    }

    @Test("Every USB Ethernet chip in the table agrees with the speeds its name spells out")
    func chipTableAgreesWithNames() {
        var compared = 0
        for found in Self.all where NetworkAdapter(found.reading).kind == .ethernet {
            guard let usb = found.reading.usb, let name = usb.productName,
                  let byName = EthernetChips.productNameSpeed(name),
                  let top = EthernetChips.topSpeed(of: found.reading), top.source == .chip else { continue }
            compared += 1
            #expect(top.bitsPerSecond == byName, "\(found.run) \(name)")
        }
        if !SnapshotCorpus.allRuns().isEmpty { #expect(compared > 0) }
    }
}

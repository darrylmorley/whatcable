import Foundation
import SQLite3
import Testing
@testable import WhatCableCore

/// Exports cable VDO test vectors for WhatCable for Linux's differential test.
///
/// Each vector is a raw Cable VDO, decoded as passive and as active by
/// `PDVDO.decodeCableVDO`, with the fields the Linux decoder must reproduce.
/// The Linux repo vendors the output as `data/vdo-vectors.json`.
///
/// Does nothing unless `WC_EXPORT_VECTORS` is set to an output path, so a
/// normal `swift test` run writes no files. `scripts/export-linux-data` sets it
/// (and `WC_EXPORT_DATA_VERSION`) and then normalises the JSON formatting.
@Suite("Linux vector export")
struct LinuxVectorExportTests {

    private static let repoRoot: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()   // WhatCableCoreTests
        .deletingLastPathComponent()   // Tests
        .deletingLastPathComponent()   // repo root

    /// Warning code names shared with the Linux decoder. The associated
    /// values are deliberately dropped: the raw VDO already carries them.
    static func code(_ w: PDVDO.DecodeWarning) -> String {
        switch w {
        case .reservedSpeedEncoding: return "reservedSpeedEncoding"
        case .reservedCurrentEncoding: return "reservedCurrentEncoding"
        case .reservedCableLatencyEncoding: return "reservedCableLatencyEncoding"
        case .invalidVDOVersion: return "invalidVDOVersion"
        case .invalidCableTermination: return "invalidCableTermination"
        case .eprClaimedWithLowMaxVoltage: return "eprClaimedWithLowMaxVoltage"
        }
    }

    /// Distinct non-zero cable VDOs from the bundled cable DB (real cables).
    static func corpusVDOs() -> [UInt32] {
        let path = repoRoot.appendingPathComponent("Sources/WhatCableCore/Resources/whatcable.db").path
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_close(db) }
        var stmt: OpaquePointer?
        let sql = "SELECT DISTINCT cable_vdo FROM cables WHERE cable_vdo != 0 ORDER BY cable_vdo"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        var out: [UInt32] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(UInt32(truncatingIfNeeded: sqlite3_column_int64(stmt, 0)))
        }
        return out
    }

    /// A deterministic spread of raw VDOs: one-field sweeps around valid
    /// passive and active bases (covering every reserved and invalid
    /// encoding), EPR/voltage combinations, edge values, fixed-seed random
    /// words, and every real VDO in the cable DB.
    static func rawVDOs() -> [UInt32] {
        // Valid bases: passive 40 Gbps / 5 A / 50 V / EPR / ~10 ns, and the
        // same as an active v1.3 cable with both ends active.
        let passiveBase: UInt32 = 3 | (2 << 5) | (3 << 9) | (1 << 13) | (1 << 17) | (2 << 18)
        let activeBase: UInt32 = (passiveBase & ~(UInt32(0b11) << 11)) | (3 << 11) | (3 << 21)
        func set(_ base: UInt32, _ shift: UInt32, _ width: UInt32, _ value: UInt32) -> UInt32 {
            let mask = ((UInt32(1) << width) - 1) << shift
            return (base & ~mask) | ((value << shift) & mask)
        }
        var out: [UInt32] = [0, 0xFFFF_FFFF, 1, 0x8000_0000]
        for base in [passiveBase, activeBase] {
            out.append(base)
            for v in 0..<8 { out.append(set(base, 0, 3, UInt32(v))) }      // speed
            for v in 0..<4 { out.append(set(base, 3, 2, UInt32(v))) }      // bits 4..3 (SOP''/VBUS through)
            for v in 0..<4 { out.append(set(base, 5, 2, UInt32(v))) }      // current
            for v in 0..<4 { out.append(set(base, 9, 2, UInt32(v))) }      // max VBUS voltage
            for v in 0..<4 { out.append(set(base, 11, 2, UInt32(v))) }     // termination
            for v in 0..<16 { out.append(set(base, 13, 4, UInt32(v))) }    // latency
            for v in 0..<4 { out.append(set(base, 18, 2, UInt32(v))) }     // plug type
            for v in 0..<8 { out.append(set(base, 21, 3, UInt32(v))) }     // VDO version
            for v in 0..<4 {                                                // EPR off, each voltage
                out.append(set(set(base, 17, 1, 0), 9, 2, UInt32(v)))
            }
            for v in 0..<16 { out.append(set(base, 24, 4, UInt32(v))) }    // HW/FW version nibbles
        }
        // Fixed-seed LCG (Numerical Recipes constants): stable across runs.
        var seed: UInt32 = 0x5743_4C58  // "WCLX"
        for _ in 0..<200 {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            out.append(seed)
        }
        out.append(contentsOf: corpusVDOs())
        var seen = Set<UInt32>()
        return out.filter { seen.insert($0).inserted }
    }

    static func vector(_ raw: UInt32, active: Bool) -> [String: Any] {
        let v = PDVDO.decodeCableVDO(raw, isActive: active)
        return [
            "raw": Int(raw),
            "active": active,
            "speed": v.reportSpeedLabel,
            "current": v.current.reportLabel,
            "maxV": v.maxVolts,
            "maxW": v.maxWatts,
            "latencyNs": v.latencyNanoseconds.map { $0 as Any } ?? NSNull(),
            "epr": v.eprCapable,
            "warnings": v.decodeWarnings.map(code),
        ]
    }

    @Test("writes vdo-vectors.json when WC_EXPORT_VECTORS is set")
    func export() throws {
        let corpus = Self.corpusVDOs()
        #expect(!corpus.isEmpty, "cable DB has no VDOs: the export would miss real cables")

        guard let outPath = ProcessInfo.processInfo.environment["WC_EXPORT_VECTORS"], !outPath.isEmpty else {
            return
        }
        let dataVersion = ProcessInfo.processInfo.environment["WC_EXPORT_DATA_VERSION"] ?? "unversioned"
        var vectors: [[String: Any]] = []
        for raw in Self.rawVDOs() {
            vectors.append(Self.vector(raw, active: false))
            vectors.append(Self.vector(raw, active: true))
        }
        let doc: [String: Any] = ["schemaVersion": 1, "dataVersion": dataVersion, "vectors": vectors]
        let data = try JSONSerialization.data(withJSONObject: doc, options: [.sortedKeys])
        try data.write(to: URL(fileURLWithPath: outPath))
    }

    @Test("every warning code appears in the vector set")
    func coverage() {
        var codes = Set<String>()
        for raw in Self.rawVDOs() {
            for active in [false, true] {
                codes.formUnion(PDVDO.decodeCableVDO(raw, isActive: active).decodeWarnings.map(Self.code))
            }
        }
        #expect(codes == [
            "reservedSpeedEncoding", "reservedCurrentEncoding", "reservedCableLatencyEncoding",
            "invalidVDOVersion", "invalidCableTermination", "eprClaimedWithLowMaxVoltage",
        ])
    }
}

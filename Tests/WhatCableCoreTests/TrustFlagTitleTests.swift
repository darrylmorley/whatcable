import Testing
@testable import WhatCableCore

/// Trust-flag titles are bold box titles, so their English values are title
/// case even with a subject and verb, and a hyphenated word capitalises both
/// parts ("E-Marker"). Short words stay lower case unless first ("a", "an",
/// "the", "at", "by", "in", "of", "on", "to", "up", "via", "as", "and", "or",
/// "for", "nor"); every other word, including "Is", "But" and "Not", is
/// capitalised. They also reach `--json` as `trustFlags[].title`, so a
/// change here is a visible output change.
struct TrustFlagTitleTests {
    /// Exhaustive: a new TrustFlag case does not compile until it has an
    /// expected title here. Swift cannot list cases that carry values, so a
    /// new case also needs a sample in `flags` below and the count bumped.
    private func expectedTitle(_ flag: TrustFlag) -> String {
        switch flag {
        case .zeroVendorID: return "E-Marker Reports No Vendor Identity"
        case .eMarkerVIDBlankRegisteredPartner: return "E-Marker Vendor ID Is Blank, But the Cable Is Identified at the Connector"
        case .reservedSpeedEncoding: return "E-Marker Uses a Reserved Data-Speed Value"
        case .reservedCurrentEncoding: return "E-Marker Uses a Reserved Current-Rating Value"
        case .reservedCableLatencyEncoding: return "E-Marker Uses a Reserved Cable-Latency Value"
        case .vidNotInUSBIFList: return "Vendor ID Isn't in USB-IF's Published List"
        case .vidCommunityKnownNotUSBIF: return "Vendor Is Recognised But Not in WhatCable's Bundled USB-IF List"
        case .invalidVDOVersion: return "E-Marker Uses an Invalid VDO Version"
        case .invalidCableTermination: return "E-Marker Uses an Invalid Cable-Termination Value"
        case .eprClaimedWithLowMaxVoltage: return "E-Marker Claims EPR Support But Reports Only 20V Max VBUS"
        }
    }

    @Test("Every trust-flag title's English text")
    func titles() {
        let flags: [TrustFlag] = [
            .zeroVendorID(corroborated: false), .zeroVendorID(corroborated: true),
            .eMarkerVIDBlankRegisteredPartner(0x05AC),
            .reservedSpeedEncoding(7), .reservedCurrentEncoding(3), .reservedCableLatencyEncoding(15),
            .vidNotInUSBIFList(0x1234), .vidCommunityKnownNotUSBIF(0x1234),
            .invalidVDOVersion(7), .invalidCableTermination(3), .eprClaimedWithLowMaxVoltage,
        ]
        #expect(Set(flags.map(\.code)).count == 10, "every case sampled")
        for flag in flags {
            #expect(flag.title == expectedTitle(flag), "\(flag.code)")
        }
    }
}

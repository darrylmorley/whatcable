import SwiftUI
import WhatCableCore
import WhatCableAppKit
import WhatCableDarwinBackend

/// Which ports the popover and window list as single lines in the grouped
/// empty-ports card instead of a full port card.
enum EmptyPortGrouping {
    /// A port is a single line only when its full card would be the plain
    /// "Nothing connected" card: no live connection, its session over (not
    /// settling or in the charger grace window), and no connection-fault
    /// banner to show. A port picked in the window's sidebar always gets
    /// its full card.
    static func isIdleRow(visibility: SettlingCardVisibility, isLive: Bool, hasConnectionFault: Bool,
                          isSidebarPick: Bool) -> Bool {
        !isSidebarPick && visibility == .ended && !isLive && !hasConnectionFault
    }
}

extension EmptyPortGrouping {
    /// Each port's liveness, worked out once, keyed by `port.id`. A repeated
    /// id keeps its first answer instead of trapping.
    static func livenessByID(_ ports: [AppleHPMInterface], isLive: (AppleHPMInterface) -> Bool) -> [UInt64: Bool] {
        Dictionary(ports.map { ($0.id, isLive($0)) }, uniquingKeysWith: { first, _ in first })
    }
}

/// The idle ports as single lines in one card (the design's grouped card,
/// filled like the others): a grey ring, the port name and "Nothing
/// connected" in grey.
struct EmptyPortsCard: View {
    let ports: [AppleHPMInterface]
    /// Every port, so a short name that would clash falls back (the
    /// sidebar's rule).
    var allPorts: [AppleHPMInterface] = []

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(ports.enumerated()), id: \.element.id) { index, port in
                HStack(spacing: 10) {
                    Circle()
                        .strokeBorder(Color.wxText2, lineWidth: 1.5)
                        .frame(width: 8, height: 8)
                        .frame(width: WXMetrics.tileSize)
                        .accessibilityHidden(true)
                    Text(verbatim: MainWindowView.shortName(for: port, among: allPorts.isEmpty ? ports : allPorts))
                        .wxFont(.body)
                        .foregroundStyle(Color.wxText2)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    // The same text the full empty card's headline shows.
                    Text(String(localized: "Nothing connected", bundle: _coreLocalizedBundle))
                        .wxFont(.body)
                        .foregroundStyle(Color.wxText2)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 32)
                .overlay(alignment: .top) {
                    if index > 0 {
                        Rectangle().fill(Color.wxSeparator).frame(height: 0.5)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 4)
        .wxCardBackground()
    }
}

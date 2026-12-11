import SwiftUI
import WhatCableCore
import WhatCableAppKit

/// The port card's step chain (this Mac, cable, device or charger): the parts
/// of a connection side by side, with the one an existing verdict names as
/// the limit tinted.
///
/// A pure mapping from a verdict the diagnostics already made. It never
/// decides anything itself:
/// - A chain exists only when the verdict names a limiting step.
/// - The limiting step shows its own figure. Every other step shows a
///   figure the verdict carries for it: the charger's own watts, or for a
///   data verdict one merged step for the parts that beat the limit,
///   showing the slowest of them (the same "can do X" figure the callout
///   quotes for them).
/// - A part with no figure is left out rather than shown blank.
/// - Fewer than two steps is no chain: the callout already says it.
struct PortChain: Equatable {
    struct Step: Equatable {
        let label: String
        let value: String
        let isLimiting: Bool
    }

    let steps: [Step]

    /// The charging chain. Only `.cableLimit` names a limiting step:
    /// - `.macLimit` reads "Battery full", "charging on hold" or "Charging
    ///   at nW… This is normal", several with "Charger and cable are fine".
    /// - `.chargerLimit` is the system-wide adapter reading or a negotiation
    ///   still in progress, not a charger holding anything back.
    /// - `.possibleCableLimit` is hedged ("may be limiting").
    /// `.cableLimit` carries no Mac figure, so its chain is the cable and
    /// the charger.
    static func charging(_ bottleneck: ChargingDiagnostic.Bottleneck?) -> PortChain? {
        guard case .cableLimit(let cableW, let chargerW) = bottleneck else { return nil }
        return PortChain(steps: [
            Step(label: Labels.cable, value: watts(cableW), isLimiting: true),
            Step(label: Labels.charger, value: watts(chargerW), isLimiting: false),
        ])
    }

    /// The data chain, for the two data verdicts that name a limit and the
    /// parts that beat it:
    /// - `.hostLimit` (this Mac port) and `.cableLimit` (the cable), each
    ///   with its own figure.
    /// - One merged step for the other parts, labelled with exactly the
    ///   parties in `fasterParties` (joined with " · ") and showing
    ///   `capableGbps`, the slowest of them. A part outside that set was
    ///   never shown to be faster, so it is never named.
    /// `.deviceLimit` has no figure for the others, so no data chain.
    static func data(_ diagnostic: DataLinkDiagnostic?) -> PortChain? {
        guard let diagnostic else { return nil }
        return data(diagnostic.bottleneck, fasterParties: diagnostic.fasterParties)
    }

    static func data(_ bottleneck: DataLinkDiagnostic.Bottleneck,
                     fasterParties: Set<DataLinkDiagnostic.Party>) -> PortChain? {
        let limiting: DataLinkDiagnostic.Party
        let limitGbps: Double
        let capableGbps: Double
        switch bottleneck {
        case .hostLimit(let host, let capable):
            (limiting, limitGbps, capableGbps) = (.host, host, capable)
        case .cableLimit(let cable, let capable):
            (limiting, limitGbps, capableGbps) = (.cable, cable, capable)
        default:
            return nil
        }
        // Chain order: this Mac, then the cable, then the device.
        let order: [DataLinkDiagnostic.Party] = [.host, .cable, .device]
        let others = order.filter { $0 != limiting && fasterParties.contains($0) }
        guard !others.isEmpty else { return nil }
        let limitStep = Step(label: label(for: limiting), value: DataLinkDiagnostic.label(limitGbps), isLimiting: true)
        let otherStep = Step(
            label: others.map(label(for:)).joined(separator: " · "),
            value: DataLinkDiagnostic.label(capableGbps),
            isLimiting: false
        )
        // The merged step sits on the side its parts are on. Parts on both
        // sides of the cable (a cable limit with the Mac and the device
        // faster) go after it, as one step.
        let allBefore = others.allSatisfy { order.firstIndex(of: $0)! < order.firstIndex(of: limiting)! }
        return PortChain(steps: allBefore ? [otherStep, limitStep] : [limitStep, otherStep])
    }

    static func label(for party: DataLinkDiagnostic.Party) -> String {
        switch party {
        case .host: return Labels.thisMac
        case .cable: return Labels.cable
        case .device: return Labels.device
        }
    }

    /// The one chain a port card shows, and which callout it sits above:
    /// the data chain when there is one, else the charging chain. Never both.
    static func chains(data: DataLinkDiagnostic?, charging: ChargingDiagnostic.Bottleneck?)
        -> (data: PortChain?, charging: PortChain?) {
        pick(data: data.flatMap { Self.data($0) }, charging: Self.charging(charging))
    }

    static func pick(data: PortChain?, charging: PortChain?) -> (data: PortChain?, charging: PortChain?) {
        data != nil ? (data, nil) : (nil, charging)
    }

    /// The same "96W" form the charging callouts use.
    static func watts(_ w: Int) -> String { "\(w)W" }

    /// Existing localised strings, reused as step labels.
    enum Labels {
        static var thisMac: String { String(localized: "This Mac", bundle: _coreLocalizedBundle) }
        static var cable: String { String(localized: "Cable", bundle: _coreLocalizedBundle) }
        static var device: String { String(localized: "Device", bundle: _coreLocalizedBundle) }
        static var charger: String { String(localized: "Charger", bundle: _coreLocalizedBundle) }
    }
}

/// Draws a `PortChain`: equal-width steps joined by short links. The
/// limiting step carries the warning tint and outline; the callout below
/// says the same in words, so colour is never the only signal.
struct PortChainView: View {
    let chain: PortChain

    var body: some View {
        // Equal-height steps even when one label wraps to two lines.
        HStack(alignment: .center, spacing: 0) {
            ForEach(Array(chain.steps.enumerated()), id: \.offset) { index, step in
                if index > 0 {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.wxSeparator)
                        .frame(width: 14, height: 2)
                        .accessibilityHidden(true)
                }
                stepView(step)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    private func stepView(_ step: PortChain.Step) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(step.label)
                .wxFont(.caption)
                .foregroundStyle(step.isLimiting ? Color.wxOrange : Color.wxText2)
                // Two lines, so a merged label ("Cable · Device") in a long
                // language never hides a part it names.
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: step.value)
                .wxFont(.value)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            step.isLimiting ? Color.wxOrangeTint : Color.wxFill,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            if step.isLimiting {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.wxOrange, lineWidth: 1.5)
            }
        }
    }
}

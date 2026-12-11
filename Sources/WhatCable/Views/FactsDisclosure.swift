import SwiftUI
import WhatCableCore
import WhatCableAppKit

/// The popover's "Details" row. The port card's reference sections sit
/// behind it so a single connected port fits without scrolling: the fact
/// groups ("What the Cable's E-Marker Reports", ...), the connected-device
/// trees, the charger's profile lists and "Report this cable". The window
/// shows them always. The verdict, the chain, the callouts, the billboard
/// line and the action buttons are never behind it.
enum FactsDisclosure {
    /// The parts of a port card, for deciding which the row hides.
    enum Section: CaseIterable {
        case headline, chain, callouts, billboard
        case factGroups, connectedDevices, tunnelledDevices, powerProfiles, reportCable
        case actions, technicalDetails
    }

    /// Whether a section sits behind the Details row in the popover.
    static func isBehindDetails(_ section: Section) -> Bool {
        switch section {
        case .factGroups, .connectedDevices, .tunnelledDevices, .powerProfiles, .reportCable:
            return true
        case .headline, .chain, .callouts, .billboard, .actions, .technicalDetails:
            return false
        }
    }

    /// Whether a section is drawn.
    static func shows(_ section: Section, isWindowSurface: Bool, expanded: Bool) -> Bool {
        !isBehindDetails(section) || showsFacts(isWindowSurface: isWindowSurface, expanded: expanded)
    }

    /// Whether the facts start open. They do when a fact line warns and no
    /// callout says it: the two e-marker contradictions, where the port
    /// controller or the e-marker's own structure says active while the
    /// e-marker declares passive. Read from the same classification that
    /// picks those lines (`PortSummary`), not from their wording.
    static func startsExpanded(classification: CableClassification.Resolution?) -> Bool {
        guard let classification, classification.type == .active else { return false }
        switch classification.source {
        case .portController, .layoutContradiction: return true
        case .emarker: return false
        }
    }

    /// The cable's action hint ("Present, but not read on this connection.
    /// Try reconnecting…", "No e-marker response…"), when the fact groups
    /// are hidden. It says the cable's details are missing and what would
    /// get them read, so the popover keeps it outside Details. Comes from
    /// `PortSummary.emarkerActionHint`, set only in those branches, not from
    /// wording. Other e-marker state lines stay behind the row. Nil when the
    /// facts are shown (the e-marker card carries it then).
    static func visibleHint(_ summary: PortSummary, isWindowSurface: Bool, expanded: Bool) -> String? {
        guard !showsFacts(isWindowSurface: isWindowSurface, expanded: expanded) else { return nil }
        guard let hint = summary.emarkerActionHint, !hint.isEmpty else { return nil }
        return hint
    }

    /// Whether the hidden sections are drawn.
    static func showsFacts(isWindowSurface: Bool, expanded: Bool) -> Bool {
        isWindowSurface || expanded
    }

    /// Whether the card shows the Details row: popover only, and only when
    /// one of the hidden sections has something in it.
    static func showsToggle(isWindowSurface: Bool, present: Set<Section>) -> Bool {
        !isWindowSurface && present.contains(where: isBehindDetails)
    }
}

/// The Details row's control: chevron and label, a plain button for the
/// pointer and keyboard, presented to VoiceOver as a disclosure with its
/// expanded or collapsed state.
struct FactsDisclosureToggle: View {
    @Binding var isExpanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(WXMetrics.hoverAnimation(reduceMotion: reduceMotion)) {
                isExpanded.toggle()
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .frame(width: 12)
                Text(String(localized: "Details", bundle: _coreLocalizedBundle))
                    .wxFont(.body)
            }
            .foregroundStyle(Color.wxText2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.wxPressable)
        .accessibilityRepresentation {
            DisclosureGroup(isExpanded: $isExpanded) {
                EmptyView()
            } label: {
                Text(String(localized: "Details", bundle: _coreLocalizedBundle))
            }
        }
    }
}

/// A fact group's state line, in the group card and, for the cable's action
/// hint, on its own above the popover's Details row. One style for both, so
/// the line doesn't change look when the row opens.
struct FactGroupSubtitle: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .wxFont(.detail)
            .foregroundStyle(Color.wxText2)
            .fixedSize(horizontal: false, vertical: true)
    }
}

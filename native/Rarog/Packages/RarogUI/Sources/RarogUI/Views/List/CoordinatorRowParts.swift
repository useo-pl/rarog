#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The coordinator element on the project tree: its chevron, the line of state dots of its folded threads, and the
// geometry of the coordinator and thread rows with the threads' branch connectors. The rules are in
// `Model/SessionRowModel+Coordination.swift`. Owner: coordination.

/// Geometry of the coordinator element and its thread rows, from the edge of the list cell, built from the tree's
/// own measures (`ProjectTreeRows`, `SessionListMetrics`).
@MainActor
enum CoordinatorRowMetrics {
  /// Where an agent's dot starts, the coordinator's too: the chevron stands at the row's trailing end, so the
  /// coordinator's dot, name and plate start where any agent row's do.
  static let dotLeading: CGFloat = SessionListMetrics.rowSideInset + ProjectTreeRows.agentIndent
  static let dotSize: CGFloat = 9
  /// How far the chevron's 44 pt target reaches past its glyph into the cell's trailing inset, like the last button
  /// of a project header (`SessionListMetrics.treeButtonReach`).
  static let chevronReach: CGFloat = SessionListMetrics.treeButtonReach
  /// Room the row's content leaves at its trailing end for the chevron's target, so the target covers neither the
  /// name nor the scheduled-task clock, which ends just before it.
  static let chevronReserve: CGFloat = ProjectTreeHeaderRow.chevronTarget - chevronReach
  /// The element is taller than a session row: its text stands as far from its cell's edges as the breath between
  /// projects (`SessionListMetrics.projectGap`), not `agentEdge`.
  static let coordinatorExtraPadding: CGFloat = SessionListMetrics.projectGap - SessionListMetrics.agentEdge
  /// The threads' connectors hang from the coordinator's dot axis.
  static let connectorAxis: CGFloat = dotLeading + dotSize / 2
  /// The branch from the connector's vertical to a thread, on its dot's centre line.
  static let branchLength: CGFloat = 8
  /// Air between the branch's end and a thread's plate, so no connector lies inside a plate.
  static let branchGap: CGFloat = 2
  /// Where a thread's dot starts: its plate (`ProjectTreeRows.agentPlateLead` before the dot) after the branch.
  static let threadDotLeading: CGFloat = connectorAxis + branchLength + branchGap + ProjectTreeRows.agentPlateLead
  static let threadPlateInset: CGFloat = threadDotLeading - ProjectTreeRows.agentPlateLead
}

/// The centre of a session row's status dot, so the cell can hang a thread's branch on it at any text size.
struct TreeDotAnchor: PreferenceKey {
  static let defaultValue: Anchor<CGPoint>? = nil

  static func reduce(value: inout Anchor<CGPoint>?, nextValue: () -> Anchor<CGPoint>?) {
    value = value ?? nextValue()
  }
}

/// The coordinator's chevron: a 44 pt borderless button at the trailing end of its row, on the title line, after the
/// scheduled-task clock. Its glyph ends where the row's content ends, in the column of the project header's buttons
/// and of an ordinary row's clock; the target reaches `CoordinatorRowMetrics.chevronReach` past it into the cell's
/// trailing inset and the rest of it lies in the room the row leaves (`chevronReserve`). It folds and unfolds the
/// threads and never opens the coordinator (the rest of the element does); VoiceOver hears what the tap does and the
/// disclosure state. No hover of its own, like the project chevron: the element's plate lights under the pointer.
struct CoordinatorChevronButton: View {
  let chevron: CoordinatorChevron
  let sessionId: String
  let toggle: () -> Void
  /// The same lift as the status dot, so the glyph's centre sits on the dot's centre at any text size.
  @AppScaledMetric(relativeTo: .subheadline) private var dotLift: CGFloat = 4
  /// A square box for the glyph, as wide as the chevron turned down, so the glyph's trailing edge stays put when it
  /// turns.
  @AppScaledMetric(relativeTo: .caption) private var glyphBox: CGFloat = 12

  var body: some View {
    Button(action: toggle) {
      TreeChevronGlyph(collapsed: !chevron.expanded)
        .frame(width: glyphBox, height: glyphBox)
        .padding(.trailing, CoordinatorRowMetrics.chevronReach)
        .frame(
          width: ProjectTreeHeaderRow.chevronTarget, height: ProjectTreeHeaderRow.chevronTarget, alignment: .trailing)
        .contentShape(Rectangle())
    }
    .buttonStyle(.borderless)
    .hoverEffectDisabled()
    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + dotLift }
    .accessibilityLabel(chevron.label)
    .accessibilityValue(chevron.value)
    .accessibilityIdentifier("tree.coordinatorToggle.\(sessionId)")
  }
}

/// The line of state dots under a folded coordinator: one dot per group with its count ("● 3 waiting ● 1 working"),
/// the most urgent group first, wrapping like a sentence. Hidden for VoiceOver: the row's sentence says it as one
/// label (`CoordinatorRowModel.dotsSpoken`).
struct CoordinatorDotsLine: View {
  let groups: [CoordinationDotCount]
  let quiet: Bool

  var body: some View {
    groups.indices.reduce(Text(verbatim: "")) { line, index in
      let group = groups[index]
      let dot = Text(Image(systemName: "circle.fill"))
        .font(.system(size: 7))
        .foregroundStyle(Color(uiColor: Palette.tone(group.group.tone)))
      // A no-break space keeps a dot with its count; three spaces part the groups.
      let gap = index == 0 ? "" : "   "
      return Text("\(line)\(gap)\(dot)\u{00A0}\(CoordinatorRowModel.text(group))")
    }
    .appFont(.caption)
    .foregroundStyle(Color(uiColor: quiet ? Palette.idleInk : Palette.muted))
    .padding(.top, 2)
    .accessibilityHidden(true)
  }
}
#endif

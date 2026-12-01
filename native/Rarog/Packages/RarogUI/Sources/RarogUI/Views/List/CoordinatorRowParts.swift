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
  /// How far the chevron's target reaches past its circle: through the agent row's whole trailing inset to the
  /// cell's trailing edge, where the last button of a project header ends too. The circle ends where the row's
  /// content ends, further in than the header's buttons, so this reach is wider than theirs
  /// (`SessionListMetrics.treeButtonReach`).
  static let chevronReach: CGFloat = ProjectTreeRows.agentTrailingInset
  /// Room the row's content leaves at its trailing end for the chevron's target, so the target covers neither the
  /// name nor the scheduled-task clock, which ends just before it: the part of a header button's 44 pt target that
  /// stands before its trailing reach.
  static let chevronReserve: CGFloat = ProjectTreeHeaderRow.chevronTarget - SessionListMetrics.treeButtonReach
  /// The chevron's target: the reserved room and the reach, at least 44 pt.
  static let chevronTargetWidth: CGFloat = chevronReserve + chevronReach
  /// The chevron's circle inside its target.
  static let circle: CGFloat = 24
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

/// The coordinator's chevron: a borderless button with a target at least 44 pt wide at the trailing end of its row, on
/// the title line, after the scheduled-task clock, its glyph in a 24 pt circle. The circle ends where the row's content
/// ends, in the column of an ordinary row's clock; the target reaches `CoordinatorRowMetrics.chevronReach` past it to
/// the cell's trailing edge and the rest of it lies in the room the row leaves (`chevronReserve`). It folds and unfolds
/// the threads and never opens the coordinator (the rest of the element does); VoiceOver hears what the tap does and
/// the disclosure state. No hover of its own, like the project chevron: the element's plate lights under the pointer.
struct CoordinatorChevronButton: View {
  /// The circle's fill over the card, darker than a control's: folded and unfolded (the unfolded one carries the flat
  /// rim of where you are).
  static let fill = Palette.neutral(PaletteTokens.coordinatorCircleAlpha)
  static let openFill = Palette.neutral(PaletteTokens.coordinatorCircleOpenAlpha)

  let chevron: CoordinatorChevron
  let sessionId: String
  let toggle: () -> Void
  /// The same lift as the status dot, so the glyph's centre sits on the dot's centre at any text size.
  @AppScaledMetric(relativeTo: .subheadline) private var dotLift: CGFloat = 4
  /// The circle the glyph stands in; it grows with the text like the glyph.
  @AppScaledMetric(relativeTo: .caption) private var circle: CGFloat = CoordinatorRowMetrics.circle

  var body: some View {
    Button(action: toggle) {
      TreeChevronGlyph(collapsed: !chevron.expanded)
        .frame(width: circle, height: circle)
        .background {
          Circle().fill(Color(uiColor: chevron.expanded ? Self.openFill : Self.fill))
            .overlay {
              if chevron.expanded { Circle().strokeBorder(Color(uiColor: Palette.selectedRowRim), lineWidth: 1) }
            }
        }
        .padding(.trailing, CoordinatorRowMetrics.chevronReach)
        .frame(
          width: CoordinatorRowMetrics.chevronTargetWidth, height: ProjectTreeHeaderRow.chevronTarget,
          alignment: .trailing)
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

/// The state dots of a folded coordinator's threads at the end of its second line, in place of the thread count: one
/// dot per group with its count ("● 1 ● 2"), the most urgent group first. A group that needs the owner
/// (`CoordinatorRowModel.isHot`) has its count in its state colour and bold; the others take the line's secondary ink.
/// With Differentiate Without Color each count says its group in words ("● 1 waiting"). The row's sentence says the
/// groups as one label for VoiceOver (`CoordinatorRowModel.dotsSpoken`).
enum CoordinatorDotsLine {
  static func text(_ groups: [CoordinationDotCount], quiet: Bool, words: Bool) -> Text {
    groups.indices.reduce(Text(verbatim: "")) { line, index in
      let group = groups[index]
      let color = Palette.tone(group.group.tone)
      let dot = Text(Image(systemName: "circle.fill"))
        .font(.system(size: 7))
        .foregroundStyle(Color(uiColor: color))
      let hot = CoordinatorRowModel.isHot(group.group)
      let count = (words ? Text(CoordinatorRowModel.text(group)) : Text(group.count, format: .number))
        .fontWeight(hot ? .bold : .medium)
        .foregroundStyle(Color(uiColor: hot ? color : quiet ? Palette.idleInk : Palette.muted))
      // A no-break space keeps a dot with its count; two spaces part the groups.
      let gap = index == 0 ? "" : "  "
      return Text("\(line)\(gap)\(dot)\u{00A0}\(count)")
    }
  }
}
#endif

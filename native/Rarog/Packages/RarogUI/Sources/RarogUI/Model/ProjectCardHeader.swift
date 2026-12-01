import CoreGraphics
import Foundation
import RarogCore

// The project card's header as the list draws it: the line of state dots a folded card shows in place of the branch
// (from the aggregate the core counts, `ProjectCardAggregate`), the words of those dots, the reader value that names
// them, and the header's measures. Drawn by `ProjectTreeHeaderRow`. Owner: list and projects.

/// One dot of a folded card's line: a group of the project's agents and how many stand in it.
public struct ProjectCardDot: Sendable, Equatable {
  public let group: ProjectCardDotGroup
  public let count: Int

  /// A group that needs the owner: its count takes the state's text colour and a heavier weight.
  public var hot: Bool { group == .failed || group == .waiting }

  /// Merged threads: an empty ring instead of a filled dot.
  public var hollow: Bool { group == .merged }

  /// The dot's state tone; `nil` for the merged ring, which has no state colour.
  public var tone: StatusTone? {
    switch group {
    case .failed: .failed
    case .waiting: .waiting
    case .unread: .unread
    case .working: .working
    case .quiet: .quiet
    case .merged: nil
    }
  }

  /// The dot (a graphic): the state colour, the merged ring in the quietest ink.
  public var dotInk: PaletteTokens.Pair {
    tone.map(PaletteTokens.tone) ?? PaletteTokens.muted2
  }

  /// The count beside the dot (text): a hot group in its state's text colour, the others in `muted`.
  public var countInk: PaletteTokens.Pair {
    if hot, let tone { return PaletteTokens.rowLineState(tone) }
    return PaletteTokens.muted
  }

  /// The group in words: "2 waiting". The reader value says it, and with Differentiate Without Color the line too.
  public var text: String {
    switch group {
    case .failed: UICopy.cardDotsFailed(count)
    case .waiting: UICopy.cardDotsWaiting(count)
    case .unread: UICopy.cardDotsUnread(count)
    case .working: UICopy.cardDotsWorking(count)
    case .quiet: UICopy.cardDotsQuiet(count)
    case .merged: UICopy.cardDotsMerged(count)
    }
  }
}

extension ProjectCardAggregate {
  /// The line of dots: one per group with agents, most urgent first, merged last.
  public var dots: [ProjectCardDot] {
    groups.map { ProjectCardDot(group: $0.group, count: $0.count) }
  }
}

extension ProjectTreeHeaderModel {
  /// The folded card's line, the same folded or not: the fold decides only whether it stands in place of the branch.
  public var dots: [ProjectCardDot] { aggregate.dots }

  /// What the second line says in the branch's place when the project has none ("no repository", or "branch
  /// unknown" when its worktree sessions know theirs), so every card has two lines and the chevron, centred on the
  /// header, stays on their middle; `nil` with a branch. Decoration: the header's sentence names the branch only when
  /// there is one.
  public var branchPlaceholder: String? {
    guard row.branch == nil else { return nil }
    return row.branchElsewhere ? UICopy.cardBranchUnknown : UICopy.cardNoRepository
  }

  /// "no agents": the second line of an open project without agents, in the branch's place (such a project has no
  /// session to tell its branch); `nil` while the project has agents. The reader hears it as the header's value.
  public var emptyLine: String? {
    row.agents == 0 ? UICopy.cardNoAgents : nil
  }
}

/// Measures of the project card's header: a 54 pt row of two lines (the name with the count, then the branch or the
/// line of dots) with the buttons as 30 pt circles (`ControlMetrics.Icon.projectHeader`) at its trailing end.
enum ProjectCardHeaderMetrics {
  /// The header's lowest height; the same folded and unfolded, with a branch and without one.
  static let minHeight: CGFloat = 54
  /// Air above and below the two lines.
  static let verticalPadding: CGFloat = 6
  /// Between the name line and the second line.
  static let lineGap: CGFloat = 2
  /// Between the name and the count after it.
  static let countGap: CGFloat = 7
  /// Air between two neighbouring circles; their targets still take `SessionListMetrics.treeButtonWidth` each.
  static let buttonGap: CGFloat = 4
  /// The dot of the folded line, and the stroke of the merged ring.
  static let dot: CGFloat = 7
  static let ringStroke: CGFloat = 1.5
  /// Between a dot and its count, and between two groups.
  static let dotCountGap: CGFloat = 4
  static let groupGap: CGFloat = 9
}

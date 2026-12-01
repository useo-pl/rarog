import CoreGraphics
import RarogCore

// The jump pill of the session list ("3 below ↓ · 1 failed"): the rule that counts the agents that stand off screen,
// above or below, in rows and in collapsed cards. Pure numbers, tested on macOS (`ListJumpPillTests`); texts:
// `Copy/UICopy+ListJump.swift`. Owner: list.

/// Agents can stand under the scroll, where the list does not show them. The pill says how many agents stand below
/// (or above) the visible part, every one of them whatever its state, and names only the waiting and the failed ones
/// (``named``); a tap scrolls to the nearest row off screen that stands for a waiting or failed agent, and only when
/// that side has none, to the nearest row that counts.
///
/// What counts: an agent row counts one agent; a folded coordinator's row in an expanded card counts itself and the
/// threads it folds (the thread rows under it count themselves), so on the unfiltered list unfolding it does not change
/// the count (under a segment it counts the threads its dots show, also those the segment hides); the header
/// of a collapsed card counts the card's agents that its rows do not show (its aggregate less the rows the card keeps
/// on screen, which count themselves), at the header's place. An expanded header and the filter's sentence count
/// nothing.
///
/// The rule takes the rows of the tree version the collection really holds and the rows' frames from the collection's
/// layout (estimated ones too). Two passes, no loop and no fixed bands:
/// 1. against the whole visible part: a counting row that is not on screen (``onScreen(_:top:bottom:)``) stands below
///    when its center is lower than the center of the visible part, otherwise above;
/// 2. only on a side that has a result from pass 1: counting rows that are on screen, but would stand under that
///    side's pill (its height from ``PillHeights``: its touch frame stands on that edge), count too, because the pill
///    covers them. A row is under the pill when it is not on screen in the visible part without the pill's band (the
///    same half rule).
/// So a row visible whole just above the footer card does not call up a pill that would cover it.
public enum ListJumpPill {
  public typealias Viewport = ListReturnScroll.Viewport
  public typealias Span = ListReturnScroll.Span

  /// The state of a row that needs the human. Counted from `SessionSummary.statusTone`, never from the row's color:
  /// a result held after reading has the quiet tone, so it is not unread; an unread result with a background task
  /// that works has the working tone. The list pill names ``named``; the Inbox pill names all three.
  public enum Attention: Sendable, Equatable, CaseIterable {
    case waiting
    case failed
    case unread

    /// `nil` for working, quiet and waiting on a background task.
    public init?(_ tone: StatusTone) {
      switch tone {
      case .waiting: self = .waiting
      case .failed: self = .failed
      case .unread: self = .unread
      case .working, .quiet, .backgroundWait: return nil
      }
    }
  }

  /// The states the list pill names; the other agents count in its number without a part of their own.
  public static let named: [Attention] = [.waiting, .failed]

  public enum Direction: Sendable, Equatable {
    case above
    case below
  }

  /// One row of the tree, in the collection's order: a project header or an agent row.
  public struct Row: Sendable, Equatable {
    public let id: ProjectTreeID
    /// `nil` for a header and for a session that does not need the human (it still counts as an agent).
    public let attention: Attention?
    /// The session's name as the row shows it; the pill shows it when it counts one session.
    public let name: String
    /// The aggregate of a collapsed card's header: the states of all the card's agents, a row the card keeps (the
    /// selected one) included. `nil` for an expanded header, a session row and the filter's sentence row.
    public let folded: ProjectCardAggregate?
    /// The groups of a folded coordinator's threads (`CoordinatorRowModel.groups`): all its threads, the ones that
    /// stand as their own rows under it included. `nil` for any other row.
    public let threads: [CoordinationDotCount]?
    /// A thread row nested under the coordinator row above it.
    public let isThread: Bool

    public init(
      id: ProjectTreeID, attention: Attention?, name: String, folded: ProjectCardAggregate? = nil,
      threads: [CoordinationDotCount]? = nil, isThread: Bool = false
    ) {
      self.id = id
      self.attention = attention
      self.name = name
      self.folded = folded
      self.threads = threads
      self.isThread = isThread
    }

    public static func project(_ cwd: String, folded: ProjectCardAggregate? = nil) -> Row {
      Row(id: .project(cwd), attention: nil, name: "", folded: folded)
    }

    public static func session(_ id: String, tone: StatusTone, name: String) -> Row {
      Row(id: .session(id), attention: Attention(tone), name: name)
    }

    var isSession: Bool {
      if case .session = id { return true }
      return false
    }
  }

  /// The heights the two pills count with: each one's tallest at the current text size, its touch frame around as many
  /// lines as its text may take. Never the height of the pill showing the count: that height follows the text, the
  /// text follows the count, and a row at the edge would go in and out of the count without end. Before the first
  /// measurement the view passes its estimate.
  public struct PillHeights: Sendable, Equatable {
    public var above: CGFloat
    public var below: CGFloat

    public init(above: CGFloat, below: CGFloat) {
      self.above = above
      self.below = below
    }
  }

  /// One side's pill: how many agents of each state, the name at a count of one, and where a tap scrolls.
  public struct Side: Sendable, Equatable {
    public var waiting: Int
    public var failed: Int
    public var unread: Int
    /// Agents in no state of ``Attention``: working, quiet, waiting on a background task.
    public var other: Int
    /// The agent's name when the side counts exactly one agent and it stands in a row, otherwise `nil` (a collapsed
    /// card shows no agent's name).
    public var name: String?
    /// Where a tap scrolls (its tree id, an agent row or a collapsed card's header): the nearest row off screen that
    /// stands for a waiting or failed agent (the agent's row, the header of the collapsed card that hides it, the row
    /// of the folded coordinator over its thread), otherwise the nearest counting row off screen; below the first
    /// under the visible part, above the last over it.
    public var target: ProjectTreeID

    public init(
      waiting: Int = 0, failed: Int = 0, unread: Int = 0, other: Int = 0, name: String? = nil, target: ProjectTreeID
    ) {
      self.waiting = waiting
      self.failed = failed
      self.unread = unread
      self.other = other
      self.name = name
      self.target = target
    }

    public var count: Int { waiting + failed + unread + other }

    public func count(_ attention: Attention) -> Int {
      switch attention {
      case .waiting: waiting
      case .failed: failed
      case .unread: unread
      }
    }

    /// One agent in this state; `nil` — in none.
    mutating func add(_ attention: Attention?) {
      add(Tally(attention))
    }

    mutating func add(_ tally: Tally) {
      waiting += tally.waiting
      failed += tally.failed
      unread += tally.unread
      other += tally.other
    }
  }

  /// How many agents a row stands for, by state: one for an agent row, itself and its hidden threads for a folded
  /// coordinator's row, the hidden agents for a collapsed card's header.
  struct Tally: Sendable, Equatable {
    var waiting = 0
    var failed = 0
    var unread = 0
    var other = 0

    var count: Int { waiting + failed + unread + other }

    init() {}

    /// One agent in this state; `nil` — in none.
    init(_ attention: Attention?) {
      switch attention {
      case .waiting: waiting = 1
      case .failed: failed = 1
      case .unread: unread = 1
      case nil: other = 1
      }
    }

    /// The agents of a collapsed card's aggregate.
    init(_ aggregate: ProjectCardAggregate) {
      for group in aggregate.groups {
        switch group.group {
        case .failed: failed += group.count
        case .waiting: waiting += group.count
        case .unread: unread += group.count
        case .working, .quiet, .merged: other += group.count
        }
      }
    }

    /// The threads of a folded coordinator's groups.
    init(_ threads: [CoordinationDotCount]) {
      for group in threads {
        switch group.group {
        case .failed: failed += group.count
        case .waiting: waiting += group.count
        case .unread: unread += group.count
        case .working, .quiet: other += group.count
        }
      }
    }

    /// The agents of `all` less the rows that stand on screen for some of them (`kept`, by their rows' tones). The
    /// groups of `all` follow the agents' tones as the rows do; where a kept row's tone and its group differ (a
    /// result marked unread by hand reads as quiet in the row), the total stays right and no part goes below zero.
    init(_ all: Tally, keeping kept: [Attention?]) {
      let shown = kept.reduce(into: Tally()) { tally, attention in tally.add(Tally(attention)) }
      let total = max(0, all.count - shown.count)
      waiting = max(0, all.waiting - shown.waiting)
      failed = max(0, all.failed - shown.failed)
      unread = max(0, all.unread - shown.unread)
      // A mismatch takes from the part the list does not name first.
      var excess = waiting + failed + unread - total
      for part in [\Tally.unread, \Tally.waiting, \Tally.failed] where excess > 0 {
        let cut = min(self[keyPath: part], excess)
        self[keyPath: part] -= cut
        excess -= cut
      }
      other = total - waiting - failed - unread
    }

    mutating func add(_ tally: Tally) {
      waiting += tally.waiting
      failed += tally.failed
      unread += tally.unread
      other += tally.other
    }
  }

  /// Both pills; `nil` on a side means no pill there.
  public struct Result: Sendable, Equatable {
    public var above: Side?
    public var below: Side?

    public init(above: Side? = nil, below: Side? = nil) {
      self.above = above
      self.below = below
    }

    public static let none = Result()
  }

  /// Both pills for the rows on screen now, or `nil` when the collection holds another tree than `rows` (another
  /// count of items or other ids): the caller keeps its previous result and counts again after the collection
  /// applies the rows.
  /// - Parameters:
  ///   - rows: the current tree rows with their states, in order.
  ///   - applied: the ids the collection really holds (from the rows' `onChange`).
  ///   - items: the number of items in the collection.
  ///   - frame: a row's extent from the collection's layout by item index; `nil` — the row is skipped.
  public static func evaluate(
    rows: [Row], applied: [ProjectTreeID], items: Int, frame: (Int) -> Span?, viewport: Viewport,
    pillHeights: PillHeights
  ) -> Result? {
    guard items == rows.count, rows.map(\.id) == applied else { return nil }
    let top = viewport.visibleTop
    let bottom = viewport.visibleBottom
    guard bottom > top else { return Result.none }
    let middle = (top + bottom) / 2

    let tallies = tallies(rows)
    var candidates: [(index: Int, span: Span)] = []
    for index in rows.indices {
      guard tallies[index] != nil, let span = frame(index) else { continue }
      candidates.append((index, span))
    }

    // Pass 1: rows off screen, by the side of their center.
    var above: [Int] = []
    var below: [Int] = []
    for candidate in candidates where !onScreen(candidate.span, top: top, bottom: bottom) {
      if center(candidate.span) > middle { below.append(candidate.index) } else { above.append(candidate.index) }
    }
    // The target: the nearest row off screen that stands for a waiting or failed agent, else the nearest one. Only
    // pass 1 rows: a covered row stands on screen.
    let urgent = { (index: Int) in tallies[index].map { $0.waiting + $0.failed > 0 } ?? false }
    let belowTarget = below.first(where: urgent) ?? below.first
    let aboveTarget = above.last(where: urgent) ?? above.last

    // Pass 2: rows on screen that the pill of a side with a result would cover. Coverage does not depend on the
    // row's half: a tall pill in a short visible part reaches past the middle. A row both pills would cover goes to
    // the side of its center, so it counts once.
    for candidate in candidates where onScreen(candidate.span, top: top, bottom: bottom) {
      let coveredBelow = belowTarget != nil
        && !onScreen(candidate.span, top: top, bottom: bottom - pillHeights.below)
      let coveredAbove = aboveTarget != nil
        && !onScreen(candidate.span, top: top + pillHeights.above, bottom: bottom)
      switch (coveredAbove, coveredBelow) {
      case (true, true):
        if center(candidate.span) > middle { below.append(candidate.index) } else { above.append(candidate.index) }
      case (false, true): below.append(candidate.index)
      case (true, false): above.append(candidate.index)
      case (false, false): continue
      }
    }

    return Result(
      above: side(above, target: aboveTarget, rows: rows, tallies: tallies),
      below: side(below, target: belowTarget, rows: rows, tallies: tallies))
  }

  /// What each row stands for, by index: an agent row one agent; a folded coordinator's row in an expanded card
  /// itself and its threads less the thread rows that follow it (the selected or held thread, a thread of the filter
  /// segment), which count themselves; a collapsed card's header its agents less the session rows that follow it up
  /// to the next header (the rows the card keeps on screen, a coordinator among them counting only itself, because
  /// the header's aggregate already holds its threads); `nil` for a row that counts nothing (an expanded header, the
  /// filter's sentence, a card whose agents all stand in kept rows).
  static func tallies(_ rows: [Row]) -> [Tally?] {
    var inCollapsedCard = false
    return rows.indices.map { index in
      let row = rows[index]
      switch row.id {
      case .session:
        var tally = Tally(row.attention)
        if let threads = row.threads, !inCollapsedCard {
          let kept = rows[(index + 1)...].prefix(while: \.isThread).map(\.attention)
          tally.add(Tally(Tally(threads), keeping: Array(kept)))
        }
        return tally
      case .project:
        inCollapsedCard = row.folded != nil
        guard let folded = row.folded else { return nil }
        let kept = rows[(index + 1)...].prefix { $0.isSession }.map(\.attention)
        let tally = Tally(Tally(folded), keeping: Array(kept))
        return tally.count > 0 ? tally : nil
      case .emptyFilter:
        inCollapsedCard = false
        return nil
      case .terminals:
        return nil
      }
    }
  }

  /// The pills of `result` may stand: together, the sides that have a pill cover at most half of the visible part
  /// (`visibleHeight`, under the filter row and above the footer card). Otherwise both go together, so a finger always
  /// finds rows to drag: at the largest text in landscape a pill is about 125 pt tall and almost as wide as the list,
  /// and a drag that starts on it does not scroll. The count stays; only the drawing waits for room.
  public static func fits(_ result: Result, pillHeights: PillHeights, visibleHeight: CGFloat) -> Bool {
    let covered = (result.above == nil ? 0 : pillHeights.above) + (result.below == nil ? 0 : pillHeights.below)
    return covered <= visibleHeight / 2
  }

  /// A row is on screen when at least half of the smaller of two heights, the row's and the visible part's, lies in
  /// the visible part (within the layout's half-point rounding): a tall row at a large text size that fills the whole
  /// visible part is on screen. A visible part of zero or negative height shows nothing.
  public static func onScreen(_ span: Span, top: CGFloat, bottom: CGFloat) -> Bool {
    guard bottom > top else { return false }
    let overlap = min(span.maxY, bottom) - max(span.minY, top)
    let needed = min(span.maxY - span.minY, bottom - top) / 2
    return overlap + TreeListAnchorMath.edgeTolerance >= needed
  }

  private static func center(_ span: Span) -> CGFloat { (span.minY + span.maxY) / 2 }

  private static func side(_ indices: [Int], target: Int?, rows: [Row], tallies: [Tally?]) -> Side? {
    guard let target else { return nil }
    var side = Side(target: rows[target].id)
    for index in indices {
      if let tally = tallies[index] { side.add(tally) }
    }
    if side.count == 1, rows[target].isSession { side.name = rows[target].name }
    return side
  }

  /// A part of the pill's text and how the view colors it.
  public struct Segment: Sendable, Equatable {
    public enum Role: Sendable, Equatable {
      /// Text ink: the count of rows, the direction, separators.
      case plain
      /// The color of the state: waiting amber, failed red, unread blue (the Inbox pill).
      case state(Attention)
      /// The session's name: text ink, truncated at its end when the pill runs out of room.
      case name
    }

    public let text: String
    public let role: Role

    public init(_ text: String, _ role: Role) {
      self.text = text
      self.role = role
    }
  }
}

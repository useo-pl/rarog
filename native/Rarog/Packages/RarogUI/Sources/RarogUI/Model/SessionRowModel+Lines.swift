import Foundation
import RarogContract
import RarogCore

// What the lines of an agent row on the list say: the end of the first line (the owner-turn bar, the state word where
// it stands there, the clock) and the second line (what a decision waits for, a state word that stays, the stage, the
// coordinator's threads), with their ink. The view (`Views/List/SessionRow`) only draws them. Owner: list.

extension SessionRowModel {
  /// The end of the row's first line, after the title: the owner-turn bar, the state word where it stands there, and
  /// the clock, in that order.
  public struct LineTail: Sendable, Equatable {
    /// The amber bar of an agent's question waiting for the owner, right before the word or the clock.
    public let ownerTurn: Bool
    /// The state word before the clock: a word that left the screen, back under Differentiate Without Color; on a
    /// thread row, which has no second line, also a word that stays (a merge state, a failure). `nil` = none.
    public let word: String?
    /// The clock ("11m"); `""` = none: a thread row, a row without a clock.
    public let clock: String

    /// Nothing to draw at the end of the line.
    public var isEmpty: Bool { !ownerTurn && word == nil && clock.isEmpty }
  }

  /// The end of the first line at `now`. `words`: Differentiate Without Color is on, so the state word that left the
  /// screen comes back before the clock.
  public func lineTail(now: Date, words: Bool) -> LineTail {
    let word: String? = isThread
      ? (status.staysOnRow || words ? status.text : nil)
      : (words && !status.staysOnRow ? status.text : nil)
    return LineTail(ownerTurn: ownerTurn, word: word, clock: isThread ? "" : clock(now: now))
  }

  /// The row's second line: what needs words besides the dot. `nil` = the row is one line.
  public struct SecondLine: Sendable, Equatable {
    /// In the line's state ink (`lineInk`): what a decision waits for ("permission: Bash · pnpm test"), or the state
    /// word that stays on the row (failed, interrupted, waiting for permission before the detail is known…).
    public let lead: String?
    /// The quiet stage after it: a delegation, a workflow or what lives in the background, with the green dot of work
    /// (`backgroundDot`) or the hourglass (`hourglass`) before it.
    public let stage: String?
    /// The number of threads an unfolded coordinator nests ("6 threads"); `nil` while they are folded, when their
    /// state dots stand at the end instead (`dots`), and without threads.
    public let threads: String?
    /// The state dots of a folded coordinator's threads at the end of the line, the most urgent group first.
    public let dots: [CoordinationDotCount]

    /// The line's words, in order, without the dots: "failed · background: command · pnpm test".
    public var text: String { UICopy.list([lead, stage, threads].compactMap { $0 }, .dot) }
  }

  /// The second line, the first of these that applies: a decision with its detail, a decision before the detail
  /// (its state word), a state word that stays with the stage after it, the stage alone. A coordinator's thread count,
  /// or the dots of its folded threads, end the line after whatever stands before them, and make the line alone
  /// without anything else. A thread row is its name and its word on one line: no second line.
  public func secondLine() -> SecondLine? {
    guard !isThread else { return nil }
    let lead: String? = if let waiting, !waiting.isEmpty { waiting } else { status.staysOnRow ? status.text : nil }
    let dots = coordinator?.groups ?? []
    let threads = dots.isEmpty ? coordinator.flatMap { $0.threads > 0 ? UICopy.coordinationThreadCount($0.threads) : nil }
      : nil
    guard lead != nil || stage != nil || threads != nil || !dots.isEmpty else { return nil }
    return SecondLine(lead: lead, stage: stage, threads: threads, dots: dots)
  }

  /// The second line wraps instead of ending in an ellipsis: at accessibility text sizes, and when a folded
  /// coordinator's groups are spelled out in words (Differentiate Without Color), so no group's state is cut off.
  public func secondLineWraps(accessibilitySize: Bool, words: Bool) -> Bool {
    accessibilitySize || (words && !(coordinator?.groups ?? []).isEmpty)
  }

  /// The ink of the row's clock, of the state word at the end of the first line and of the second line's lead.
  public enum LineInk: Sendable, Equatable {
    /// The state colour of a session that needs a look: waiting, failed, an unread result.
    case state(StatusTone)
    /// Work and calm states: the row's secondary ink.
    case muted
    /// A dimmed idle row (`idleInk`).
    case idle
  }

  /// The line ink. `quiet`: the row is dimmed on screen (an idle row that is not the selected one).
  public func lineInk(quiet: Bool) -> LineInk {
    if quiet { return .idle }
    switch status.tone {
    case .waiting, .failed, .unread: return .state(status.tone)
    case .working, .quiet, .backgroundWait: return .muted
    }
  }
}

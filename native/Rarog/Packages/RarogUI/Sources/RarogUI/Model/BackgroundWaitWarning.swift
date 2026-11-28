import Foundation
import RarogContract
import RarogCore

// The warning of a subagent that has waited long on its own background command: the stage comes from the server
// (`BackgroundTaskRules.ownCommandWait(of:in:)`, `long` from 30 minutes, `stuck` from an hour); this file only says it.
// In the "in the background" section the warning takes the place of the row's state line ("waiting 47m on: pgrep,
// sleep"), and the background pill gets the warning mark of the strongest wait. Pure functions, tested on macOS.
// Owner: header.

/// The warning line of one subagent row: how long the subagent has stood and on which tools, and its stage's mark.
public struct BackgroundWaitWarning: Sendable, Equatable {
  /// The stage that warns: `long` or `stuck`.
  public let stage: OwnCommandWait
  /// The start of the standby (`BackgroundTaskRow.standbySince`); `nil` = the server's time is not a time.
  public let since: Date?
  /// The tools summaries of the subagent's own commands (`CommandTools.summary`), each once, in list order.
  public let tools: String

  /// The colour of a warning at both stages, the waiting colour; the stages differ by ``mark(_:)``. The hourglass of a
  /// waiting subagent takes it in place of its smoked green, here and on the session row's stage line.
  public static let tone: StatusTone = .waiting

  /// `nil` below `long` and without a stage. Without own commands to name the tools are the word "command".
  init?(_ stage: OwnCommandWait?, since: Date?, own: [OwnTaskRow]) {
    guard let stage = Self.warning(stage) else { return nil }
    self.stage = stage
    self.since = since
    var seen = Set<String>()
    // Only the tools summary: a command the summary does not recognize is the word "command", never its text.
    let names = own.map { $0.rawCommand.flatMap(CommandTools.summary) ?? UICopy.backgroundKind(.command) }
      .filter { seen.insert($0).inserted }
    tools = names.isEmpty ? UICopy.backgroundKind(.command) : UICopy.list(names, .comma)
  }

  /// The stage that warns; `short` and no stage do not warn.
  static func warning(_ stage: OwnCommandWait?) -> OwnCommandWait? {
    switch stage {
    case .long?, .stuck?: stage
    case .short?, nil: nil
    }
  }

  /// The SF Symbol of a warning stage, so `long` and `stuck` differ by shape: `timer` at `long` (no hourglass variant,
  /// which would read as the plain wait), the decision's mark at `stuck`. `short` never warns (``warning(_:)``); it
  /// shares the `long` arm only because the switch over the wire enum must be complete.
  public static func mark(_ stage: OwnCommandWait) -> String {
    switch stage {
    case .short, .long: "timer"
    case .stuck: StateGlyph.mark(.waiting) ?? "exclamationmark"
    }
  }

  /// The SF Symbol before the line.
  public var mark: String { Self.mark(stage) }

  /// "waiting 47m on: pgrep, sleep"; the counter runs from the standby, like the row's own counter.
  public func text(now: Date) -> String {
    UICopy.waitWarning(since: since.map { RelativeTime.short(since: $0, now: now) }, tools: tools)
  }

  /// "waiting a long time on: pgrep, sleep, for 47 minutes", "stuck on: pgrep, sleep, for 1 hour".
  public func spoken(now: Date) -> String {
    UICopy.waitWarningSpoken(
      stuck: stage == .stuck, tools: tools, since: since.map { RelativeTime.spokenSince(since: $0, now: now) })
  }
}

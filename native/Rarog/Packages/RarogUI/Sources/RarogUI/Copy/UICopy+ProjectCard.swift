import Foundation

// Texts of the project card's header: the groups of the folded card's line of dots. Owner: list and projects.
extension UICopy {
  // MARK: Line of state dots of a folded project card

  /// "2 failed": agents stopped on an error or a plan limit.
  public static func cardDotsFailed(_ count: Int) -> String { L("tree.cardDots.failed", count) }
  /// "2 waiting": agents waiting for the owner.
  public static func cardDotsWaiting(_ count: Int) -> String { L("tree.cardDots.waiting", count) }
  /// "2 done": agents with an unread result.
  public static func cardDotsUnread(_ count: Int) -> String { L("tree.cardDots.unread", count) }
  /// "2 working": agents at work.
  public static func cardDotsWorking(_ count: Int) -> String { L("tree.cardDots.working", count) }
  /// "2 idle": agents read and idle.
  public static func cardDotsQuiet(_ count: Int) -> String { L("tree.cardDots.quiet", count) }
  /// "2 merged": threads their coordinator merged.
  public static func cardDotsMerged(_ count: Int) -> String { L("tree.cardDots.merged", count) }
}

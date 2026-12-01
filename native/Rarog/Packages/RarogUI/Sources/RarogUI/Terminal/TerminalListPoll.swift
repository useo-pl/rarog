import Foundation

// When the terminal list poll runs: the one condition `TerminalListWatch` hands to `RarogStore.watchTerminals`.
// Logic without SwiftUI, tested on macOS. Owner: terminal.

/// The terminal list poll's condition.
enum TerminalListPoll {
  /// The poll runs while a terminals row or a terminal can stand on screen: a screen other than the Inbox (a project
  /// screen, or no screen: the list alone), the list beside the Inbox in a regular-width window (its expanded project
  /// cards end with their terminals row), or the open session search window, whose rows carry the terminals of every
  /// project. The phone's Inbox hides the list, and so does a collapsed list beside the Inbox on an iPad: no poll.
  ///
  /// - Parameters:
  ///   - detail: the detail column's route (`nil`: no screen, the list alone).
  ///   - regularWidth: the window's horizontal size class is regular (an iPad window wide enough for two columns).
  ///   - listHidden: the list column is collapsed beside a screen (`RarogNavigation.listHidden`).
  ///   - searchWindowShown: the session search window is open.
  static func watches(
    detail: RarogNavigation.Detail?, regularWidth: Bool, listHidden: Bool, searchWindowShown: Bool
  ) -> Bool {
    let listBeside = regularWidth && !listHidden
    return detail != .inbox || listBeside || searchWindowShown
  }
}

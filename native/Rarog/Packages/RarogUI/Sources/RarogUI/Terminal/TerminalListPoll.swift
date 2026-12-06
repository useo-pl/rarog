import Foundation

// When the terminal list poll runs: the one condition `TerminalListWatch` hands to `RarogStore.watchTerminals`.
// Logic without SwiftUI, tested on macOS. Owner: terminal.

/// The terminal list poll's condition.
enum TerminalListPoll {
  /// The poll runs while a terminals row or a terminal can stand on screen: a screen other than the Inbox (a project
  /// screen, or no screen: the list alone), the list beside the Inbox in a regular-width window (its expanded project
  /// cards end with their terminals row), or the open session search window, whose rows carry the terminals of every
  /// project. The phone's Inbox hides the list, and so do a collapsed list and a closed drawer beside the Inbox: no poll.
  ///
  /// - Parameters:
  ///   - detail: the detail column's route (`nil`: no screen, the list alone).
  ///   - listOnScreen: the list stands on screen: alone, beside the screen or as the open drawer
  ///     (`RarogNavigation.listOnScreen`).
  ///   - searchWindowShown: the session search window is open.
  static func watches(detail: RarogNavigation.Detail?, listOnScreen: Bool, searchWindowShown: Bool) -> Bool {
    detail != .inbox || listOnScreen || searchWindowShown
  }
}

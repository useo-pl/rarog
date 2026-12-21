import Foundation
import RarogCore

// The session search window (Cmd+K, the magnifier, a tap on the current tab, the siblings chip): the tabs of all
// projects, or of one.
// Owner: shortcuts.
extension UICopy {
  /// The window's name for VoiceOver (modal container).
  public static var searchLabel: String { L("search.label") }
  /// VoiceOver hint on the siblings chip: activating it opens the window scoped to its project.
  public static var searchTabHint: String { L("search.tabHint") }
  /// VoiceOver hint on the current tab: activating it opens the global window, recently visited sessions first.
  public static var searchTabHintRecent: String { L("search.tabHintRecent") }
  /// The pill beside the row of the tab on screen.
  public static var searchHere: String { L("search.here") }
  /// The placeholder of the window's text field, also its VoiceOver label.
  public static var searchPlaceholder: String { L("search.placeholder") }

  /// The chip before the text field of a window scoped to a project: "in harbor".
  public static func searchScope(_ project: String) -> String { L("search.scope", project) }

  /// The separator between the project and the branch (or the slot) under a row's name: the list's dot.
  static var searchDot: String { L("app.list.dot") }

  /// VoiceOver label of a project row's Terminal button: "New Terminal in harbor".
  public static func searchProjectTerminal(_ project: String) -> String { L("search.projectTerminal", project) }

  /// VoiceOver after the number of rows changed: "Results: 3".
  public static func searchResults(_ count: Int) -> String { L("search.results", count) }

  /// The typed text matches no tab.
  public static var searchNoMatch: String { L("search.empty.noMatch") }
  /// A scoped window over a project without tabs, with an empty field.
  public static var searchEmptyProject: String { L("search.empty.project") }
  /// No project has a tab, with an empty field.
  public static var searchEmptyAll: String { L("search.empty.all") }
  /// Under the only row of a scoped window when it is the tab on screen.
  public static var searchOnlyCurrent: String { L("search.onlyCurrent") }

  /// Footer hints of the window that holds the keyboard: the key and what it does. Tab scopes the window to the
  /// selected row's project; in a scoped window Backspace on the empty field goes back to all projects. Option+Return
  /// starts a terminal in the selected row's project; `terminal: false` leaves that hint out (a footer too narrow).
  public static func searchHints(scoped: Bool, terminal: Bool = true) -> [(key: String, action: String)] {
    [("↑↓", L("search.hints.select")), ("↩", L("search.hints.go"))]
      + (terminal ? [("⌥↩", L("search.hints.terminal"))] : [])
      + [
        scoped ? ("⌫", L("search.hints.unscope")) : ("tab", L("search.hints.scope")),
        ("esc", L("search.hints.close")),
      ]
  }
}

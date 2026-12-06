import Foundation
import RarogCore

// Menu shortcut traces for `client.log`: Cmd+L and a skipped second call of any shortcut. There is no trace of every
// screen change: it would eat the trace budget. Only the ends of paths.
extension DiagnosticsTrace {
  /// „skrót Cmd+L: do …/rarog" albo „skrót Cmd+L: brak celu".
  public static func previousProject(target: String?) -> String {
    "skrót Cmd+L: " + (target.map { "do \(shortSessionId($0))" } ?? "brak celu")
  }

  /// A second call of the same menu shortcut press, skipped (`RarogNavigation.shortcutRepeatWindow`): “shortcut ⌘F:
  /// second call of the same press after 0 ms, skipped”. The gap tells a redrawn menu (same millisecond) from key repeat.
  public static func shortcutRepeat(_ shortcut: RarogShortcut, afterMs: Int) -> String {
    "shortcut \(shortcutName(shortcut)): second call of the same press after \(afterMs) ms, skipped"
  }

  private static func shortcutName(_ shortcut: RarogShortcut) -> String {
    switch shortcut {
    case .tab: "⌘digit"
    case .previousProject: AppShortcut.previousProject.glyphs
    case .newSession: AppShortcut.newSession.glyphs
    case .newTerminal: AppShortcut.newTerminal.glyphs
    case let .popup(role): (role == .lazygit ? AppShortcut.popupLazygit : AppShortcut.popupShell).glyphs
    case .toggleList: AppShortcut.toggleList.glyphs
    case .toggleInspector: AppShortcut.toggleInspector.glyphs
    case .note: AppShortcut.note.glyphs
    case .toggleRead: AppShortcut.toggleRead.glyphs
    case .listFilter: "⌥⌘digit"
    case .listHidesIdle: "⌥⌘0"
    }
  }
}

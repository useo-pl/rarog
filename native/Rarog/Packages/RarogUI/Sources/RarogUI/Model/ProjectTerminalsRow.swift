import Foundation
import RarogContract
import RarogCore

// The terminals row at the end of an expanded project card and the rows it unfolds under itself: which terminals
// stand there, their labels, the quiet line of a terminal row, and which card's terminals stand unfolded. The view
// (`Views/List/TreeTerminalsRow`) only draws. Owner: list and terminal.

/// The last line of an expanded project card: the project's shell terminals, counted and named ("2 terminals" and
/// "bench-logs, zsh"). A tap unfolds their rows under it, inside the card (``unfolded``).
public struct ProjectTerminalsRowModel: Sendable, Equatable {
  /// The project's directory, as the header above has it (`ProjectRowModel.cwd`).
  public let cwd: String
  public let project: String
  /// The project's shell terminals by slot (`AppState.projectTerminals`).
  public let entries: [TerminalListEntry]

  public var countText: String { UICopy.terminalRowCount(entries.count) }
  public var namesText: String { UICopy.terminalRowNames(entries) }
  /// The row for the reader: the count and the names in one element.
  public var spoken: String { UICopy.list([countText, namesText], .comma) }

  /// The rows the terminals row unfolds under itself, each a list row of the card: a row per terminal, then "New
  /// terminal". The project's pop-up window has no row here: Cmd+F and the menu bar open it.
  public var unfolded: [ProjectTreeRow] {
    entries.enumerated().map { index, entry in
      .terminal(ProjectTerminalRowModel(cwd: cwd, project: project, entry: entry, leadsGroup: index == 0))
    } + [.newTerminal(ProjectTerminalActionRowModel(cwd: cwd, project: project))]
  }

  /// The quiet line under a terminal row's name: the process, only under a name the user gave (without one the name
  /// already is the process, and the line would say it twice); `nil` = no line.
  public static func detail(_ entry: TerminalListEntry) -> String? {
    guard entry.name?.isEmpty == false, !entry.proc.isEmpty else { return nil }
    return entry.proc
  }
}

/// One terminal's row under its card's unfolded terminals row.
public struct ProjectTerminalRowModel: Sendable, Equatable {
  /// The card's project (`ProjectTerminalsRowModel.cwd`).
  public let cwd: String
  public let project: String
  public let entry: TerminalListEntry
  /// The first of the card's unfolded terminals: its row names the group for VoiceOver, the others do not repeat it.
  public let leadsGroup: Bool
}

/// "New terminal" under a card's unfolded terminals: the card's project.
public struct ProjectTerminalActionRowModel: Sendable, Equatable {
  public let cwd: String
  public let project: String
}

/// The terminal whose row is the rename field, and the number of the edit it serves (`SessionRenameField.edit`).
public struct TerminalRenameEdit: Sendable, Equatable {
  public let id: String
  public let edit: Int
}

/// The terminals unfolded under the terminals row of a project card, and the terminal whose row is the rename field.
/// One card's at a time; the navigation keeps it (`RarogNavigation.terminalMenu`), and the list's rows follow it
/// (`RarogNavigation.treeRows`).
public struct TerminalMenuState: Sendable, Equatable {
  /// The project of the card whose row unfolded its terminals (`ProjectTerminalsRowModel.cwd`).
  public let cwd: String
  public private(set) var renaming: TerminalRenameEdit?
  /// Edits begun in this section: a new edit of the same terminal starts the field over.
  private var edits = 0

  public init(cwd: String) {
    self.cwd = cwd
  }

  /// A tap on the terminals row of the card `cwd`: its terminals unfold, a second tap folds them, and a tap on another
  /// card's row unfolds that card's instead.
  public static func toggled(_ state: TerminalMenuState?, cwd: String) -> TerminalMenuState? {
    state?.cwd == cwd ? nil : TerminalMenuState(cwd: cwd)
  }

  /// The terminals a fold's second step leaves unfolded, read when that step runs: the card `target` names (`nil` =
  /// none), with the state `current` kept when it already names that card, so a rename begun or a list kept between
  /// the steps stays; otherwise a fresh state for the card.
  public static func settled(_ current: TerminalMenuState?, target: String?) -> TerminalMenuState? {
    guard let target else { return nil }
    if let current, current.cwd == target { return current }
    return TerminalMenuState(cwd: target)
  }

  /// Cards folded by hand: the terminals of one of them fold with it, so the card unfolds again without them.
  public static func folding(_ state: TerminalMenuState?, cwds: [String]) -> TerminalMenuState? {
    guard let state, cwds.contains(state.cwd) else { return state }
    return nil
  }

  /// Rename on a terminal row (its context menu, a double tap): the row turns into the rename field.
  public mutating func beginRename(_ id: String) {
    edits += 1
    renaming = TerminalRenameEdit(id: id, edit: edits)
  }

  /// Return, Esc or Cancel in the field: the row is a row again.
  public mutating func endRename() {
    renaming = nil
  }

  /// The card's terminals as the list now has them: a field whose terminal is gone ends, so no field waits for a
  /// terminal that a later list brings back.
  public mutating func keep(_ entries: [TerminalListEntry]) {
    guard let id = renaming?.id, !entries.contains(where: { $0.id == id }) else { return }
    renaming = nil
  }
}

extension RarogNavigation {
  /// The selection plate among a card's terminals rows: a terminal's row while the detail shows that terminal. The
  /// terminals row takes it only folded, while one of its terminals is on screen, because no row of that terminal
  /// stands then; unfolded the plate belongs to the terminal's own row under it. A collapsed card has neither row, so
  /// its header takes the plate while one of the project's terminals is on screen, whatever terminals stay unfolded
  /// in memory; expanding the card hands the plate to the row. A terminal an agent stands in leaves the plate to the
  /// agent's row (``listSelection(_:)``), so neither the folded row nor the header doubles it.
  func showsTerminalSelection(_ row: ProjectTreeRow, state: AppState) -> Bool {
    switch row {
    case let .header(header):
      guard header.collapsed, listSelection(state) == nil, let id = currentTerminalId else { return false }
      return state.projectTerminals(header.row.cwd).contains { $0.id == id }
    case let .terminal(model):
      return currentTab(state) == .terminal(model.entry.id)
    case let .terminals(model):
      guard terminalMenu?.cwd != model.cwd, listSelection(state) == nil, let id = currentTerminalId else {
        return false
      }
      return model.entries.contains { $0.id == id }
    case .session, .emptyFilter, .newTerminal, .idleHidden:
      return false
    }
  }
}

extension Array where Element == ProjectTreeRow {
  /// The same rows with a terminals row after the last row of every expanded project that has shell terminals. A
  /// collapsed card has none, and neither has a project without terminals or a server with the terminal off
  /// (`AppState.projectTerminals` is empty then).
  func withTerminalRows(_ state: AppState) -> [ProjectTreeRow] {
    var out: [ProjectTreeRow] = []
    var open: ProjectTreeHeaderModel?
    func close() {
      guard let header = open, !header.collapsed else { return }
      let entries = state.projectTerminals(header.row.cwd)
      guard !entries.isEmpty else { return }
      out.append(.terminals(ProjectTerminalsRowModel(cwd: header.row.cwd, project: header.row.name, entries: entries)))
    }
    for row in self {
      switch row {
      case let .header(header):
        close()
        open = header
      case .emptyFilter, .idleHidden:
        close()
        open = nil
      case .session, .terminals, .terminal, .newTerminal:
        break
      }
      out.append(row)
    }
    close()
    return out
  }

  /// The same rows with the terminals of the card `menu` names under its terminals row
  /// (``ProjectTerminalsRowModel/unfolded``). No menu, or no terminals row of that card (collapsed, a filter segment,
  /// no terminals), adds nothing.
  func unfoldingTerminals(_ menu: TerminalMenuState?) -> [ProjectTreeRow] {
    guard let menu, let index = firstIndex(where: { $0.id == .terminals(menu.cwd) }),
          case let .terminals(model) = self[index]
    else { return self }
    var out = self
    out.insert(contentsOf: model.unfolded, at: index + 1)
    return out
  }
}

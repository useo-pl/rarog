import Foundation
import RarogContract
import RarogCore

// The terminals row at the end of an expanded project card and the menu it opens: which terminals stand there, their
// labels and the quiet line of a menu row. The view (`Views/List/TreeTerminalsRow`) only draws. Owner: list and
// terminal.

/// The last line of an expanded project card: the project's shell terminals, counted and named ("2 terminals" and
/// "bench-logs, zsh"). A tap opens their menu.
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

  /// The quiet line under a menu row's name: the process, only under a name the user gave (without one the name
  /// already is the process, and the line would say it twice); `nil` = no line.
  public static func detail(_ entry: TerminalListEntry) -> String? {
    guard entry.name?.isEmpty == false, !entry.proc.isEmpty else { return nil }
    return entry.proc
  }
}

/// The terminal whose menu row is the rename field, and the number of the edit it serves (`SessionRenameField.edit`).
public struct TerminalRenameEdit: Sendable, Equatable {
  public let id: String
  public let edit: Int
}

/// The terminals menu standing under the terminals row of a project card, and the terminal whose row is the rename
/// field. One menu at a time; the navigation keeps it (`RarogNavigation.terminalMenu`) so the row, the menu and its
/// popover read one value.
public struct TerminalMenuState: Sendable, Equatable {
  /// The project of the card whose row opened the menu (`ProjectTerminalsRowModel.cwd`).
  public let cwd: String
  public private(set) var renaming: TerminalRenameEdit?
  /// Edits begun in this menu: a new edit of the same terminal starts the field over.
  private var edits = 0

  public init(cwd: String) {
    self.cwd = cwd
  }

  /// The pencil of a menu row: the row turns into the rename field.
  public mutating func beginRename(_ id: String) {
    edits += 1
    renaming = TerminalRenameEdit(id: id, edit: edits)
  }

  /// Return, Esc or Cancel in the field: the row is a row again.
  public mutating func endRename() {
    renaming = nil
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
      case .emptyFilter:
        close()
        open = nil
      case .session, .terminals:
        break
      }
      out.append(row)
    }
    close()
    return out
  }
}

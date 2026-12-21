import Foundation
import RarogContract
import RarogCore

// The session search window: what a row shows. The rows are the machine's (`SessionSearchMachine.results`: the tabs
// of all projects, ranked or in the empty-field order); a row reads its session live from the state, so a change of
// state changes the dot and the words in place. A session row: the name with its matched parts, "project · branch",
// the state word and the time, the ring of a fresh unread result and the scheduled-task clock as on the list; a
// terminal row: the tab label and "project · slot". A Rarog terminal with an agent inside shows that agent's session.
// Owner: shortcuts.
//
// The matched parts (`SessionSearchMatch.highlights`) are ranges into the entry's own strings (`SessionSearchEntry`
// name, project, branch), never into a text the row builds from them: the row cuts exactly those strings into runs
// and adds the rest (the `#n` of a repeated name, the separators) as plain runs around them.

/// A piece of a row's text: a part the query matched, or not.
public struct SessionSearchRun: Sendable, Equatable {
  public let text: String
  public let matched: Bool

  public init(_ text: String, matched: Bool = false) {
    self.text = text
    self.matched = matched
  }
}

extension [SessionSearchRun] {
  /// The runs as one string.
  public var text: String { map(\.text).joined() }
}

public enum SessionSearchHighlight {
  /// `text` cut into runs at `ranges`, which must be indices into this same string. The ranges may come in any order
  /// and overlap; a range outside the string is dropped, and a matched run always holds whole characters, so a
  /// composed character or an emoji is never split.
  public static func runs(_ text: String, _ ranges: [Range<String.Index>]) -> [SessionSearchRun] {
    let characters = Array(text)
    guard !characters.isEmpty else { return [] }
    var matched = [Bool](repeating: false, count: characters.count)
    for range in ranges where range.lowerBound >= text.startIndex && range.upperBound <= text.endIndex {
      // Character offsets; a bound inside a character falls back to that character's start.
      let lower = text[..<range.lowerBound].count
      let upper = min(text[..<range.upperBound].count, characters.count)
      guard lower < upper else { continue }
      for offset in lower..<upper { matched[offset] = true }
    }
    var runs: [SessionSearchRun] = []
    var start = 0
    for end in 1...characters.count where end == characters.count || matched[end] != matched[start] {
      runs.append(SessionSearchRun(String(characters[start..<end]), matched: matched[start]))
      start = end
    }
    return runs
  }
}

/// A row of the search window.
public struct SessionSearchRow: Sendable, Equatable, Identifiable {
  public enum Content: Sendable, Equatable {
    case session(SessionRowModel)
    /// A project terminal without an agent: its slot name ("Terminal 1") when known, and whether it runs.
    case terminal(slot: String?, running: Bool)
  }

  /// The tab the row stands for: its identity, the selection and the jump.
  public let tab: ProjectTabRef
  /// The tab's identity on the bar (`ProjectTabModel.id`): the session id, `term.<id>` for a terminal.
  public let key: String
  /// The tab's name the query searched (`SessionSearchEntry.name`): the session's name without `#n`, the terminal's
  /// tab label.
  public let name: String
  /// The project's name.
  public let project: String
  /// The session's branch; `nil` for a terminal.
  public let branch: String?
  public let content: Content
  /// The tab on screen — the "you're here" pill.
  public let isCurrent: Bool
  /// The matched parts of ``name``, ``project`` and ``branch`` (ranges into those strings); empty without a query.
  public let highlights: [SessionSearchField: [Range<String.Index>]]

  public var id: ProjectTabRef { tab }

  /// The session row model; `nil` for a bare terminal.
  public var session: SessionRowModel? {
    if case let .session(row) = content { return row }
    return nil
  }

  /// A Rarog terminal with an agent inside: the terminal's tab showing the agent's session.
  public var hostsSession: Bool {
    if case .terminal = tab, session != nil { return true }
    return false
  }

  /// The title: the name with its matched parts, then `#n` of a repeated session name.
  public var titleRuns: [SessionSearchRun] {
    var runs = SessionSearchHighlight.runs(name, highlights[.name] ?? [])
    if let ordinal = session?.ordinal { runs.append(SessionSearchRun(" #\(ordinal)")) }
    return runs
  }

  /// The title as plain text: a session's "name #n" (`SessionRowModel.treeTitle`), a terminal's tab label.
  public var title: String { titleRuns.text }

  /// The line under the title: "project · branch" of a session, "project · Terminal 1" of a bare terminal, with the
  /// matched parts of the project and the branch.
  public var detailRuns: [SessionSearchRun] {
    var runs = SessionSearchHighlight.runs(project, highlights[.project] ?? [])
    let dot = SessionSearchRun(UICopy.searchDot)
    switch content {
    case .session:
      if let branch, !branch.isEmpty { runs += [dot] + SessionSearchHighlight.runs(branch, highlights[.branch] ?? []) }
    case let .terminal(slot, _):
      if let slot { runs += [dot, SessionSearchRun(slot)] }
    }
    return runs
  }

  /// The row in one sentence for VoiceOver: the name, the project, then the state (a session) or the slot and
  /// "running" (a terminal); "you're here" on the current tab.
  public func spoken(now: Date) -> String {
    let base: String =
      switch content {
      case let .session(row):
        row.spoken(now: now, opening: [name] + (row.ordinal.map { [UICopy.ordinalSpoken($0)] } ?? []) + [project])
      case let .terminal(slot, running):
        UICopy.list([name, project] + [slot, running ? UICopy.terminalRunning : nil].compactMap(\.self), .comma)
      }
    return isCurrent ? UICopy.list([base, UICopy.searchHere], .comma) : base
  }
}

/// A project row of the search window: "New Session · project" and a Terminal button.
public struct SessionSearchProjectRow: Sendable, Equatable, Identifiable {
  /// The project's directory: the row's identity and where it starts something.
  public let cwd: String
  /// The project's name as the list shows it.
  public let name: String
  /// The matched part of ``name``; empty for the project of a Tab scope the query does not name.
  public let highlights: [Range<String.Index>]
  /// The project's short path (`~/work/harbor`) when another project the window knows has the same name, as the
  /// list's project rows show it; `nil` otherwise. Shown and read, never matched.
  public let path: String?

  public var id: SessionSearchItem { .project(cwd) }

  /// "New Session · harbor", with the matched part of the name.
  public var titleRuns: [SessionSearchRun] {
    [SessionSearchRun(UICopy.newSessionTitle), SessionSearchRun(UICopy.searchDot)]
      + SessionSearchHighlight.runs(name, highlights)
  }

  /// The row for VoiceOver and as the button's label: the action, a comma, the project, and its path when it tells
  /// two projects of one name apart.
  public var spoken: String { UICopy.list([UICopy.newSessionTitle, name] + (path.map { [$0] } ?? []), .comma) }

  /// The Terminal button for VoiceOver: "New Terminal in harbor", and the path when it tells the project apart.
  public var terminalSpoken: String {
    UICopy.list([UICopy.searchProjectTerminal(name)] + (path.map { [$0] } ?? []), .comma)
  }
}

public enum SessionSearchRows {
  /// The project rows of the window in the machine's order, best first. A name that more than one of the window's
  /// projects carries brings each row's short path, also when only one of them is a row now.
  public static func projectRows(_ machine: SessionSearchMachine) -> [SessionSearchProjectRow] {
    let names = Dictionary(grouping: machine.projects, by: \.name).mapValues(\.count)
    return machine.projectRows.map { match in
      SessionSearchProjectRow(
        cwd: match.id, name: match.name, highlights: match.highlights,
        path: (names[match.name] ?? 0) > 1 ? PathText.shortPath(match.id) : nil)
    }
  }

  /// The secondary text and the Cmd key of a row go `muted` on the selection plate and the hover fill over the glass,
  /// where `muted2` falls under 4.5:1 (`PaletteContrastTests`). Elsewhere `muted2`.
  static func mutedSecondary(selected: Bool, hovered: Bool) -> Bool {
    selected || hovered
  }

  /// The window's name for VoiceOver: "Session Search", and the scope chip of a scoped window.
  public static func label(scope: String?) -> String {
    UICopy.list([UICopy.searchLabel] + (scope.map { [chip(scope: $0)] } ?? []), .comma)
  }

  /// The scope chip: "in harbor"; the window is scoped by directory, the chip names its project.
  public static func chip(scope cwd: String) -> String { UICopy.searchScope(ProjectPath.name(cwd)) }

  /// The note in place of the rows, or `nil` when there are rows: no match for a typed text, no tab in a scoped
  /// project, no tab at all.
  public static func empty(_ machine: SessionSearchMachine, count: Int) -> String? {
    guard count == 0 else { return nil }
    if !machine.query.isEmpty { return UICopy.searchNoMatch }
    return machine.scope == nil ? UICopy.searchEmptyAll : UICopy.searchEmptyProject
  }

  /// What VoiceOver hears after the number of rows changed: the count, or the note of an empty window.
  public static func countSpoken(_ machine: SessionSearchMachine, count: Int) -> String {
    empty(machine, count: count) ?? UICopy.searchResults(count)
  }

  /// The Cmd digit of every tab of the bar on screen, keyed by tab: the numbering of the command menu
  /// (`RarogNavigation.tabNumbering`), so a row keeps its own key when a query re-ranks
  /// the rows, and a row of another project has none. Empty without a hardware keyboard.
  @MainActor
  public static func keys(
    _ navigation: RarogNavigation, state: AppState, hardwareKeyboard: Bool
  ) -> [ProjectTabRef: Int] {
    navigation.tabNumbering(state).digits(hardwareKeyboard: hardwareKeyboard)
  }

  /// A row's key: "⌘3", the glyphs of the command menu.
  public static func keyLabel(_ digit: Int) -> String {
    AppShortcut.glyphs(key: .character(Character(String(digit))), modifiers: .command)
  }

  /// The row the line between the project's sessions and its terminals stands before: the first terminal after at
  /// least one session, only while the rows keep the bar's order (scoped, empty field); `nil` otherwise.
  public static func divider(_ machine: SessionSearchMachine) -> ProjectTabRef? {
    guard machine.scope != nil, machine.query.isEmpty else { return nil }
    guard let index = machine.rows.firstIndex(where: { if case .terminal = $0 { true } else { false } }), index > 0
    else { return nil }
    return machine.rows[index]
  }

  /// The project row the line between the results and the project rows stands above on screen, or `nil`: the line
  /// stands only while both groups are drawn. `tabs` is the number of tab rows drawn (a row whose session left the
  /// state is not). The field on top draws the project rows after the results, so the line goes above the first; the
  /// phone draws them reversed under the results, so above the last. The line is no row: no selection, no count.
  public static func projectsLine(_ machine: SessionSearchMachine, tabs: Int) -> String? {
    guard tabs > 0 else { return nil }
    return (machine.rowsBottomUp ? machine.projectRows.last : machine.projectRows.first)?.id
  }

  /// Rows of the window in the machine's order, live: the words and dots of the sessions from the state.
  public static func rows(_ machine: SessionSearchMachine, state: AppState) -> [SessionSearchRow] {
    let ordinals = state.duplicateOrdinals
    return machine.results.compactMap { match in
      machine.entry(match.id).flatMap { entry in
        row(
          entry, highlights: match.highlights, current: entry.tab == machine.current, state: state,
          ordinals: ordinals)
      }
    }
  }

  /// The row of an entry; `nil` when its session is gone from the state.
  public static func row(
    _ entry: SessionSearchEntry, highlights: [SessionSearchField: [Range<String.Index>]] = [:], current: Bool,
    state: AppState
  ) -> SessionSearchRow? {
    row(entry, highlights: highlights, current: current, state: state, ordinals: state.duplicateOrdinals)
  }

  private static func row(
    _ entry: SessionSearchEntry, highlights: [SessionSearchField: [Range<String.Index>]], current: Bool,
    state: AppState, ordinals: [String: Int]
  ) -> SessionSearchRow? {
    let content: SessionSearchRow.Content
    if let id = entry.session {
      guard let session = state.sessions[id] else { return nil }
      content = .session(SessionRowModel(
        session, ordinal: ordinals[id], listStale: state.listStale, turnStage: state.turnStage[id],
        showsProject: false, freshResult: state.freshResult(session)))
    } else if case let .terminal(id) = entry.tab {
      let terminal = state.terminals.entries.first { $0.id == id }
      let slot = terminal.flatMap { $0.slot > 0 ? UICopy.terminalSlotName($0.slot) : nil }
      content = .terminal(slot: slot, running: terminal?.live == true)
    } else {
      return nil
    }
    return SessionSearchRow(
      tab: entry.tab, key: entry.key, name: entry.name, project: entry.project, branch: entry.branch,
      content: content, isCurrent: current, highlights: highlights)
  }
}

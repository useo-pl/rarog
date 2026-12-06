import Foundation
import RarogContract
import RarogCore

// Wiersze drzewa projektów listy: nagłówek projektu i wiersz agenta bez członu projektu.
// Kolejność, skład i widoczność liczy rdzeń (`AppState.projectTree`); tu jest tylko prezentacja. Właściciel: lista
// i projekty.

/// Nagłówek projektu w drzewie: treść wiersza karty PROJEKTY (nazwa, licznik w kolorze najpilniejszego stanu, gałąź
/// z rozjazdem, ścieżka przy niejednoznacznej nazwie; „otwarty” i „cel Cmd+L” tylko dla czytnika) oraz zwinięcie.
public struct ProjectTreeHeaderModel: Sendable, Equatable, Identifiable {
  public let row: ProjectRowModel
  /// Zwinięty na tym urządzeniu (projekt bez sesji nigdy — nie ma czego zwijać).
  public let collapsed: Bool
  /// Ilu agentów widać pod nagłówkiem.
  public let shown: Int
  /// Pinned on this device (``PinnedProjects``): a pin glyph after the name and "pinned" in the reader's value.
  public var pinned = false
  /// The state dots of all the project's agents (`ProjectTreeHeader.aggregate`); a collapsed card shows them.
  public var aggregate = ProjectCardAggregate([])

  public var id: String { row.cwd }

  /// Strzałka zwijania istnieje tylko przy projekcie z sesjami.
  public var collapsible: Bool { row.agents > 0 }

  /// Wartość dla czytnika: „zwinięty, widać 1 z 3”, „rozwinięty”; an open project without sessions says "no agents"
  /// (``emptyLine``). A pinned project
  /// says "pinned" before that. A folded card then names every group of its line of dots (``dots``), so the reader
  /// hears the states its hidden rows carry, also the groups the line has no room to draw; an unfolded card names
  /// none, its rows say their states.
  public var spokenValue: String {
    var parts: [String] = []
    if pinned { parts.append(UICopy.treePinnedValue) }
    if let emptyLine { parts.append(emptyLine) }
    if collapsible {
      parts.append(collapsed ? UICopy.treeCollapsedValue(shown: shown, total: row.agents) : UICopy.treeExpandedValue)
      if collapsed { parts += dots.map(\.text) }
    }
    return UICopy.list(parts, .comma)
  }

  /// Etykieta strzałki: co zrobi tap.
  public var toggleLabel: String {
    UICopy.treeToggleLabel(collapse: !collapsed, project: row.name)
  }

  /// Stuknięcie w treść nagłówka (i Return na nagłówku z fokusem): projekt z agentami zwija się albo rozwija jak pod
  /// strzałką, bez ruszania trasy. Projekt bez agentów nie ma czego zwijać, więc wchodzi w projekt.
  public var tap: ProjectTreeHeaderTap {
    collapsible ? .toggle(collapse: !collapsed) : .open
  }
}

/// Skutek stuknięcia w nagłówek projektu (`ProjectTreeHeaderModel.tap`).
public enum ProjectTreeHeaderTap: Sendable, Equatable {
  /// Zwinięcie (`true`) albo rozwinięcie projektu; trasa stoi.
  case toggle(collapse: Bool)
  /// Wejście w projekt (`RarogNavigation.openProject`): zapamiętana zakładka, ostatnio aktywna sesja albo ekran
  /// projektu.
  case open
}

/// Wiersz drzewa: nagłówek projektu albo agent. Tożsamość typowana jak w rdzeniu (`ProjectTreeID`): zaznaczenie
/// nagłówka to jego stuknięcie (`ProjectTreeHeaderModel.tap`), nigdy „sesja o identyfikatorze katalogu”.
public enum ProjectTreeRow: Sendable, Equatable, Identifiable {
  case header(ProjectTreeHeaderModel)
  case session(SessionRowModel)
  /// The sentence of a filter segment no session belongs to, first in the list (`ProjectTreeNode.Kind.emptyFilter`).
  case emptyFilter(ListFilter)
  /// The project's shell terminals, the last line of its expanded card (``ProjectTerminalsRowModel``).
  case terminals(ProjectTerminalsRowModel)
  /// One terminal under its card's unfolded terminals row (``ProjectTerminalRowModel``).
  case terminal(ProjectTerminalRowModel)
  /// "Terminal in a window" under a card's unfolded terminals, with the line above it.
  case terminalWindow(ProjectTerminalActionRowModel)
  /// "New terminal", the last row of a card's unfolded terminals.
  case newTerminal(ProjectTerminalActionRowModel)
  /// The last row under All in the Active only mode: how many idle sessions the mode hides
  /// (`AppState.listIdleCount`) and the way back to all of them.
  case idleHidden(Int)

  public var id: ProjectTreeID {
    switch self {
    case let .header(header): .project(header.row.cwd)
    case let .session(row): .session(row.id)
    case .emptyFilter: .emptyFilter
    case let .terminals(row): .terminals(row.cwd)
    case let .terminal(row): .terminal(row.entry.id)
    case let .terminalWindow(row): .terminalWindow(row.cwd)
    case let .newTerminal(row): .newTerminal(row.cwd)
    case .idleHidden: .idleHidden
    }
  }

  /// A row the card's terminals row unfolds under itself: a terminal or one of the two actions under them.
  public var isUnfoldedTerminal: Bool {
    switch self {
    case .terminal, .terminalWindow, .newTerminal: true
    case .header, .session, .emptyFilter, .terminals, .idleHidden: false
    }
  }

  public var isHeader: Bool {
    if case .header = self { return true }
    return false
  }

  /// Sesja wiersza agenta; nagłówek — `nil`.
  public var sessionId: String? {
    if case let .session(row) = self { return row.id }
    return nil
  }
}

extension Array where Element == ProjectTreeRow {
  /// Nagłówek projektu o tym katalogu; `nil`, gdy drzewo go nie ma.
  public func header(_ cwd: String) -> ProjectTreeHeaderModel? {
    for row in self {
      if case let .header(header) = row, header.row.cwd == cwd { return header }
    }
    return nil
  }
}

/// Which part of its project's card a row draws: every row of a project draws its slice of the card in its own cell
/// (`TreeCardSlice`), so the card changes in the same transaction as the rows on collapse and expand. A project is its
/// header and the rows under it until the next header, collapsed or not: a collapsed project keeps its selected row
/// (and a selected thread's coordinator) on screen inside its card.
public enum TreeCardRole: Sendable, Equatable {
  /// Header of a project with rows under it: rounded top, open bottom.
  case top
  /// A row with another row of its project under it: open top and bottom.
  case middle
  /// The project's last row on screen: open top, rounded bottom.
  case bottom
  /// Header of a project without rows on screen: the whole card.
  case single

  public var roundsTop: Bool { self == .top || self == .single }
  public var roundsBottom: Bool { self == .bottom || self == .single }
}

/// A row's role in the tree's layout: its slice of the project's card and the breath above a header. `layout(_:)`
/// computes it from the order of the rows and the headers' branch line; the rule of equal gaps stands at the constants
/// (`SessionListMetrics`).
public struct ProjectTreeRowLayout: Sendable, Equatable {
  /// The row's slice of its project's card; `nil` for a row outside any card (the filter's sentence).
  public var card: TreeCardRole?
  /// The gap above a header and above the Active only mode's count row (the card or the plate and focus start under
  /// it); the list's first row and an agent — 0.
  public var gapAbove: CGFloat
  /// The row belongs to the active project: the one on screen, or in the stacked list the project of the last visited
  /// session (`ProjectTreeRows.activeCwd`). Its card is the active one (a brighter fill and a rim).
  public var active: Bool

  /// How far the card reaches below the row's cell: `SessionListMetrics.cardBottomPadding` under the card's last row
  /// (a folded card's header too), so the row's plate does not touch the card's bottom edge; 0 elsewhere. The gap
  /// above the next header holds it.
  public var bottomPadding: CGFloat { card?.roundsBottom == true ? SessionListMetrics.cardBottomPadding : 0 }

  public init(card: TreeCardRole? = nil, gapAbove: CGFloat = 0, active: Bool = false) {
    self.card = card
    self.gapAbove = gapAbove
    self.active = active
  }

  /// Roles of the rows in the order of `rows`. A project is its header and the agents under it until the next header;
  /// collapsing changes no breath above a header. `activeCwd` (normalized, like `ProjectRowModel.cwd`) marks the
  /// header and the agents of the active project.
  public static func layout(_ rows: [ProjectTreeRow], activeCwd: String? = nil) -> [ProjectTreeRowLayout] {
    var layouts: [ProjectTreeRowLayout] = []
    var active = false
    for index in rows.indices {
      let rowBelow: Bool = {
        guard index + 1 < rows.count else { return false }
        switch rows[index + 1] {
        case .session, .terminals, .terminal, .terminalWindow, .newTerminal: return true
        case .header, .emptyFilter, .idleHidden: return false
        }
      }()
      switch rows[index] {
      case let .header(header):
        active = activeCwd != nil && header.row.cwd == activeCwd
        // Every card stands the same gap below the one above it, however that card ends. The card above reaches
        // its bottom padding into this gap, drawn past its last cell, so no row's height depends on its place in
        // the card and a fold changes the height of no row that stays.
        let cardAbove = index > 0 && layouts[index - 1].card != nil
        layouts.append(ProjectTreeRowLayout(
          card: rowBelow ? .top : .single,
          gapAbove: index > 0
            ? SessionListMetrics.projectGap + (cardAbove ? SessionListMetrics.cardBottomPadding : 0) : 0,
          active: active))
      case .emptyFilter:
        // The sentence belongs to no project: no card, no gap.
        active = false
        layouts.append(ProjectTreeRowLayout())
      case .idleHidden:
        // The Active only mode's last row belongs to no project, but its pointer and focus plate stand the gap
        // between cards below the row above, as a header's does, so the plate never touches the card above.
        active = false
        let cardAbove = index > 0 && layouts[index - 1].card != nil
        layouts.append(ProjectTreeRowLayout(
          gapAbove: index > 0
            ? SessionListMetrics.projectGap + (cardAbove ? SessionListMetrics.cardBottomPadding : 0) : 0))
      case .session, .terminals, .terminal, .terminalWindow, .newTerminal:
        layouts.append(ProjectTreeRowLayout(card: rowBelow ? .middle : .bottom, active: active))
      }
    }
    return layouts
  }

}

/// Którym gestem człowiek zwinął albo rozwinął projekty drzewa — i czy zaznaczony wiersz ma przy tym stać (lista
/// zostaje w miejscu i tylko rozciąga się w dół, zamiast skakać).
public enum TreeToggleGesture: Sendable, Equatable {
  /// Jeden projekt: strzałka, stuknięcie w treść nagłówka, Return na nagłówku z fokusem, akcja czytnika. Nagłówek
  /// stoi, a wiersze rosną albo znikają pod nim — kotwica milczy, więc zaznaczony wiersz pod projektem jedzie razem
  /// z wierszami.
  case project
  /// „Zwiń wszystkie” albo „Rozwiń wszystkie” z menu nagłówka: zaznaczony wiersz stoi (kotwica).
  case allProjects

  public var holdsSelection: Bool { self == .allProjects }
}

/// A fold between its two steps: the rows it takes from under the folded cards, or from under a card's terminals row,
/// are hidden at once, and a frame later the fold runs, the list removes those rows and the cards below slide up
/// (`ProjectTreeRows.toggle`, `ProjectTreeRows.toggleTerminals`).
struct PendingFold: Equatable {
  /// What the second step does.
  enum Change: Equatable {
    /// Projects fold by a gesture.
    case cards([String], TreeToggleGesture)
    /// The terminals of this card unfold (`nil` = none): a card's terminals fold, or another card's unfold instead.
    /// Only the card: the second step reads the state as it is then (`TerminalMenuState.settled`).
    case terminals(String?)
  }

  let id = UUID()
  let change: Change
  /// The rows hidden in the first step (`RarogNavigation.rowsFoldingAway`).
  let hidden: Set<ProjectTreeID>
}

extension AppState {
  /// Wiersze drzewa w kolejności rdzenia: nagłówki jak karta PROJEKTY, pod nimi widoczni agenci od najstarszego.
  /// `openCwd` i `jumpCwd` jak w `projectRows` („otwarty” i „cel Cmd+L” w etykiecie czytnika). `pinned`, `filter`,
  /// `held` and `expanded` as in `projectTree(collapsed:pinned:filter:held:expanded:hidesIdle:)`; the list passes
  /// them through `RarogNavigation.treeRows`. Under All an expanded card ends with its terminals row
  /// (``withTerminalRows(_:)``), and the card `terminalMenu` names has its terminals under that row
  /// (``unfoldingTerminals(_:)``); a filter segment lists sessions only. `hidesIdle` as in `projectTree`; while it
  /// hides idle sessions under All, the last row counts them (``ProjectTreeRow/idleHidden(_:)``).
  public func projectTreeRows(
    collapsed: CollapsedProjects, pinned: PinnedProjects = PinnedProjects(), openCwd: String?, jumpCwd: String?,
    filter: ListFilter = .all, held: Set<String> = [], expanded: ExpandedCoordinators = ExpandedCoordinators(),
    terminalMenu: TerminalMenuState? = nil, hidesIdle: Bool = false
  ) -> [ProjectTreeRow] {
    let rows = treeNodeRows(
      collapsed: collapsed, pinned: pinned, openCwd: openCwd, jumpCwd: jumpCwd, filter: filter, held: held,
      expanded: expanded, hidesIdle: hidesIdle)
    guard filter == .all else { return rows }
    let all = rows.withTerminalRows(self).unfoldingTerminals(terminalMenu)
    let idle = hidesIdle ? listIdleCount : 0
    return idle > 0 ? all + [.idleHidden(idle)] : all
  }

  private func treeNodeRows(
    collapsed: CollapsedProjects, pinned: PinnedProjects, openCwd: String?, jumpCwd: String?,
    filter: ListFilter, held: Set<String>, expanded: ExpandedCoordinators, hidesIdle: Bool
  ) -> [ProjectTreeRow] {
    let projects = Dictionary(
      projectRows(openCwd: openCwd, jumpCwd: jumpCwd).map { ($0.cwd, $0) },
      uniquingKeysWith: { first, _ in first })
    let ordinals = duplicateOrdinals
    return projectTree(
      collapsed: collapsed, pinned: pinned, filter: filter, held: held, expanded: expanded, hidesIdle: hidesIdle
    ).compactMap { node in
      switch node.kind {
      case let .project(header):
        return projects[header.group.cwd].map {
          .header(ProjectTreeHeaderModel(
            row: $0, collapsed: header.collapsed, shown: header.shown, pinned: pinned.contains(header.group.cwd),
            aggregate: header.aggregate))
        }
      case let .session(session):
        return .session(SessionRowModel(
          session, ordinal: ordinals[session.id], listStale: listStale, turnStage: turnStage[session.id],
          showsProject: false, freshResult: freshResult(session)))
      case let .emptyFilter(filter):
        return .emptyFilter(filter)
      }
    }
  }
}

extension [ProjectTreeRow] {
  /// The list draws these rows as its tree: after the first list, while a session is listed or an open project has a
  /// card without one. Otherwise the list's own sentence stands, also in place of a filter segment's sentence, and the
  /// collection, the scroll anchor and the jump pills get no rows.
  public func showsTree(_ state: AppState) -> Bool {
    state.sessionsLoaded && (!state.sessions.isEmpty || contains(where: \.isHeader))
  }
}

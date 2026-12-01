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

  /// Wartość dla czytnika: „zwinięty, widać 1 z 3”, „rozwinięty”; projekt bez sesji — pusto. A pinned project
  /// says "pinned" before that. A folded card then names every group of its line of dots (``dots``), so the reader
  /// hears the states its hidden rows carry, also the groups the line has no room to draw; an unfolded card names
  /// none, its rows say their states.
  public var spokenValue: String {
    var parts: [String] = []
    if pinned { parts.append(UICopy.treePinnedValue) }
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

  public var id: ProjectTreeID {
    switch self {
    case let .header(header): .project(header.row.cwd)
    case let .session(row): .session(row.id)
    case .emptyFilter: .emptyFilter
    case let .terminals(row): .terminals(row.cwd)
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
  /// Breath above a header (the card, its plates and focus start under it); the list's first row and an agent — 0.
  public var gapAbove: CGFloat
  /// The row belongs to the active project, the one on screen (`RarogNavigation.currentProjectCwd`): its card is
  /// the active one (a brighter fill and a rim).
  public var active: Bool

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
        case .session, .terminals: return true
        case .header, .emptyFilter: return false
        }
      }()
      switch rows[index] {
      case let .header(header):
        active = activeCwd != nil && header.row.cwd == activeCwd
        layouts.append(ProjectTreeRowLayout(
          card: rowBelow ? .top : .single,
          gapAbove: index > 0 ? gapAbove(after: rows[index - 1]) : 0, active: active))
      case .emptyFilter:
        // The sentence belongs to no project: no card, no breath.
        active = false
        layouts.append(ProjectTreeRowLayout())
      case .session, .terminals:
        layouts.append(ProjectTreeRowLayout(card: rowBelow ? .middle : .bottom, active: active))
      }
    }
    return layouts
  }

  /// The breath above a header after the row `previous` (b): `projectGap` after an agent and after a header with a
  /// branch (both end alike, `projectRowBottomPadding`); `emptyHeaderBottomExtra` less (3.5 pt) after a header
  /// without a branch line, which already has that much slack under its name. The branch line does not depend on
  /// collapsing, and collapsing changes the row right above a header only within the same pair (agent ↔ header with a
  /// branch); the exception is a collapsed project with sessions without git.
  static func gapAbove(after previous: ProjectTreeRow) -> CGFloat {
    if case let .header(header) = previous, !header.row.hasMeta {
      return max(0, SessionListMetrics.projectGap - SessionListMetrics.emptyHeaderBottomExtra)
    }
    return SessionListMetrics.projectGap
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

extension AppState {
  /// Wiersze drzewa w kolejności rdzenia: nagłówki jak karta PROJEKTY, pod nimi widoczni agenci od najstarszego.
  /// `openCwd` i `jumpCwd` jak w `projectRows` („otwarty” i „cel Cmd+L” w etykiecie czytnika). `pinned`, `filter`,
  /// `held` and `expanded` as in `projectTree(collapsed:pinned:filter:held:expanded:)`; the list passes them through
  /// `RarogNavigation.treeRows`. Under All an expanded card ends with its terminals row (``withTerminalRows(_:)``); a
  /// filter segment lists sessions only.
  public func projectTreeRows(
    collapsed: CollapsedProjects, pinned: PinnedProjects = PinnedProjects(), openCwd: String?, jumpCwd: String?,
    filter: ListFilter = .all, held: Set<String> = [], expanded: ExpandedCoordinators = ExpandedCoordinators()
  ) -> [ProjectTreeRow] {
    let rows = treeNodeRows(
      collapsed: collapsed, pinned: pinned, openCwd: openCwd, jumpCwd: jumpCwd, filter: filter, held: held,
      expanded: expanded)
    return filter == .all ? rows.withTerminalRows(self) : rows
  }

  private func treeNodeRows(
    collapsed: CollapsedProjects, pinned: PinnedProjects, openCwd: String?, jumpCwd: String?,
    filter: ListFilter, held: Set<String>, expanded: ExpandedCoordinators
  ) -> [ProjectTreeRow] {
    let projects = Dictionary(
      projectRows(openCwd: openCwd, jumpCwd: jumpCwd).map { ($0.cwd, $0) },
      uniquingKeysWith: { first, _ in first })
    let ordinals = duplicateOrdinals
    return projectTree(
      collapsed: collapsed, pinned: pinned, filter: filter, held: held, expanded: expanded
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

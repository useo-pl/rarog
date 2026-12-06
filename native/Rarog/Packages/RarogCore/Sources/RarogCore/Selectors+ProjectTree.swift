import Foundation
import RarogContract

// Drzewo projektów listy: nagłówki projektów w kolejności karty PROJEKTY, pod nimi
// agenci od najstarszego. Czyste odczyty stanu — zwinięte i przypięte projekty podaje pamięć urządzenia
// (``CollapsedProjects``, ``PinnedProjects``), zaznaczenie i ostatnio otwarte wiersze trzyma reduktor
// (`Reducer+List`). Copy i wygląd składa RarogUI.
// Właściciel: lista i projekty.

/// Tożsamość węzła drzewa. Typowana, bo `List(selection:)` bierze DOWOLNY tag za zaznaczenie, a katalog
/// i identyfikator sesji to oba łańcuchy — nagłówek projektu nie może udawać sesji.
public enum ProjectTreeID: Sendable, Hashable {
  case project(String)
  case session(String)
  /// The notice of a filter segment no session belongs to (``ProjectTreeNode/Kind/emptyFilter(_:)``).
  case emptyFilter
  /// The terminals row at the end of the expanded card of the project in this directory (the list's own row, not a
  /// node of the core's tree).
  case terminals(String)
  /// A terminal's row under its card's unfolded terminals row, by the terminal's id (the list's own row).
  case terminal(String)
  /// "Terminal in a window" under the unfolded terminals of the project in this directory (the list's own row).
  case terminalWindow(String)
  /// "New terminal", the last row of the unfolded terminals of the project in this directory (the list's own row).
  case newTerminal(String)
  /// The last row under All in the Active only mode while it hides idle sessions: their count and the way back to
  /// all sessions (the list's own row).
  case idleHidden
}

/// Nagłówek projektu w drzewie: grupa (nazwa, ton licznika, git) i to, ilu jej agentów stoi pod nim.
public struct ProjectTreeHeader: Sendable, Equatable {
  public let group: ProjectGroup
  /// Zwinięty na tym urządzeniu. Projekt bez sesji nie ma czego zwijać — zawsze `false`, nawet gdy jego
  /// katalog został w pamięci zwiniętych.
  public let collapsed: Bool
  /// Ilu agentów widać pod nagłówkiem (czytnik: „zwinięty, widać N z M”).
  public let shown: Int
  /// The state dots of all the project's agents, shown or hidden (``ProjectCardAggregate``).
  public let aggregate: ProjectCardAggregate

  /// Wszyscy agenci projektu, także schowani.
  public var total: Int { group.sessions.count }
}

/// Węzeł drzewa: nagłówek projektu albo wiersz agenta. Widok rysuje je jednym `ForEach` po ``id``.
public struct ProjectTreeNode: Sendable, Equatable, Identifiable {
  public enum Kind: Sendable, Equatable {
    case project(ProjectTreeHeader)
    case session(SessionSummary)
    /// The first row under a filter segment no session belongs to: one sentence for the segment. It is a tree row,
    /// so the collection's items stay the tree's rows (the anchor and the return scroll count them). With
    /// ``ListFilter/all`` it is the Active only mode with nothing on screen.
    case emptyFilter(ListFilter)
  }

  public let kind: Kind

  public var id: ProjectTreeID {
    switch kind {
    case let .project(header): .project(header.group.cwd)
    case let .session(session): .session(session.id)
    case .emptyFilter: .emptyFilter
    }
  }
}

extension AppState {
  /// List tree: headers in ``projectGroups(pinned:)`` order (projects in `pinned` first, then the rest, each part by
  /// name alphabetically in `CopyLocale.current`, then path), so neither activity nor agent state ever moves a
  /// project; only the human's pin does. Under a header stand the project's agents from the
  /// oldest, all of the project key (threads in linked worktrees under their main checkout), Codex in a Rarog terminal
  /// included (the same set as ``projectSessions(_:)``, not
  /// ``projectTabs(_:)``). A coordinator stands at its own age with its threads right under it, so a thread younger
  /// or older than its coordinator never stands apart from it (``coordinationOrder(_:)``). A project without sessions
  /// has no header unless the server keeps it open (``projectGroups(pinned:)``); such a header stands expanded with no
  /// rows under it. A collapsed project is a card that hides its agents: only the rows
  /// ``treeShows(_:collapsed:foldedThread:)`` keeps stand under its header, and the header's
  /// ``ProjectTreeHeader/aggregate`` carries the state of all of them; a project outside `collapsed` is expanded.
  ///
  /// A coordinator of a project outside `expanded`, and every coordinator of a collapsed project, stands collapsed:
  /// unfiltered, its threads fold under its row and stand only as ``listSelection`` or held open (a thread opened from
  /// a push, a toast or the Inbox). A thread whose coordinator is not in the list stands as an ordinary row.
  ///
  /// `filter` other than ``ListFilter/all`` hides rows the human did not choose, and never reorders anything: an
  /// agent row stands when its project's collapse keeps it (``treeShows(_:collapsed:foldedThread:)`` without
  /// `foldedThread`) and the session belongs to the segment, is in `held` (it was shown under this segment choice and
  /// then left the segment; the navigation keeps the set until the segment changes, the active segment is tapped again
  /// or the app goes to the background), or is ``listSelection``; a collapsed coordinator does not fold its threads
  /// out of a segment. Under any filter, a standing thread keeps its coordinator row above it as context, also where
  /// the coordinator alone would not stand; the context row belongs to no segment by standing there.
  ///
  /// A project belongs to a segment when one of its sessions does, whether its card shows that row or not. A header
  /// stands over a project that belongs to the segment or has a visible row, so a collapsed card with agents of the
  /// segment stays as a header with its aggregate; its `shown` counts the filtered rows. A project without sessions
  /// belongs to no segment, so a filter hides it. When no session belongs to the segment, the tree starts with ``ProjectTreeNode/Kind/emptyFilter(_:)``.
  ///
  /// `hidesIdle` is the Active only mode and acts only under ``ListFilter/all``: the rows of All, less the idle ones
  /// (``SessionSummary/isListIdle``) that are neither in `held` nor ``listSelection``. A collapsed coordinator is one
  /// row, as under All, and stands while it or one of its threads stays. A header stands over a project with a row on
  /// screen, a session that is not idle (a collapsed card keeps its aggregate), shell terminals
  /// (``projectTerminals(_:)``, the list ends its card with them) or no sessions at all (an open project's card).
  /// When nothing stands while sessions exist, the tree is ``ProjectTreeNode/Kind/emptyFilter(_:)`` of
  /// ``ListFilter/all``, the mode's sentence.
  public func projectTree(
    collapsed: CollapsedProjects, pinned: PinnedProjects = PinnedProjects(), filter: ListFilter = .all,
    held: Set<String> = [], expanded: ExpandedCoordinators = ExpandedCoordinators(), hidesIdle: Bool = false
  ) -> [ProjectTreeNode] {
    var nodes: [ProjectTreeNode] = []
    var member = false
    let hiding = filter == .all && hidesIdle
    // Under Active only a row stands while the mode keeps it: not idle, held or selected.
    func kept(_ session: SessionSummary) -> Bool {
      !session.isListIdle || held.contains(session.id) || session.id == listSelection
    }
    for group in projectGroups(pinned: pinned) {
      let folded = !group.sessions.isEmpty && collapsed.contains(group.cwd)
      let ordered = coordinationOrder(group.sessions)
      let parents = coordinationParents(ordered)
      let threadsFolded = folded || !expanded.contains(group.cwd)
      let projectMember = filter != .all && ordered.contains { listFilterContains(filter, $0) }
      if projectMember { member = true }
      // A coordinator stands for its threads the mode keeps, also while they are folded under its row.
      let keptCoordinators = hiding ? Set(ordered.compactMap { kept($0) ? parents[$0.id] : nil }) : []
      var standing = Set(ordered.filter { session in
        if filter == .all {
          guard treeShows(session, collapsed: folded, foldedThread: threadsFolded && parents[session.id] != nil)
          else { return false }
          return !hiding || kept(session) || keptCoordinators.contains(session.id)
        }
        guard treeShows(session, collapsed: folded) else { return false }
        return listFilterContains(filter, session) || held.contains(session.id) || session.id == listSelection
      }.map(\.id))
      for (thread, parent) in parents where standing.contains(thread) { standing.insert(parent) }
      let shown = ordered.filter { standing.contains($0.id) }
      if filter != .all, shown.isEmpty, !projectMember { continue }
      if hiding, shown.isEmpty, !group.sessions.isEmpty, ordered.allSatisfy(\.isListIdle),
        projectTerminals(group.cwd).isEmpty
      {
        continue
      }
      let header = ProjectTreeHeader(
        group: group, collapsed: folded, shown: shown.count, aggregate: ProjectCardAggregate(group.sessions))
      nodes.append(ProjectTreeNode(kind: .project(header)))
      nodes += shown.map { ProjectTreeNode(kind: .session($0)) }
    }
    if filter != .all, !member { nodes.insert(ProjectTreeNode(kind: .emptyFilter(filter)), at: 0) }
    if hiding, nodes.isEmpty, !sessions.isEmpty { nodes.append(ProjectTreeNode(kind: .emptyFilter(.all))) }
    return nodes
  }

  /// Whether an agent row stands under its project's header. An expanded project shows every agent. A collapsed one
  /// keeps only the selected row (``listSelection``) and the recently opened one (``heldOpen``), whatever their
  /// state: an agent that waits, failed or works hides too, and the header's ``ProjectTreeHeader/aggregate`` says so.
  /// A `foldedThread` (a thread under a collapsed coordinator in an expanded project) stands only as the selected or
  /// the held open row: its coordinator's row carries its state.
  public func treeShows(_ session: SessionSummary, collapsed: Bool, foldedThread: Bool = false) -> Bool {
    guard collapsed || foldedThread else { return true }
    return session.id == listSelection || heldOpen[session.id] == session.stateSince
  }
}

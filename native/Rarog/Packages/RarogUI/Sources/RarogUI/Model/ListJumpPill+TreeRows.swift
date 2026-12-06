import RarogCore

// The jump pill's rows from the tree rows the list shows (`RarogNavigation.treeRows`, coordinated). Owner: list.

extension ListJumpPill.Row {
  /// A tree row as the pill's rule sees it: an agent row with the tone of its own dot and the name the tree row draws
  /// (`SessionRowModel.treeTitle`); a project header and the filter's sentence row need nothing from the human. The
  /// tone is the same `SessionSummary.statusTone` a collapsed card's aggregate groups by, so a result marked unread by
  /// hand (a still dot) counts as unread in its row as in the card, and folding the card keeps the count. The header
  /// of a collapsed card passes on its aggregate (``Row/folded``), a folded coordinator's row the groups of its
  /// threads (``Row/threads``) and a thread row its place (``Row/isThread``), so `row` comes from the coordinated tree
  /// (`[ProjectTreeRow].coordinated`).
  public init(_ row: ProjectTreeRow) {
    switch row {
    case let .header(header): self = .project(header.row.cwd, folded: header.collapsed ? header.aggregate : nil)
    case let .session(session):
      let coordinator = session.coordinator
      self.init(
        id: .session(session.id), tone: session.status.tone, name: session.treeTitle,
        threads: coordinator?.folded == true ? coordinator?.groups : nil, isThread: session.isThread)
    case .emptyFilter: self.init(id: .emptyFilter, tone: nil, name: "")
    case .terminals, .terminal, .terminalWindow, .newTerminal, .idleHidden: self.init(id: row.id, tone: nil, name: "")
    }
  }
}

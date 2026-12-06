#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// Drzewo projektów na liście agentów: nagłówki projektów i zagnieżdżeni agenci w jednej
// liście na całą wysokość kolumny. Kontener (lista, pasek, stopka) jest wspólny z listą klasyczną
// (`SessionListView`); tu są wiersze. Właściciel: lista i projekty.

/// Wiersze drzewa w jednym `ForEach` po typowanej tożsamości (`ProjectTreeID`). Zaznaczenie listy jest typowane tak
/// samo: wiersz agenta zaznacza sesję, nagłówek projektu z agentami zwija się albo rozwija, a bez agentów wchodzi
/// w projekt (`ProjectTreeHeaderModel.tap`) — klawiatura na nagłówku z fokusem idzie tą
/// samą drogą co tap (zaznaczenie listy). Strzałka to osobny przycisk z tym samym zwinięciem; trasy nie rusza.
struct ProjectTreeRows: View {
  /// Wiersze drzewa (`AppState.projectTreeRows`) — liczy je kontener, bo ich tożsamości pilnuje też kotwica przewinięcia.
  let rows: [ProjectTreeRow]
  let store: RarogStore
  let navigation: RarogNavigation
  let besideDetail: Bool
  /// Kotwica zaznaczonej sesji (`TreeListAnchor`): most komórki wiersza zgłasza jej kolekcję, gest zapowiada zmianę.
  let anchor: TreeListAnchor
  /// Hardware keyboard: the rename field's Return and Escape handling (`SessionRenameField`).
  var hardwareKeyboard = false
  /// How far the cells run past the safe area on the trailing side: under a folded foldable's strip the list reaches
  /// the screen's edge (`SessionListView.stripReach`), and every row's trailing inset grows by it, so the cards run
  /// under the strip while the rows' content and the header's circles stay where the safe area ends.
  var trailingReach: CGFloat = 0
  /// Renaming in place: which row is a field and the names waiting for the server (`SessionRenamer`).
  let renamer: SessionRenamer
  /// Zamknięcie sesji z akcji wiersza (`RowActions`): przesunięcie albo menu kontekstowe, bez pytania.
  let close: (String) -> Void
  @Environment(\.accessibilityReduceMotion) var reduceMotion
  @Environment(\.horizontalSizeClass) private var sizeClass
  /// Notatki projektów; bez rejestru (testy widoków) menu nagłówka nie ma pozycji notatki.
  @Environment(ProjectNotes.self) private var notes: ProjectNotes?
  /// Opens Recent Sessions from the clock in the project header; without it (view tests) the header has no clock.
  @Environment(NewSessionPresenter.self) private var presenter: NewSessionPresenter?
  /// Projekt, którego notatka stoi w dymku przy nagłówku (z menu kontekstowego).
  @State private var noteCwd: String?
  /// Formularz do otwarcia po zejściu dymka (wzór `openPanelAfterDismiss`).
  @State private var noteThen: NoteRequest.Start?

  /// An agent's indent under its header, past `SessionListMetrics.rowSideInset`: the status dot stands under the
  /// header's chevron, `agentDotInset` from the card's leading edge, and the title after the dot ends up just before
  /// the project's name.
  static let agentIndent: CGFloat = TreeCardMetrics.leading + agentDotInset - SessionListMetrics.rowSideInset
  /// From the card's leading edge to an agent's status dot (the mockup's row padding inside the plate, 5 + 11 pt).
  static let agentDotInset: CGFloat = 16
  /// Odstęp tuszu pierwszej litery nazwy od jej ramki (mono półgruba 15 pt). Zmierzone na zrzucie iPada
  /// przy kropce od ramki nazwy: kropka od 52,0 pt kolumny, pień h/p/u od 53,0 pt, s od 53,5, v i y od 52,5–53.
  static let nameInkInset: CGFloat = 1
  /// How much of a thread's plate stands before its dot: the plate's corner (`Radius.block`), so the corner's arc ends
  /// before the dot.
  static let agentPlateLead: CGFloat = Radius.block
  /// An agent's selection, pointer and focus plate start 5 pt inside the project card (`TreeCardMetrics`), concentric
  /// with its corner; the dot and the text stay under the project's name.
  static let agentPlateInset: CGFloat = TreeCardMetrics.plateLeading
  /// The row's content ends 9 pt inside its plate, which ends 5 pt inside the card.
  static let agentTrailingInset: CGFloat = TreeCardMetrics.plateTrailing + TreeCardMetrics.contentTrailing

  /// The cell insets: a header from the cell's edge (the chevron's target starts at it) under the gap between cards
  /// (`ProjectTreeRowLayout.gapAbove`); an agent with its dot under the header's chevron. Every row's trailing inset
  /// grows by `trailingReach` (the view's `trailingReach`).
  static func insets(_ row: ProjectTreeRow, _ layout: ProjectTreeRowLayout, trailingReach: CGFloat) -> EdgeInsets {
    var insets = insets(row, layout)
    insets.trailing += trailingReach
    return insets
  }

  private static func insets(_ row: ProjectTreeRow, _ layout: ProjectTreeRowLayout) -> EdgeInsets {
    if row.isHeader {
      return EdgeInsets(top: layout.gapAbove, leading: 0, bottom: 0, trailing: SessionListMetrics.rowSideInset)
    }
    if case let .session(model) = row, model.isThread {
      // A thread stands deeper than its coordinator: its plate starts after the branch connector.
      return EdgeInsets(
        top: SessionListMetrics.rowVerticalInset, leading: CoordinatorRowMetrics.threadDotLeading,
        bottom: SessionListMetrics.rowVerticalInset, trailing: agentTrailingInset)
    }
    if case .terminals = row {
      // The row's content starts where an agent's plate does; the cell keeps the list's 44 pt target.
      return EdgeInsets(
        top: 0, leading: agentPlateInset, bottom: 0, trailing: TreeCardMetrics.plateTrailing)
    }
    if row.isUnfoldedTerminal {
      // The rows under the terminals row, the same way.
      return EdgeInsets(
        top: 0, leading: agentPlateInset, bottom: 0, trailing: TreeCardMetrics.plateTrailing)
    }
    if case .emptyFilter = row {
      // The filter's sentence starts where the project names under it start.
      return EdgeInsets(
        top: SessionListMetrics.rowVerticalInset, leading: ProjectTreeHeaderRow.chevronTarget + nameInkInset,
        bottom: SessionListMetrics.rowVerticalInset, trailing: SessionListMetrics.rowSideInset)
    }
    // The count row's text stands under the gap its plate starts under (`ProjectTreeRowLayout.gapAbove`); for any
    // other row here the gap is 0.
    return EdgeInsets(
      top: layout.gapAbove + SessionListMetrics.rowVerticalInset, leading: SessionListMetrics.rowSideInset + agentIndent,
      bottom: SessionListMetrics.rowVerticalInset, trailing: agentTrailingInset)
  }

  /// The project whose card is active: the one on screen beside the list; in the stacked list, where nothing stands
  /// beside it, the project of the last visited session, whose row carries the selection plate (`highlighted`).
  static func activeCwd(onScreen: String?, lastVisited: String?, state: AppState) -> String? {
    onScreen ?? lastVisited.flatMap { state.projectKey(ofSession: $0) }
  }

  /// Where the row's plate, pointer and focus start in the cell, and the leading swipe actions next to it: a header and
  /// an agent 5 pt inside the card (a coordinator too: its chevron stands at the row's trailing end), a thread after
  /// its branch.
  static func plateInset(_ row: ProjectTreeRow) -> CGFloat {
    switch row {
    case .header: return TreeCardMetrics.plateLeading
    case let .session(model):
      return model.isThread ? CoordinatorRowMetrics.threadPlateInset : agentPlateInset
    case .emptyFilter, .terminals, .terminal, .terminalWindow, .newTerminal, .idleHidden: return agentPlateInset
    }
  }

  /// The part of the row's cell over its plate: the line above "Terminal in a window" belongs to its row, above the
  /// plate; any other row's plate starts at the cell's top (a header's under the gap above it, `topInset`).
  static func plateTop(_ row: ProjectTreeRow) -> CGFloat {
    if case .terminalWindow = row { return TreeTerminalsMetrics.separatorBand }
    return 0
  }

  var body: some View {
    let state = store.state
    let selected = navigation.listSelection(state)
    let rows = self.rows.coordinated(state, expanded: navigation.expandedCoordinators)
    let activeCwd = Self.activeCwd(
      onScreen: navigation.currentProjectCwd(state),
      lastVisited: besideDetail ? nil : navigation.lastVisitedSession(state), state: state)
    let layouts = Dictionary(
      zip(rows.map(\.id), ProjectTreeRowLayout.layout(rows, activeCwd: activeCwd)),
      uniquingKeysWith: { first, _ in first })
    let cardIDs = Self.cardIDs(rows)
    ForEach(rows) { row in
      let layout = layouts[row.id] ?? ProjectTreeRowLayout()
      let insets = Self.insets(row, layout, trailingReach: trailingReach)
      let plateInset = Self.plateInset(row)
      let card = layout.card.map {
        TreeCardSlice(
          role: $0, cardID: cardIDs[row.id] ?? "", topInset: layout.gapAbove, bottomReach: layout.bottomPadding,
          active: layout.active, besideDetail: besideDetail)
      }
      // Cechy wiersza listy (wcięcia, tło, akcje przesunięcia) na zewnątrz rozgałęzienia: postawione w gałęzi `switch`
      // lista gubi je dla drugiej gałęzi (wiersz agenta bez wcięcia drzewa).
      content(row, state: state, selected: selected)
        // An agent's connector and swipe watch over the whole cell (`ProjectTreeGuide`). A thread's branch connector
        // hangs on its status dot's centre (`TreeDotAnchor`), measured in the content.
        .overlayPreferenceValue(TreeDotAnchor.self, alignment: .topLeading) { dot in
          if row.sessionId != nil || Self.unfoldedTerminalRow(row) {
            GeometryReader { proxy in
              // An agent's leading swipe actions stand next to its plate, not at the column edge
              // (`TreeSwipeActionsShift`); a header has no swipe actions.
              ProjectTreeGuide(
                actionsInset: plateInset, active: layout.active,
                thread: Self.thread(row, dotY: dot.map { proxy[$0].y + insets.top }))
                .padding(EdgeInsets(top: -insets.top, leading: -insets.leading, bottom: -insets.bottom, trailing: 0))
            }
          }
        }
        .listRowInsets(insets)
        .modifier(PlainListRow(
          highlighted: highlighted(row, selected: selected),
          topInset: layout.gapAbove + Self.plateTop(row),
          leadingInset: plateInset,
          anchor: anchor,
          // Touch feedback only on an agent row of the stacked list: a header toggles in place, and a rename field
          // takes its touches for the text.
          pressFeedback: !besideDetail && row.sessionId != nil && !isEditing(row),
          card: card, cellInsets: insets,
          // "New terminal" while it cannot act takes no pointer plate.
          pointerPlate: !isDisabledAction(row, state: state),
          controlSelection: Self.terminalsRow(row) ? (besideDetail ? .box : .phoneList) : nil))
        // Lista z pamięci podręcznej: bez akcji do świeżego stanu. The field of a row being renamed has none either:
        // a touch and hold in it belongs to the text.
        .modifier(RowActions(
          session: state.listStale || isEditing(row) ? nil : row.sessionId.flatMap { state.sessions[$0] },
          readToggle: row.sessionId.flatMap { state.readToggle($0) },
          rename: renameEntry(row, state: state),
          close: close,
          setRead: { id, read in store.setResultRead(id, read: read) }))
        // A terminal's row: Rename and Close Terminal like an agent row's.
        .modifier(terminalRowActions(row))
        // The first step of a fold hides the rows the fold takes from under the card (`startFold`).
        .opacity(navigation.pendingFold?.hidden.contains(row.id) == true ? 0 : 1)
    }
  }

  @ViewBuilder private func content(
    _ row: ProjectTreeRow, state: AppState, selected: String?
  ) -> some View {
    switch row {
    case let .header(header):
      // Strzałka i akcja czytnika: jeden projekt, nagłówek stoi (`TreeToggleGesture.project`). The three circles stand
      // at every project: "+" is the context menu's New Session, the terminal circle stands also with the terminal
      // off (its tap says why), and "⋯" holds Recent Sessions, while the server has notes the Project Note, and while
      // it keeps open projects Close Project.
      ProjectTreeHeaderRow(
        header: header, note: notes.flatMap { NoteTabModel.make(cwd: header.row.cwd, state: state, notes: $0) },
        openNote: { openNote(header.row.cwd, state: state) },
        openRecent: presenter.map { presenter in { presenter.openRecent(cwd: header.row.cwd) } },
        closeProject: closeProject(header, state: state),
        newSession: { Task { await navigation.createSession(in: header.row.cwd, store: store) } },
        creating: navigation.creating,
        openTerminal: { navigation.togglePopup(.popup, in: header.row.cwd, state: store.state) },
        ground: besideDetail ? .box : .phoneList,
        pin: { pin(header.row.cwd, pinned: !header.pinned) }
      ) { toggle([header.row.cwd], collapse: !header.collapsed, gesture: .project) }
        .contextMenu {
          newTabMenu(header.row.cwd, state: state)
          Divider()
          if state.notesAvailable, notes != nil {
            Button(UICopy.noteProject, systemImage: "note.text") { openNote(header.row.cwd, state: state) }
              .accessibilityIdentifier("tree.note")
          }
          // Pin or unpin: a finger opens this menu with a touch and hold, the pointer with the secondary click.
          Button(header.pinned ? UICopy.treeUnpin : UICopy.treePin,
                 systemImage: header.pinned ? "pin.slash" : "pin") { pin(header.row.cwd, pinned: !header.pinned) }
            .accessibilityIdentifier("tree.pin")
          Divider()
          allProjectsMenu(rows)
        }
        // The arrow edge is the popover's own edge: `.leading` opens the note on the header's trailing side, over the
        // detail column beside the list, with the arrow at the header and its "⋯" circle. The leading side has only
        // the box's screen inset before the window's edge; asked for it, UIKit kept the side and squeezed the popover
        // past that edge, its footer microphone out of reach. On the phone the popover adapts to a sheet.
        .popover(isPresented: noteShown(header.row.cwd), arrowEdge: .leading) {
          notePanel(header.row.cwd).popoverSurface()
        }
    case let .session(session):
      if renamer.editing == session.id, state.sessions[session.id] != nil {
        SessionRenameField(
          initial: renamer.editingName, edit: renamer.edit, hardwareKeyboard: hardwareKeyboard,
          save: { saveRename($0, sessionId: session.id) },
          cancel: { renamer.cancel(session.id) })
      } else {
        SessionRow(
          row: renamer.pendingName(session.id).map(session.renamed) ?? session,
          selected: highlighted(row, selected: selected))
          .background {
            if renameEntry(row, state: state) != nil {
              RenameDoubleClick { renamer.begin(session.id, name: shownName(session)) }.accessibilityHidden(true)
            }
          }
          .accessibilityIdentifier("session.\(session.id)")
          // The coordinator's chevron, at the row's trailing end and outside the row's own element: a tap on it folds
          // or unfolds the threads, a tap on the rest of the element opens the coordinator (the list's selection).
          // The row leaves room for its target, so the name wraps and the clock ends before it; the full-width frame
          // puts it at the end also on a row without a clock, whose content hugs its text.
          .padding(.trailing, session.coordinator?.chevron == nil ? 0 : CoordinatorRowMetrics.chevronReserve)
          .frame(maxWidth: .infinity, alignment: .leading)
          .overlay(alignment: Alignment(horizontal: .trailing, vertical: .firstTextBaseline)) {
            if let coordinator = session.coordinator, let chevron = coordinator.chevron {
              CoordinatorChevronButton(chevron: chevron, sessionId: session.id) {
                toggleCoordinator(coordinator.projectCwd, expand: !chevron.expanded)
              }
              .offset(x: CoordinatorRowMetrics.chevronReach)
            }
          }
      }
    case let .emptyFilter(filter):
      Text(UICopy.listFilterEmpty(filter) ?? "")
        .appFont(.body)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .frame(maxWidth: .infinity, minHeight: SessionListMetrics.projectRowMinHeight, alignment: .leading)
        .selectionDisabled()
        .accessibilityIdentifier("list.filterEmpty")
    case let .terminals(terminals):
      terminalsRow(terminals)
    case let .terminal(terminal):
      terminalRow(terminal)
    case let .terminalWindow(action):
      terminalActionRow(action, window: true)
    case let .newTerminal(action):
      terminalActionRow(action, window: false)
    case let .idleHidden(count):
      IdleHiddenRow(count: count) { navigation.setListHidesIdle(false, state: store.state) }
    }
  }

  /// Close Project in the header's "⋯" menu: only on a server that keeps open projects, and not on the list from the
  /// cache (no action on a stale state). The alert, when the close ends anything, stands on the list
  /// (`SessionListView`).
  private func closeProject(_ header: ProjectTreeHeaderModel, state: AppState) -> (() -> Void)? {
    guard state.capabilities?.openProjects == true, !state.listStale else { return nil }
    return { [navigation, store] in
      Task { await navigation.requestProjectClose(header.row.cwd, name: header.row.name, store: store) }
    }
  }

  /// "New terminal" while the server has the terminal off or something is being created.
  private func isDisabledAction(_ row: ProjectTreeRow, state: AppState) -> Bool {
    guard case .newTerminal = row else { return false }
    // The gates of `terminalActions`.
    return navigation.creating || state.terminalFeature != .on
  }

  /// The row's rename item, when the row offers it (`SessionRename.available`).
  private func renameEntry(_ row: ProjectTreeRow, state: AppState) -> (() -> Void)? {
    guard case let .session(model) = row, let session = state.sessions[model.id],
          SessionRename.available(session, state: state)
    else { return nil }
    return { renamer.begin(model.id, name: shownName(model)) }
  }

  private func isEditing(_ row: ProjectTreeRow) -> Bool {
    row.sessionId != nil && renamer.editing == row.sessionId
  }

  /// The name the field starts with: the one the row shows, without its `#n`.
  private func shownName(_ row: SessionRowModel) -> String {
    renamer.pendingName(row.id) ?? row.sessionName
  }

  /// Return in the field: `/rename <name>` the ordinary way of a message to the session, compared with the name the
  /// field started with (`SessionRenamer.editingName`); a refusal or a name the server does not confirm comes back
  /// as a sentence card (`RarogNavigation.post`). The save decides at once, before the send suspends: a cancel right
  /// after Return (the field's loss of focus, another screen) finds the field already closed and the save under way.
  private func saveRename(_ draft: String, sessionId id: String) {
    Task.immediate {
      await renamer.save(
        draft, sessionId: id,
        send: { await store.send(text: $0, to: id) },
        label: { store.state.sessions[id]?.label },
        notice: { navigation.post($0) })
    }
  }

  /// The selection plate of an agent row (`ListRowHighlight`): the session open beside the list, in the stack the last
  /// opened one; a header never.
  private func highlighted(_ row: ProjectTreeRow, selected: String?) -> Bool {
    // An unfolded terminals row shows the selection over its cell, and a terminal's row while the detail shows it.
    if unfoldsTerminals(row) || showsOpenTerminal(row) { return true }
    guard let id = row.sessionId else { return false }
    let last = besideDetail ? nil : navigation.lastVisitedSession(store.state)
    return ListRowHighlight.isHighlighted(rowId: id, selectedId: selected, lastVisitedId: last, besideDetail: besideDetail)
  }

  /// „Nowa sesja” i „Nowy terminal” na górze menu nagłówka: te same akcje i bramki co menu
  /// „+” paska zakładek (`ProjectTabBar.addMenu`), w katalogu nagłówka — `ProjectRowModel.cwd` ma kształt
  /// `ProjectPath.normalized`, jak `currentProjectCwd` paska. Zakładanie w toku wygasza obie pozycje, jak całe „+”.
  /// Blokada startu „Nowej sesji” nie wygasza: `createSession` mówi powód zdaniem, w stosie nad listą.
  /// Sesja startuje od razu z zapamiętanymi ustawieniami i apka w nią wchodzi; zwiniętego projektu nie rozwija —
  /// zaznaczony wiersz stoi i tak (`AppState.treeShows`).
  @ViewBuilder private func newTabMenu(_ cwd: String, state: AppState) -> some View {
    Button(UICopy.newSessionTitle, systemImage: "bubble.left") {
      Task { await navigation.createSession(in: cwd, store: store) }
    }
    .disabled(navigation.creating)
    .accessibilityIdentifier("tree.newSession")
    Button(UICopy.newTerminal, systemImage: "terminal") {
      navigation.openTerminal(.next, in: cwd, state: store.state)
    }
    .disabled(navigation.creating || state.terminalFeature != .on)
    .accessibilityIdentifier("tree.newTerminal")
  }

  /// Project Note from the header's context menu and from its "⋯" menu: with content the bubble by the header,
  /// empty (or unsaved) the form at once.
  private func openNote(_ cwd: String, state: AppState) {
    guard let notes else { return }
    if state.hasNote(cwd) == true, !notes.unsaved(cwd) {
      noteCwd = cwd
    } else {
      navigation.openNote(cwd: cwd)
    }
  }

  private func noteShown(_ cwd: String) -> Binding<Bool> {
    Binding(get: { noteCwd == cwd }, set: { if !$0, noteCwd == cwd { noteCwd = nil } })
  }

  @ViewBuilder private func notePanel(_ cwd: String) -> some View {
    if let notes {
      NotePanel(
        doc: notes.document(cwd), compact: sizeClass != .regular, hardwareKeyboard: TerminalKeyboard.isConnected(),
        edit: { leaveNote(.edit) }, dictate: { leaveNote(.dictate) })
        .dismissOnEscape { noteCwd = nil }
        .popoverSheetChrome(title: UICopy.noteTitle)
        .presentationCompactAdaptation(.sheet)
        .onDisappear {
          guard let start = noteThen else { return }
          noteThen = nil
          navigation.openNote(cwd: cwd, start: start)
        }
    }
  }

  private func leaveNote(_ start: NoteRequest.Start) {
    noteThen = start
    noteCwd = nil
  }

  /// „Zwiń wszystkie” i „Rozwiń wszystkie” na dole menu kontekstowego każdego nagłówka: zaznaczona sesja stoi
  /// (`TreeToggleGesture.allProjects`, kotwica `TreeListAnchor`).
  @ViewBuilder private func allProjectsMenu(_ rows: [ProjectTreeRow]) -> some View {
    let headers = rows.compactMap { row -> ProjectTreeHeaderModel? in
      if case let .header(header) = row, header.collapsible { return header }
      return nil
    }
    Button(UICopy.treeCollapseAll, systemImage: "chevron.right") {
      toggle(headers.filter { !$0.collapsed }.map(\.row.cwd), collapse: true, gesture: .allProjects)
    }
    .disabled(headers.allSatisfy(\.collapsed))
    Button(UICopy.treeExpandAll, systemImage: "chevron.down") {
      toggle(headers.filter(\.collapsed).map(\.row.cwd), collapse: false, gesture: .allProjects)
    }
    .disabled(!headers.contains(where: \.collapsed))
  }

  private func pin(_ cwd: String, pinned: Bool) {
    Self.pin(cwd, pinned: pinned, navigation: navigation, store: store, anchor: anchor)
  }

  /// Pins or unpins a project from the header's menu or reader action. The rows change like with "Collapse All": the
  /// header moves to its new place and the selected row stays where it stood (`TreeListAnchor`), so the change goes
  /// without animation, the way a change from the server does.
  @MainActor
  static func pin(
    _ cwd: String, pinned: Bool, navigation: RarogNavigation, store: RarogStore, anchor: TreeListAnchor
  ) {
    // Every project on the tree, also one a filter segment hides or one being closed: the cap must not unpin it.
    let present = store.state.projectMemoryKeys
    guard navigation.setProjectPinned(cwd, pinned: pinned, present: present) else { return }
    anchor.expect(nil)
  }

  /// A thread row's connector: last or not, and its branch on the dot's centre (`dotY`, from the top of the cell);
  /// `nil` for any other row and before the dot is measured.
  static func thread(_ row: ProjectTreeRow, dotY: CGFloat?) -> ProjectTreeGuide.Thread? {
    guard case let .session(model) = row, case let .thread(last)? = model.coordination, let dotY else { return nil }
    return ProjectTreeGuide.Thread(last: last, branchY: dotY)
  }

  /// The card each row belongs to: its project, the header above it (`TreeCardSlice.cardID`).
  static func cardIDs(_ rows: [ProjectTreeRow]) -> [ProjectTreeID: String] {
    var ids: [ProjectTreeID: String] = [:]
    var current = ""
    for row in rows {
      if case let .header(header) = row { current = header.row.cwd }
      if case .emptyFilter = row { continue }
      if case .idleHidden = row { continue }
      ids[row.id] = current
    }
    return ids
  }

  private func toggleCoordinator(_ cwd: String, expand: Bool) {
    Self.toggleCoordinator(
      cwd, expand: expand, navigation: navigation, store: store, anchor: anchor, reduceMotion: reduceMotion)
  }

  /// The coordinator's chevron: unfolds or folds the threads of project `cwd`'s coordinator, kept on this device
  /// (`RarogNavigation.setCoordinatorExpanded`), and with the same gesture releases the last opened rows of the project
  /// in the core (`RarogStore.projectsToggled`), so a thread opened before stops standing under the folded row. Like
  /// one project's chevron (`TreeToggleGesture.project`), the row stays and the threads grow or go under it: the
  /// anchor is told the rows the gesture gives. The route does not move.
  @MainActor
  static func toggleCoordinator(
    _ cwd: String, expand: Bool, navigation: RarogNavigation, store: RarogStore, anchor: TreeListAnchor,
    reduceMotion: Bool
  ) {
    // Every project on the tree, also one a filter segment hides or one being closed: the cap must not push it out.
    let present = store.state.projectMemoryKeys
    var changed = false
    withAnimation(Motion.animation(for: .cardCollapse, reduceMotion: reduceMotion)) {
      guard navigation.setCoordinatorExpanded(cwd, expanded: expand, present: present) else { return }
      store.projectsToggled([cwd])
      changed = true
    }
    guard changed else { return }
    anchor.expect(navigation.treeRows(store.state, openCwd: nil, jumpCwd: nil).map(\.id))
  }

  private func toggle(_ cwds: [String], collapse: Bool, gesture: TreeToggleGesture) {
    Self.toggle(
      cwds, collapse: collapse, gesture: gesture, navigation: navigation, store: store, anchor: anchor,
      reduceMotion: reduceMotion)
  }

  /// Ręczne zwinięcie albo rozwinięcie (strzałka, menu nagłówka, stuknięcie w nagłówek): pamięć urządzenia i — tym
  /// samym gestem — zwolnienie ostatnio otwartych wierszy tych projektów w rdzeniu.
  /// `gesture` mówi, czy zaznaczony wiersz ma stać: przy jednym projekcie kotwica milczy,
  /// bo gest zapowiada jej wiersze, które da (`TreeAnchorSkip`). Liczy je tak samo jak lista
  /// (`SessionListView.layoutList`); `openCwd` i `jumpCwd` tożsamości wierszy nie zmieniają, a stan rdzenia
  /// (`RarogStore.projectsToggled`) i pamięć zwinięcia zmieniają się tu synchronicznie. Zapowiedź trafia do kotwicy
  /// przed następnym ciałem listy, które ją zużywa.
  /// A fold with motion goes in two steps (`startFold`): the rows it takes from under the card first, then the fold.
  @MainActor
  static func toggle(
    _ cwds: [String], collapse: Bool, gesture: TreeToggleGesture, navigation: RarogNavigation,
    store: RarogStore, anchor: TreeListAnchor, reduceMotion: Bool
  ) {
    guard !cwds.isEmpty else { return }
    // A fold waiting for its second step runs first: a gesture never overtakes it.
    finishFold(navigation: navigation, store: store, anchor: anchor)
    if collapse, !reduceMotion,
       startFold(cwds, gesture: gesture, navigation: navigation, store: store, anchor: anchor) { return }
    applyToggle(
      cwds, collapse: collapse, gesture: gesture, navigation: navigation, store: store, anchor: anchor,
      reduceMotion: reduceMotion)
  }

  /// The fold or unfold itself, in one animated update; it ends a fold's first step.
  @MainActor
  static func applyToggle(
    _ cwds: [String], collapse: Bool, gesture: TreeToggleGesture, navigation: RarogNavigation,
    store: RarogStore, anchor: TreeListAnchor, reduceMotion: Bool
  ) {
    // Every project on the tree, also one a filter segment hides or one being closed: the cap must not push it out.
    let present = store.state.projectMemoryKeys
    var changed = false
    withAnimation(Motion.animation(for: .cardCollapse, reduceMotion: reduceMotion)) {
      // The rows hidden for this fold leave the list in this update; none stays hidden after it.
      navigation.pendingFold = nil
      guard navigation.setProjectsCollapsed(cwds, collapsed: collapse, present: present) else { return }
      store.projectsToggled(cwds)
      // A folded card takes its unfolded terminals with it.
      if collapse { navigation.terminalMenu = TerminalMenuState.folding(navigation.terminalMenu, cwds: cwds) }
      changed = true
    }
    guard changed else { return }
    anchor.expect(
      gesture.holdsSelection ? nil : navigation.treeRows(store.state, openCwd: nil, jumpCwd: nil).map(\.id))
  }
}

/// What the tree draws over a row besides its card: a thread's dotted branch connector under its coordinator
/// (`TreeConnectorShape`), and the watch that moves an agent's leading swipe actions next to its plate
/// (`TreeSwipeActionsShift`). It lies in the row content with the cell insets undone, so it covers the whole cell and
/// changes in the same transaction as the rows. The connector is a UIKit view (`TreeGuideLine`): while the list swipes
/// the row, it stays in place instead of travelling with the cell.
struct ProjectTreeGuide: View {
  /// A thread row's dotted branch connector.
  struct Thread: Equatable {
    let last: Bool
    /// The thread dot's centre from the top of the cell.
    let branchY: CGFloat
  }

  /// How far the plate of a row with swipe actions starts into the cell (`TreeGuideLine.actionsInset`).
  var actionsInset: CGFloat
  /// The active project (`ProjectTreeRowLayout.active`): brighter connectors.
  var active = false
  var thread: Thread?
  @Environment(\.displayScale) private var displayScale

  var body: some View {
    TreeGuideLine(
      connector: thread.map {
        TreeConnectorShape(
          axis: CoordinatorRowMetrics.connectorAxis, branchY: $0.branchY,
          branchLength: CoordinatorRowMetrics.branchLength, last: $0.last, scale: displayScale)
      },
      actionsInset: actionsInset, active: active)
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}
#endif

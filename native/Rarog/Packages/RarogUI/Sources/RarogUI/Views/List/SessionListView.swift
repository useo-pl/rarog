#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI
import UIKit

// Kontener listy sesji: drzewo projektów, szkielet, nagłówek z „łączę…”, baner i stopka.
// Właściciel: kontener; wiersz w `SessionRow`, wiersze drzewa w `ProjectTreeList`, stopka w `ListFooter`.

/// The session list as a project tree: project headers in alphabetical order, agents under them from the oldest,
/// projects collapsed by hand only.
///
/// The filter segments over the list (`ListFilterBar`) hide the rows outside the chosen segment and never reorder
/// the rest (`AppState.projectTree(collapsed:pinned:filter:held:expanded:)`).
///
/// The footer card floats over the list (`safeAreaBar`), and the last agent scrolls above it.
/// Lista żyje w kolumnie bocznej przez cały czas
/// (także zwinięta Cmd+B), więc powrót z sesji zastaje ją w miejscu, w którym ją zostawiono
/// — kontener nie zmienia jej tożsamości ani nie przewija jej sam; drzewo przewija wyłącznie po to,
/// żeby zaznaczona sesja została co do punktu w tym samym miejscu, gdy zmieniają się wiersze drzewa (`TreeListAnchor`).
/// In the stack, coming back from a session or terminal centers the last opened row once when none of it is on
/// screen (`TreeReturnScroll`).
/// A pill at the bottom or top edge says how many rows that need the human stand below or above the visible part and
/// scrolls to the nearest (`ListJumpPillTracker`, `ListJumpPillView`); the pills give way when together they would
/// cover more than half of the visible list (`ListJumpPill.fits`).
/// Ręczne zwinięcie albo rozwinięcie jednego projektu nie przewija: nagłówek stoi, a wiersze
/// rosną albo znikają pod nim (`TreeToggleGesture.project`).
struct SessionListView: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let memory: ConnectionMemory
  /// The viewed session's stream memory: a session stream that does not come online puts the gray card here too.
  var transcriptLink = TranscriptConnectionMemory()
  /// The list stands beside the detail (iPad, wide window), not as a stack (iPhone, narrow window). Beside the detail
  /// the open session's row carries the plate; in the stack the last opened session's row does
  /// (`ListRowHighlight`). The root reads the window size: the `NavigationSplitView` side column always gets
  /// `compact` from the system.
  var besideDetail = true
  /// The vertical bar as a UIKit test sets it, whose window has none and cannot be given one (the trait is the
  /// system's); the app leaves it `nil` and the probe reads the window.
  var verticalBarOverride: VerticalBarSide?
  /// The whole column and its bottom safe area (home indicator, without the keyboard): the footer card's distance
  /// from the screen edge.
  @State private var column = ListColumnGeometry()
  /// Kotwica zaznaczonej sesji w drzewie (`TreeListAnchor`) — bez obserwacji: przewijanie nie rysuje listy od nowa.
  /// Nie prywatna, żeby test UIKit mógł podać własną (ślad zdarzeń, przełącznik `enabled`) i zwijać projekty tą samą
  /// drogą co strzałka (`ProjectTreeRows.toggle`); apka jej nie podaje.
  @State var treeAnchor = TreeListAnchor()
  /// Scroll to the last opened row on the return from a session in the stack (`TreeReturnScroll`), without
  /// observation like the anchor.
  @State private var returnScroll = TreeReturnScroll()
  /// The jump pills' count on the live collection (`ListJumpPillTracker`). Not private, so a UIKit test can hold it
  /// and tap a pill the way the button does; the app does not pass one.
  @State var jumpPill = ListJumpPillTracker()
  /// Rows under the header block and under the footer (`ListEdgeState`): only the edge surfaces read it.
  @State private var edges = ListEdgeFlags()
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
  /// Hardware keyboard: only with it the active project's rows show their tab digits, like the strip's keys.
  @State private var hardwareKeyboard = TerminalKeyboard.isConnected()
  /// Renaming a session in place on its row (`SessionRenamer`).
  @State private var renamer = SessionRenamer()
  /// The leading safe area the list ignores beside a session (`layoutList`), measured.
  @State private var ignoredLeading: CGFloat = 0
  /// The window's vertical bar (`VerticalBarProbe`): the strip of a folded foldable.
  @State private var verticalBar = VerticalBarSide.none
  /// The list's top content inset: where the filter row stands in the bar (`filtersInBar`), the header block's bottom
  /// edge.
  @State private var barBottom: CGFloat = 0
  /// The trailing safe area the list ignores under the strip (`layoutList`), measured.
  @State private var ignoredTrailing: CGFloat = 0

  /// The phone's list under a vertical bar on the trailing edge (the strip of a folded foldable) runs to the screen's
  /// edge: the list ignores the trailing safe area, so its cells and the project cards in them end the list's margin
  /// from the screen's edge, under the strip, and the strip's items float over the list. Beside a session (an
  /// unfolded foldable, an iPad) and on a phone in landscape, which has a trailing safe area and no bar, the list
  /// keeps the safe area.
  private var runsUnderStrip: Bool { !besideDetail && (verticalBarOverride ?? verticalBar) == .trailing }
  /// Under that strip the filter segments and Inbox stand in the navigation bar's row in place of "AGENTS (N)", whose
  /// menu is the strip's first item (`ListStripItems`, switched by `NewSessionListButton` on the same window trait),
  /// so the cards start one row higher.
  private var filtersInBar: Bool { runsUnderStrip }
  /// How far the cells reach past the safe area under the strip: the ignored safe area less the list's own trailing
  /// margin, which the safe area used to cover. Each row's trailing inset grows by it, so the rows' content and the
  /// project headers' circles stand where they stood inside the safe area.
  private var stripReach: CGFloat {
    runsUnderStrip ? max(0, ignoredTrailing - SessionListMetrics.listTrailingMargin) : 0
  }

  /// The list's own fill: the box beside a session (`ColumnBox`), the phone's list ground in the stack (`listPhone`).
  private var columnFill: UIColor { besideDetail ? Palette.box : Palette.listPhone }
  /// The ground of the controls over the list, the same as `columnFill`.
  private var controlGround: ControlGround { besideDetail ? .box : .phoneList }

  var body: some View {
    let state = store.state
    layoutList(state)
    .listStyle(.sidebar)
    // The alert before Close Project of a card's "⋯" menu: one for the whole list, not one per header.
    .modifier(ProjectCloseAlertPresenter(navigation: navigation, store: store))
    // Zwijanie listy mieszka w nagłówku sesji (`HeaderListToggle`), więc systemowego uchwytu w pasku listy
    // obok „Nowej sesji” nie ma. Zdjęty TU, na samej liście: ten sam modyfikator na kolumnie (`MainSplitView`, za
    // `.navigationSplitViewColumnWidth`) zapętlał układ przy wysunięciu klawiatury — 100 % procesora w wątku
    // głównym, apka stała (zmierzone na symulatorze iOS 27).
    .toolbar(removing: .sidebarToggle)
    // Własne tło zamiast systemowego stylu `.sidebar` (#E2E6F0 jasny, #1D2225 ciemny — granatowa kolumna obok
    // czarnego szczegółu): obok sesji `box`, the box on the column ground; w stosie (iPhone) `listPhone`.
    .scrollContentBackground(.hidden)
    // A style background reaches through the safe area on every edge, so in the stack the fill also covers the side
    // safe area (a folded foldable's trailing strip, a phone in landscape) while the rows' content stays inside it;
    // beside a session the box's mask (`ColumnBox`) keeps it in the box.
    .background(Color(uiColor: columnFill))
    // Rows 4 pt from the list's leading edge and 8 pt from its trailing edge (the system's are 16 pt); beside a session
    // the list is the box, so the margins count from the box's edges. 4 pt on the leading side keeps the content near
    // the leading edge of the highlight, which stays 8 pt from the list's edge (`SessionListMetrics.plateEdge`, the
    // plate in `PlainListRow`). Beside a session the list ignores the column's leading safe area, the box's screen
    // inset (`layoutList`), so it starts at the window's edge and the leading margin adds that inset: cells start
    // inside the box, where `.padding` on the column put them.
    // In landscape a phone's leading safe area also holds the sensor housing: the margin then adds the whole inset
    // the list ignores, never less than the box's screen inset, so the rows do not slide under the box's edge.
    .contentMargins(
      .leading,
      SessionListMetrics.listLeadingMargin + (besideDetail ? max(ignoredLeading, ControlMetrics.Box.screenInset) : 0),
      for: .scrollContent)
    .contentMargins(.trailing, SessionListMetrics.listTrailingMargin, for: .scrollContent)
    // Pierwszy wiersz tuż pod paskiem: w stosie (iPhone) styl `.sidebar` dawał nad nim 35 pt pustki.
    .contentMargins(.top, 4, for: .scrollContent)
    .environment(\.defaultMinListRowHeight, SessionListMetrics.listMinRowHeight)
    .accessibilityIdentifier("session.list")
    // With the filter row in the bar the inset under it is usually empty, and an empty inset draws no background, so
    // the header block's surface stands here instead: from the screen's top edge down to the list's top content inset,
    // the bar's bottom edge, or the banners' under it (measured: the inset's own surface stayed undrawn on the folded
    // iPhone Duo simulator, iOS 27.2).
    .overlay(alignment: .top) {
      if filtersInBar {
        ListEdgeSurface(place: .header, edges: edges, phone: true)
          .frame(height: barBottom)
          .ignoresSafeArea(edges: [.top, .horizontal])
      }
    }
    // The pills float over the list inside its safe area: under the filter segments and banners, over the footer card.
    .overlay(alignment: .top) { ListJumpPillView(tracker: jumpPill, direction: .above) }
    .overlay(alignment: .bottom) { ListJumpPillView(tracker: jumpPill, direction: .below) }
    // The visible list is where the pills float: the list without its safe area (the bar, the filter row and banners
    // above, the footer card below). Rotation, the text size and a taller card change it; the pills then check again
    // whether they leave room to drag (`ListJumpPill.fits`).
    .onGeometryChange(for: CGFloat.self) { proxy in
      max(0, proxy.size.height - proxy.safeAreaInsets.top - proxy.safeAreaInsets.bottom)
    } action: { height in
      jumpPill.visibleListChanged(height)
    }
    // Tytuł zostaje dla przełącznika okien; widoczny jest „AGENCI (N)" w jednym wierszu paska z „łączę…"
    // i „Nową sesją". Bez dużego tytułu pasek ma stałą wysokość: zwijanie przy przewijaniu haczyło.
    .navigationTitle(UICopy.listTitle(count: state.sessions.count))
    .navigationBarTitleDisplayMode(.inline)
    // The banners (connection, push prompt, new devices) stand over the filter segments in the same inset: a notice
    // about the whole app comes before a control of the list. The segments stand from the first frame.
    .safeAreaInset(edge: .top, spacing: 0) {
      VStack(spacing: 0) {
        // The voice conversation's waiting prompt or end sentence right under the header line it belongs to; nothing
        // while it only runs, so the list does not move.
        VoiceAgentSessionsListStrip()
        BannerStack(
          slots: state.bannerSlots(in: .list, global: memory, transcript: transcriptLink.connection(for: state.viewedSessionId)),
          pushPrompt: state.pushPromptVisible(in: .list, global: memory, now: Date()) ? store : nil,
          deviceNotices: state.pairing.newDevices.isEmpty ? nil : store)
        // The filter segments and the Inbox circle: flat controls on the list's ground, a gap from the navigation bar
        // above. Under the strip they stand in the bar's row instead (`filtersInBar`).
        if !filtersInBar {
          filterRow
            .padding(.horizontal, ListFilterBar.glassEdge)
            .padding(.top, ListFilterBar.barGap)
            .padding(.bottom, ListFilterBar.edgeGap)
        }
      }
      .padding(.top, filtersInBar ? 0 : -ListFilterBar.rise)
      // The header block (the navigation bar's band and this inset) has its own surface, solid at rest and glass
      // while rows pass beneath; it reaches up through the top safe area. On a Mac the iOS app gets no scroll edge
      // effect at all, and the same surface keeps rows from showing sharp behind "AGENTS (N)" and the title bar.
      .background {
        // With the filter row in the bar the list's overlay draws this surface (above).
        if !filtersInBar {
          ListEdgeSurface(place: .header, edges: edges, phone: !besideDetail)
            .ignoresSafeArea(edges: besideDetail ? .top : [.top, .horizontal])
        }
      }
    }
    // The system's top edge effect is hidden, so there is one edge under the header block, not two.
    .scrollEdgeEffectHidden(true, for: .top)
    // With the filter row in the bar, the bar stays while the list scrolls.
    .modifier(ListBarKeptOnScroll(enabled: filtersInBar))
    // The footer bar is docked over the list: `safeAreaBar` instead of `safeAreaInset`, so the list scrolls under the
    // bar, which turns to glass while rows pass beneath, and its last row still scrolls above it. No bottom scroll
    // edge effect: the bar draws its own edge, the soft effect faded the rows before the glass could show them, and
    // the automatic one turned hard beside an open session (a full-width hairline, an opaque band under it; iPad).
    .scrollEdgeEffectHidden(true, for: .bottom)
    .safeAreaBar(edge: .bottom, spacing: 0) {
      ListFooter(
        store: store, stacked: !besideDetail,
        bottomGap: ListFooterMetrics.barBottomGap(safeBottom: column.safeBottom, stacked: !besideDetail),
        edges: edges)
    }
    // The footer reaches the bottom edge of the screen and keeps its own distance from it (from the home indicator):
    // standing above the whole safe area, it looked suspended. The keyboard does not lift it
    // either: SwiftUI counts the iPadOS shortcut bar of a hardware keyboard as the keyboard, and the card jumped up
    // whenever that pill showed. An on-screen keyboard covers it.
    .ignoresSafeArea(edges: .bottom)
    // Beside a session the list, its filter row, pills and footer stand in the box, one screen inset from the
    // window's leading edge and flush with the detail column; the navigation bar above keeps the column's width.
    // The inset is safe area: the filter row, pills and footer keep clear of it, while the list itself ignores it and
    // carries the inset in its leading content margin (above). Where the project note's popover opens is set at the
    // card header (`ProjectTreeList`), not here.
    .modifier(ColumnBox(enabled: besideDetail))
    .safeAreaPadding(.leading, besideDetail ? ControlMetrics.Box.screenInset : 0)
    .background {
      // Tło kolumny także pod paskiem klawiatury iPadOS (bez tego pod stopką stoi jaśniejszy pas); beside a session
      // the column ground around the box, the detail column's own.
      Color(uiColor: Palette.background).ignoresSafeArea()
      // Pomiar bez klawiatury: odstęp stopki liczy się od wskaźnika home, nie od klawiatury.
      Color.clear
        .onGeometryChange(for: ListColumnGeometry.self) { proxy in
          ListColumnGeometry(width: proxy.size.width, height: proxy.size.height, safeBottom: proxy.safeAreaInsets.bottom)
        } action: { column = $0 }
        .ignoresSafeArea(.keyboard)
      // Systemowy przycisk zwijania listy wyłączony także w samym `UISplitViewController`.
      SplitDisplayModeProbe(store: store)
      // The window's vertical bar: under a trailing strip the phone's list runs to the screen's edge
      // (`runsUnderStrip`). Only the stack reads it.
      if !besideDetail { VerticalBarProbe(side: $verticalBar).frame(width: 0, height: 0) }
    }
    .toolbar {
      // Jeden element na całą szerokość między krawędzią a przyciskami, tytuł po lewej.
      ToolbarItem(placement: .principal) {
        if filtersInBar {
          // Under the strip the filter row; the menu of the Active only mode is the strip's first item.
          ListFilterBarLine(columnWidth: column.width) { filterRow }
        } else {
          // "AGENTS (N)" (or "ACTIVE (N)") with the minimum width that keeps it at the leading edge; a tap opens the
          // menu of the Active only mode.
          ListHeaderLine(
            title: navigation.listHeaderTitle(state),
            mode: .current(store: store, navigation: navigation),
            columnWidth: column.width,
            boxInset: besideDetail ? ControlMetrics.Box.screenInset : 0)
        }
      }
      // Napisy, nie przyciski — bez szklanej kapsuły paska narzędzi.
      .sharedBackgroundVisibility(.hidden)
    }
  }

  /// The filter segments and the Inbox circle, under the bar or in its row (`filtersInBar`).
  private var filterRow: some View {
    HStack(spacing: 8) {
      ListFilterBar(store: store, navigation: navigation, ground: controlGround)
      InboxButton(store: store, navigation: navigation, ground: controlGround)
    }
  }

  /// Drzewo projektów: nagłówki i agenci w jednym `List`, zaznaczenie typowane (`ProjectTreeID`).
  @ViewBuilder private func layoutList(_ state: AppState) -> some View {
    // Under the filter segment (`RarogNavigation.listFilter`) and the Active only mode: the same rows the collapse
    // gesture announces.
    let rows = navigation.treeRows(
      state, openCwd: navigation.currentProjectCwd(state), jumpCwd: navigation.previousProjectCwd(state))
    // The segment's (or the mode's) sessions as the list shows them now: they stay when they leave it (held rows).
    let filterMembers = navigation.listHeldMembers(state)
    // Wiersze drzewa, które dostanie kolekcja: przy szkielecie i pustej liście kolekcja ma inne wiersze (pusto).
    let showsTree = rows.showsTree(state)
    let treeIds = showsTree ? rows.map(\.id) : []
    // Odczyt „przed” (`TreeListAnchor`): to ciało liczy się, zanim kolekcja dostanie nowe wiersze.
    let _ = treeAnchor.body(ids: treeIds, columnHidden: navigation.listHidden) { [navigation, store] in
      navigation.listSelection(store.state)
    }
    let _ = returnScroll.body(ids: treeIds, besideDetail: besideDetail, navigation: navigation, anchor: treeAnchor) {
      [navigation, store] in navigation.lastVisitedSession(store.state)
    }
    // The pills count the same rows the collection gets, coordinated as the tree draws them (a folded coordinator
    // counts its threads); the skeleton and the empty list have none.
    let pillRows = treeIds.isEmpty
      ? [] : rows.coordinated(state, expanded: navigation.expandedCoordinators).map(ListJumpPill.Row.init)
    let _ = jumpPill.body(
      rows: pillRows, hidden: navigation.listHidden,
      filter: navigation.listFilter, hidesIdle: navigation.listHidesIdle, anchor: treeAnchor)
    List(selection: treeSelection(rows)) {
      if !state.sessionsLoaded {
        ForEach(0..<5, id: \.self) { _ in
          SkeletonRow().padding(.trailing, stripReach).modifier(PlainListRow(highlighted: false))
        }
      } else {
        // Without sessions the tree stands only while an open project has a card; otherwise the list's own sentence,
        // also in place of the filter's sentence row.
        if !showsTree {
          emptyRow
        } else {
          ProjectTreeRows(
            rows: rows, store: store, navigation: navigation, besideDetail: besideDetail, anchor: treeAnchor,
            hardwareKeyboard: hardwareKeyboard, trailingReach: stripReach, renamer: renamer
          ) { id in Task { await navigation.close(id, store: store) } }
        }
      }
    }
    // Beside a session the column's leading safe area is the box's screen inset (`body`), not room the rows should
    // keep clear of. Taken by the list, it became part of each cell's safe area: a cell overlapping it pushed its
    // content in by the overlap, off the tree's insets, and a swiped cell no longer came back to the place its card's
    // stand-in waits at. The leading content margin carries the inset instead. Under a folded foldable's strip the
    // phone's list ignores the trailing safe area the same way, and the rows' trailing insets carry it
    // (`stripReach`). Elsewhere in the stack (phone) the list keeps the safe area, a landscape notch included.
    .ignoresSafeArea(.container, edges: besideDetail ? .leading : runsUnderStrip ? .trailing : [])
    // The leading safe area the list ignores beside a session: the box's screen inset, plus the sensor housing of a
    // phone in landscape; and the trailing one it ignores under the strip: the strip's width. One modifier for both:
    // with a second `onGeometryChange` on the list, `ProjectCardSliceTests.testFoldLeavesGapUnderCardClean` saw the
    // gap under a folding card dirty in one frame of the fold (iPad simulator, iOS 27.2); keep them together.
    .onGeometryChange(for: [CGFloat].self) { [$0.safeAreaInsets.leading, $0.safeAreaInsets.trailing] } action: {
      ignoredLeading = $0[0]
      ignoredTrailing = $0[1]
    }
    // The edge surfaces flip only when rows start or stop passing under an edge, not on every scrolled frame.
    .onScrollGeometryChange(for: ListEdgeState.self) { geometry in
      ListEdgeState(ListJumpPill.Viewport(
        offset: geometry.contentOffset.y, boundsHeight: geometry.containerSize.height,
        contentHeight: geometry.contentSize.height, insetTop: geometry.contentInsets.top,
        insetBottom: geometry.contentInsets.bottom))
    } action: { [edges] _, state in
      edges.update(state)
    }
    // Only the inset: it changes with the bar and the banners, not while the list scrolls.
    .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, top in barBottom = top }
    // Kolekcja ma już nowe wiersze (`onChange` przychodzi po `performBatchUpdates`): od nich liczy się następny odczyt.
    .onChange(of: treeIds, initial: true) { _, ids in
      treeAnchor.didApply(ids)
      jumpPill.didApply(ids)
    }
    .onChange(of: filterMembers, initial: true) { _, members in navigation.noteListFilterShown(members) }
    // A renamed row waits for the server's label; the new name arriving ends the wait at once.
    .onChange(of: renamer.awaitedLabels(in: state)) { _, labels in
      for (id, label) in labels { renamer.labelChanged(id, to: label) }
    }
    .onReceive(HeaderTabsSlot.keyboardChanges) { _ in hardwareKeyboard = TerminalKeyboard.isConnected() }
    // Another screen opening (a row, a notification, a shortcut), the drawer closing and the background end a rename
    // field as Esc does: back on the list no field waits with a half-typed name, and nothing was sent. The closed
    // drawer keeps the list, so a field left in it would keep the keyboard out of sight and Return would still save.
    .onChange(of: navigation.detail) { cancelRename() }
    .onChange(of: navigation.drawerOpen) { _, open in if !open { cancelRename() } }
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { hardwareKeyboard = TerminalKeyboard.isConnected() }
      if phase == .background {
        cancelRename()
        // Rows that left the filter segment go at a calm moment, not under a finger.
        navigation.releaseListFilterHeld(store.state)
      }
    }
  }

  private func cancelRename() {
    if let id = renamer.editing { renamer.cancel(id) }
  }

  private var emptyRow: some View {
    Text(UICopy.listEmpty)
      .appFont(.body)
      .foregroundStyle(Color(uiColor: Palette.muted))
      .padding(.trailing, stripReach)
      .modifier(PlainListRow(highlighted: false))
      .accessibilityIdentifier("list.empty")
  }

  /// Zaznaczenie drzewa, typowane (`ProjectTreeID`): agent zaznacza sesję; nagłówek projektu z agentami zwija się
  /// albo rozwija bez ruszania trasy, a bez agentów wchodzi w projekt jedną nawigacją (`ProjectTreeHeaderModel.tap`).
  /// Zaznaczony zostaje wiersz sesji na ekranie.
  private func treeSelection(_ rows: [ProjectTreeRow]) -> Binding<ProjectTreeID?> {
    // In the stack, a session opened from an Inbox card is not the list's selection: a new selection makes the
    // collapsed split pop its detail stack, which would take the session pushed above the Inbox straight off.
    Binding(get: {
      guard besideDetail || !navigation.inboxBehindSession else { return nil }
      return navigation.listSelection(store.state).map(ProjectTreeID.session)
    }, set: { next in
      switch next {
      case let .project(cwd)?:
        switch rows.header(cwd)?.tap ?? .open {
        case let .toggle(collapse):
          // Stuknięcie i Return: jeden projekt, nagłówek stoi (`TreeToggleGesture.project`).
          ProjectTreeRows.toggle(
            [cwd], collapse: collapse, gesture: .project, navigation: navigation, store: store,
            anchor: treeAnchor, reduceMotion: reduceMotion)
        case .open:
          navigation.openProject(cwd, state: store.state)
        }
      case let .session(id)?:
        selection.wrappedValue = id
      case .emptyFilter?, .terminals?, .terminal?, .newTerminal?, .idleHidden?:
        // The filter's sentence row is not a target; the terminals row, the rows it unfolds and the Active only
        // mode's count row act with their own buttons.
        break
      case nil:
        selection.wrappedValue = nil
      }
    })
  }

  private var selection: Binding<String?> {
    // Na trasie terminala zaznaczony jest wpis Codexa, który w nim stoi.
    Binding(get: { navigation.listSelection(store.state) }, set: { next in
      let current = navigation.listSelection(store.state)
      if next != current {
        // Ślad zmiany zaznaczenia z listy: odbicie po Cmd+L (X → Y → X) widać w `client.log`
        // jako zmianę z listy kilkadziesiąt ms po zmianie ekranu. Same skrócone identyfikatory.
        let since = navigation.screenChangedAt.map { Date().timeIntervalSince($0) }
        store.trace(DiagnosticsTrace.listSelection(from: current, to: next, sinceScreenChange: since))
      }
      navigation.selectSession(next)
    })
  }
}

/// Wymiary kolumny listy: szerokość (nagłówek), cała wysokość i dolna strefa bezpieczna bez klawiatury (stopka).
struct ListColumnGeometry: Equatable {
  var width: CGFloat = 0
  var height: CGFloat = 800
  var safeBottom: CGFloat = 0
}

/// Akcje wiersza agenta, jak w Mailu. Przesunięcie w lewo: „×" — czerwony przycisk zamyka od razu, a pełne
/// przesunięcie zamyka bez stuknięcia, tak samo jak przełącznik „Przeczytane” (potwierdzeniem
/// jest samo przesunięcie, bez pytania); Codex, nieznany silnik i sesja nieobsługiwana go nie mają. Przesunięcie
/// w prawo: przełącznik „Przeczytane / Nieprzeczytane" stojącego wyniku (`AppState.readToggle`) — także dla
/// Codexa. Obie akcje są też w menu kontekstowym, tam wybór pozycji zamyka od razu. Lista z pamięci podręcznej nie ma
/// żadnej. Wpina je `ProjectTreeRows`. The context menu starts with Rename when the row offers it
/// (`SessionRename.available`): the row turns into a field (`SessionRenameField`).
struct RowActions: ViewModifier {
  let session: SessionSummary?
  let readToggle: ReadToggle?
  /// Opens the row's rename field; `nil` — no item.
  var rename: (() -> Void)?
  let close: (String) -> Void
  let setRead: (String, Bool) -> Void

  func body(content: Content) -> some View {
    if let session, session.canClose || readToggle != nil {
      content
        // Swipe pills show the icon only; the label stays for VoiceOver. With a label iOS puts it inside the pill of
        // a two-line row (176 pt wide), and the row moved 196 pt, so a short title left the screen (measured on
        // iOS 27); with the icon only the row moves 80 pt.
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
          readButton(session, label: UICopy.readToggleSwipe).labelStyle(.iconOnly)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
          closeButton(session, role: nil).labelStyle(.iconOnly)
        }
        .contextMenu {
          if let rename {
            Button(UICopy.renameSession, systemImage: "pencil", action: rename)
              .accessibilityIdentifier("list.rename")
          }
          readButton(session, label: UICopy.readToggleMenu)
          closeButton(session, role: .destructive)
        }
    } else {
      content
    }
  }

  @ViewBuilder private func readButton(_ session: SessionSummary, label: (ReadToggle) -> String) -> some View {
    if let readToggle {
      let read = readToggle == .markRead
      Button { setRead(session.id, read) } label: {
        Label(label(readToggle), systemImage: read ? "message" : "message.badge")
      }
      .tint(Color(uiColor: Palette.new))
    }
  }

  /// The swipe pill takes no role: with `.destructive` UIKit deletes the row from the collection right after the tap,
  /// while the session stays in the data until the server answers. SwiftUI then puts the row back and the list
  /// snapshot deletes it again; when the answer overtook the snapshot the item counts no longer matched and the app
  /// crashed (`Invalid_Number_Of_Items_In_Section`, `ListSwipeCloseCrashTests`, iOS 27). The pill keeps the system
  /// red by `tint`; the row leaves the list only with the snapshot. The context menu deletes nothing on its own and
  /// keeps the destructive role (red item).
  @ViewBuilder private func closeButton(_ session: SessionSummary, role: ButtonRole?) -> some View {
    if session.canClose {
      Button(role: role) { close(session.id) } label: {
        Label(UICopy.closeLabel(session), systemImage: "xmark")
      }
      .tint(Color(uiColor: .systemRed))
    }
  }
}

/// Sonda UIKit podziału, na wypadek systemowej ikony zwijania listy, którą iPad pokazał po aktualizacji apki.
/// OSTROŻNOŚĆ, nie diagnoza: na symulatorze zgłoszenia nie odtworzył ani start nowego buildu
/// zainstalowanego na stary bez resetu stanu, ani zmiana szerokości `compact` → `regular` (`SplitToggleUITests`),
/// a ślad pierwszego podziału mówił wtedy `uchwyt=never` (zmierzone na iOS 27: `.toolbar(removing:)`
/// ustawia to samo). Obok `.toolbar(removing: .sidebarToggle)` na liście sonda ustawia
/// `displayModeButtonVisibility = .never` wprost na `UISplitViewController`, za każdym razem, gdy widok wchodzi do
/// okna, gdy zmienia się rozmiar okna i gdy lista się przerysowuje — tylko gdy wartość jest inna, więc nie dokłada
/// przebiegów układu (pętla z `.sidebarToggle` na kolumnie, komentarz w `SessionListView.body`).
/// `presentsWithGesture` stays on beside a column: the edge gesture still hides and shows the list. Where the list is
/// a drawer (`ListPlacement.drawer`), the split view stands at the screen alone with an empty side column, which
/// carries this probe with the gesture off: the edge gesture would slide that empty column in.
/// Przy pierwszym podziale jedna linia śladu (`client.log`): rozmiar okna, faza sceny, stan apki i to, czy system
/// stawiał wtedy swój przycisk — z niej następne zgłoszenie powie, w jakim stanie apka wstała.
struct SplitDisplayModeProbe: UIViewRepresentable {
  let store: RarogStore
  var presentsWithGesture = true

  func makeUIView(context: Context) -> SplitDisplayModeProbeView {
    SplitDisplayModeProbeView()
  }

  func updateUIView(_ view: SplitDisplayModeProbeView, context: Context) {
    view.trace = { [store] in store.trace($0) }
    view.scenePhase = context.environment.scenePhase
    view.presentsWithGesture = presentsWithGesture
    view.apply()
  }
}

final class SplitDisplayModeProbeView: UIView {
  var trace: (@MainActor (String) -> Void)?
  var scenePhase: SwiftUI.ScenePhase = .active
  var presentsWithGesture = true
  private var traced = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    registerForTraitChanges([UITraitHorizontalSizeClass.self]) {
      (view: SplitDisplayModeProbeView, _: UITraitCollection) in
      view.apply()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    apply()
  }

  /// Systemowy przycisk wyłączony; przy pierwszym podziale ślad stanu sprzed wyłączenia.
  func apply() {
    guard window != nil, let split = splitController else { return }
    if !traced, let trace {
      traced = true
      trace(Self.summary(split: split, phase: scenePhase, app: UIApplication.shared.applicationState))
    }
    if split.displayModeButtonVisibility != .never { split.displayModeButtonVisibility = .never }
    if split.presentsWithGesture != presentsWithGesture { split.presentsWithGesture = presentsWithGesture }
    // The drawer's empty column (the gesture off) on screen: at a narrow regular width the split view lays its column
    // over the screen and does not take SwiftUI's later `.detailOnly`, so the probe hides it itself. Its write goes
    // through the `columns` binding, which ignores it there.
    if !presentsWithGesture, !split.isCollapsed, split.displayMode != .secondaryOnly {
      split.hide(.primary)
    }
  }

  private var splitController: UISplitViewController? {
    var responder: UIResponder? = self
    while let current = responder {
      if let split = current as? UISplitViewController { return split }
      responder = current.next
    }
    return nil
  }

  /// Linia śladu (`DiagnosticsTrace.split`) z bieżącego stanu podziału, sceny i apki.
  static func summary(split: UISplitViewController, phase: SwiftUI.ScenePhase, app: UIApplication.State) -> String {
    let size = switch split.traitCollection.horizontalSizeClass {
    case .compact: "compact"
    case .regular: "regular"
    default: "?"
    }
    let scene = switch phase {
    case .active: "active"
    case .inactive: "inactive"
    case .background: "background"
    @unknown default: "?"
    }
    let state = switch app {
    case .active: "active"
    case .inactive: "inactive"
    case .background: "background"
    @unknown default: "?"
    }
    let visibility = switch split.displayModeButtonVisibility {
    case .automatic: "automatic"
    case .never: "never"
    case .always: "always"
    @unknown default: "?"
    }
    let item = split.displayModeButtonItem
    let inBar = split.viewControllers.contains { column in
      let items = (column as? UINavigationController)?.viewControllers.map(\.navigationItem) ?? [column.navigationItem]
      return items.contains { navigationItem in
        (navigationItem.leftBarButtonItems ?? []).contains(item)
          || navigationItem.leadingItemGroups.contains { $0.barButtonItems.contains(item) }
      }
    }
    return DiagnosticsTrace.split(size: size, phase: scene, app: state, button: visibility, inBar: inBar)
  }
}

/// Szkielet przed pierwszym stanem listy: pusto ≠ ładuję.
struct SkeletonRow: View {
  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Circle().fill(Color(uiColor: Palette.border)).frame(width: 9, height: 9).padding(.top, 6)
      VStack(alignment: .leading, spacing: 6) {
        RoundedRectangle.ghost.fill(Color(uiColor: Palette.border)).frame(width: 180, height: 14)
        RoundedRectangle.ghost.fill(Color(uiColor: Palette.border)).frame(width: 110, height: 10)
      }
    }
    .padding(.vertical, 6)
    .accessibilityHidden(true)
  }
}
#endif

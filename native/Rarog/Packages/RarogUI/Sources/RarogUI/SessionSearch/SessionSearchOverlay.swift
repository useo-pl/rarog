#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The session search window: the search field (with the "in harbor" chip when scoped) over a vertical list of the
// machine's rows (the tabs of every project; scoped, the tabs of one project). Opened by Cmd+K, the magnifier or a
// tap on the current tab it is centred across the app window with its top edge fixed, on the popover glass with the
// block radius; on the phone the field stands at the bottom, the window 8 pt over the message field (above the keyboard
// when no field is on display or the room over it is too low), and the rows run upward. Opened from
// the siblings chip it is the project's window: it stands under the bar (`SessionSearchPlacement`), 340 pt wide, on
// the popover glass with the popover radius, the field at the top on every device, the rows with their Cmd keys and
// a line before the terminals. It appears and disappears at once, without dimming underneath and without animation,
// and stays until a human picks a row or closes it. A SwiftUI overlay, never a presented controller, so the
// presentation gate does not take it for a sheet and close it; the window takes the focus through its UIKit key
// receiver (`SessionSearchKeyResponder`), and a close without a jump gives the caret back where it was. A row is
// `SessionSearchRowView`, a project row ("New Session · project" with a Terminal button) `SessionSearchProjectRowView`,
// and the window's hairline parts the project rows from the results when both stand; the host starts what a project row asks for (`SessionSearchHost.start`). While the window stands the navigation's
// sentence (a refused terminal) stands inside it, beside the field, not under the tab bar it covers. Owner: shortcuts.

/// Wires the search window to the root of the views: the window, the keys, the presentation gate and the jump.
struct SessionSearchHost: ViewModifier {
  let store: RarogStore
  let navigation: RarogNavigation
  let search: SessionSearch
  @State private var watch: SessionSearchWatch?

  func body(content: Content) -> some View {
    content
      .overlay {
        SessionSearchOverlay(store: store, navigation: navigation, search: search)
      }
      .onAppear(perform: wire)
      .onDisappear {
        search.cancel(.sceneInactive)
        watch?.stop()
      }
      // A screen change under the window (a shortcut, a notification, the result of "New Session") closes it.
      .onChange(of: navigation.detail) { search.cancel(.screenChange) }
      .onChange(of: store.state.auth == .loggedIn) { _, loggedIn in
        if !loggedIn { search.cancel(.loggedOut) }
      }
      // The rows follow the tabs of all projects while the window stands: a new tab comes in, a closed one leaves,
      // a renamed one is ranked again. Built only while the window stands.
      .onChange(of: search.windowShown ? navigation.searchEntries(store.state) : []) { _, entries in
        search.setChanged(entries)
      }
      // The project rows follow the projects the same way: an opened, closed or pinned project ranks them again.
      .onChange(of: search.windowShown ? navigation.searchProjects(store.state) : []) { _, projects in
        search.projectsChanged(projects)
      }
  }

  private func wire() {
    guard watch == nil else { return }
    let watch = SessionSearchWatch(search: search) { SessionSearchPresentationGate.isBlocked() }
    self.watch = watch
    // Weakly: the watch holds the search window, so a strong closure would make a cycle; `@State` holds the watch.
    search.onWatch = { [weak watch] on in
      if on { watch?.start() } else { watch?.stop() }
    }
    search.onOpen = { [navigation, store] tab in
      // The gate and the scene once more right before the jump: a window may have appeared, or the app left the
      // foreground, after the last check. The target is checked against the tabs of all projects now.
      guard SessionSearchPresentationGate.sceneIsActive(), !SessionSearchPresentationGate.isBlocked() else {
        return false
      }
      return navigation.openSearchTab(tab, state: store.state)
    }
    search.entries = { [navigation, store] in navigation.searchEntries(store.state) }
    search.projects = { [navigation, store] in navigation.searchProjects(store.state) }
    search.onStart = { [navigation, store] start in
      guard SessionSearchPresentationGate.sceneIsActive(), !SessionSearchPresentationGate.isBlocked() else {
        return false
      }
      return Self.start(start, navigation: navigation, store: store)
    }
  }

  /// A project row's start: a new session in the project at once with the remembered settings, as the "+" of the
  /// project's header on the list starts one, or a new terminal there the way the list's "New Terminal" does, with
  /// their gates (nothing while a session is being created, no terminal while it is off). A start the navigation
  /// refuses (launches blocked, every terminal slot taken) posts its sentence and opens nothing. A project gone or
  /// being closed since the window last read the projects starts nothing either.
  /// `false` = nothing started, the window stands and reads the rows again.
  @MainActor
  static func start(_ start: SessionSearchStart, navigation: RarogNavigation, store: RarogStore) -> Bool {
    let cwd = switch start {
    case let .session(cwd), let .terminal(cwd): cwd
    }
    guard navigation.searchCanStart(in: cwd, state: store.state) else { return false }
    switch start {
    case let .session(cwd):
      guard !navigation.creating else { return false }
      // Read before the start: a blocked launch posts its sentence and the window stands to show it. A refusal by the
      // server comes after the window closed and stands under the tab bar.
      let refused = store.state.launchBlocked
      Task.immediate { await navigation.createSession(in: cwd, store: store) }
      return !refused
    case let .terminal(cwd):
      let actions = ProjectTreeRows.terminalActions(cwd, navigation: navigation, store: store)
      guard actions.newTerminalEnabled else { return false }
      let refused = navigation.terminalRefusal(.next, in: cwd, state: store.state) != nil
      actions.newTerminal()
      return !refused
    }
  }

  /// A tap on the siblings chip: the window scoped to the project `scope` (the bar's project), standing under
  /// `anchor` (the bar, window coordinates; `nil` = centred). Silent without login and while anything is presented.
  /// `keyboard`: a hardware keyboard is connected. The tab on screen is the bar's current tab (a Rarog terminal with
  /// an agent inside stands on the terminal's tab); without one (a terminal being opened) the window opens with no
  /// selection.
  static func openScoped(
    search: SessionSearch, store: RarogStore, navigation: RarogNavigation, scope: String? = nil,
    anchor: CGRect? = nil, keyboard: Bool = TerminalKeyboard.isConnected()
  ) {
    let state = store.state
    guard state.auth == .loggedIn, !SessionSearchPresentationGate.isBlocked() else { return }
    search.openScoped(
      keyboard: keyboard, entries: navigation.searchEntries(state), current: navigation.currentTab(state),
      scope: scope, anchor: anchor, projects: navigation.searchProjects(state),
      fieldAtBottom: SessionSearchOverlay.fieldAtBottom)
  }
}

struct SessionSearchOverlay: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let search: SessionSearch
  /// The window's text field finds the key receiver, which owns the focus, through this.
  @State private var link = SessionSearchFocusLink()
  /// The window with the search field and one row: the field (30 pt and its 10 pt bands), the hairline, a row and
  /// the list's 6 pt bands. Less room over the message field and the window stands at the bottom as without a field.
  @AppScaledMetric(relativeTo: .subheadline) private var leastHeight: CGFloat = 50 + 1 + 54 + 12

  static let maxWidth: CGFloat = 560
  /// At most this many rows without scrolling.
  static let maxRows = 8
  /// The window never takes more of the app window's height than this, also at the largest type.
  static let maxHeightFraction: CGFloat = 0.7
  /// The phone: the field at the bottom over the message field (`SessionSearchPlacement.overField`), the rows growing
  /// upward from the field (the project rows nearest it, then the best session match), across the width and up to the full height over the message field.
  /// The centred window's layout; the window under the tab bar keeps the field at the top on the phone too.
  static var fieldAtBottom: Bool { UIDevice.current.userInterfaceIdiom == .phone }

  /// Where the field stands for a window with or without an anchor.
  static func fieldAtBottom(anchored: Bool) -> Bool { fieldAtBottom && !anchored }

  var body: some View {
    let shown = search.windowShown
    let anchor = search.machine.anchor
    let bottom = Self.fieldAtBottom(anchored: anchor != nil)
    GeometryReader { proxy in
      ZStack(alignment: bottom ? .bottom : .center) {
        if shown {
          // An invisible layer under the window: a tap outside closes it and does not reach the screen underneath.
          Color.clear
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture { search.cancel(.outside) }
            .accessibilityHidden(true)
          if let anchor {
            anchored(under: anchor, in: proxy)
          } else {
            let over = bottom ? overField(in: proxy) : nil
            SessionSearchWindow(
              rows: rows, projects: projects, search: search, link: link, fieldAtBottom: bottom,
              starts: starts(projects), notice: navigation.notice, dismissNotice: { navigation.clearNotice($0) })
              .frame(width: min(Self.maxWidth, proxy.size.width - (bottom ? 16 : 32)))
              // The frame caps the height and stands in the middle of the overlay; the window inside is as tall as
              // its content, at the top of the frame, so typing that narrows the rows moves only its bottom edge and
              // the field stays put (on the phone at the frame's bottom, right over the message field or the
              // keyboard).
              .frame(
                maxHeight: over?.maxHeight
                  ?? (bottom ? proxy.size.height - 16 : proxy.size.height * Self.maxHeightFraction),
                alignment: bottom ? .bottom : .top)
              .padding(.bottom, over?.bottomInset ?? (bottom ? 8 : 0))
          }
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: bottom ? .bottom : .center)
      // Also when the jump to a session carries its own animation: the window does not fade, it vanishes.
      .animation(nil, value: shown)
    }
    // The window's key receiver stays for the life of the overlay; it takes the keyboard only on the machine's
    // request (no touches, zero size).
    .background { SessionSearchKeyAnchor(search: search, link: link).frame(width: 0, height: 0) }
    .allowsHitTesting(shown)
  }

  /// The project's window under the tab bar: its top-leading corner under the anchor's bottom-leading one, its top
  /// edge fixed while typing narrows the rows. The rows carry the Cmd keys of the bar on screen (with a hardware
  /// keyboard) and a line before the terminals.
  private func anchored(under anchor: CGRect, in proxy: GeometryProxy) -> some View {
    let place = SessionSearchPlacement.anchored(under: anchor, in: proxy.frame(in: .global))
    let keys = SessionSearchRows.keys(navigation, state: store.state, hardwareKeyboard: search.hasKeyboard)
    return SessionSearchWindow(
      rows: rows, projects: projects, search: search, link: link, fieldAtBottom: false,
      starts: starts(projects), notice: navigation.notice, dismissNotice: { navigation.clearNotice($0) },
      anchored: true, keys: keys, divider: SessionSearchRows.divider(search.machine)
    )
    .frame(width: place.width)
    .frame(maxHeight: place.maxHeight, alignment: .top)
    .padding(.leading, place.origin.x)
    .padding(.top, place.origin.y)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  /// The phone's global window over the message field on display, when the room over it holds the search field and
  /// one row. A field under an open drawer is no field on display: the screen withdraws its edge only on its next
  /// layout pass, and a drawer opening over the screen lays nothing out there.
  private func overField(in proxy: GeometryProxy) -> SessionSearchPlacement.OverField? {
    guard let edge = search.promptEdge, !navigation.drawerCoversScreen(store.state) else { return nil }
    return SessionSearchPlacement.overField(edge: edge.y, in: proxy.frame(in: .global), least: leastHeight)
  }

  /// The machine's rows, their sessions live from the state. "You're here" is the tab on screen.
  private var rows: [SessionSearchRow] {
    SessionSearchRows.rows(search.machine, state: store.state)
  }

  /// The machine's project rows.
  private var projects: [SessionSearchProjectRow] { SessionSearchRows.projectRows(search.machine) }

  /// The project rows whose Terminal button acts: the gate of the list's New Terminal for that project.
  private func starts(_ projects: [SessionSearchProjectRow]) -> Set<String> {
    Set(projects.map(\.cwd).filter { cwd in
      ProjectTreeRows.terminalActions(cwd, navigation: navigation, store: store).newTerminalEnabled
    })
  }
}

/// The window: the field with the magnifier and the scope chip, the rows (or a note), the key hints with a hardware
/// keyboard. On the phone the field stands at the bottom and the rows above it run upward.
private struct SessionSearchWindow: View {
  let rows: [SessionSearchRow]
  /// The project rows: "New Session · project" with a Terminal button.
  let projects: [SessionSearchProjectRow]
  let search: SessionSearch
  let link: SessionSearchFocusLink
  let fieldAtBottom: Bool
  /// The projects whose Terminal button acts.
  let starts: Set<String>
  /// The sentence of the navigation (a refused terminal, a blocked launch): drawn inside the window, since the window
  /// covers the place under the tab bar where it stands otherwise. `RarogNavigation.post` has announced it already.
  let notice: RarogNavigation.Notice?
  let dismissNotice: (UUID) -> Void
  /// The project's window under the tab bar: the popover radius, a deeper shadow, the rows in the project look.
  var anchored = false
  /// The Cmd digit of each row's tab (the bar on screen); a row without one shows no key.
  var keys: [ProjectTabRef: Int] = [:]
  /// The row the line before the terminals stands above.
  var divider: ProjectTabRef?
  @AccessibilityFocusState private var spokenRow: SessionSearchItem?
  /// The approximate height of a row (the name and the line under it): the ceiling of eight rows grows with the type.
  @AppScaledMetric(relativeTo: .subheadline) private var rowHeight: CGFloat = 54

  private var machine: SessionSearchMachine { search.machine }

  /// Every row the window shows: the tabs and the project rows.
  private var count: Int { rows.count + projects.count }

  /// The window's outline: the block radius centred, the popover radius under the tab bar.
  private var shape: RoundedRectangle {
    anchored ? RoundedRectangle(cornerRadius: Radius.popover, style: .continuous) : .block
  }

  var body: some View {
    VStack(spacing: 0) {
      if fieldAtBottom {
        content
        hairline
        noticeCard
        field
      } else {
        field
        noticeCard
        hairline
        content
      }
      // Key hints only with a hardware keyboard; without it a row is picked by a tap.
      if search.hasKeyboard { footer }
    }
    .floatingGlassCard(shape, deep: anchored)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(SessionSearchRows.label(scope: machine.scope))
    .accessibilityAddTraits(.isModal)
    // The VoiceOver "back" gesture closes the window without a jump: the background under the window is hidden from
    // VoiceOver, and an empty window would have no other way out.
    .accessibilityAction(.escape) { search.cancel(.outside) }
    .accessibilityIdentifier("search.window")
    .onAppear { speak() }
    .onChange(of: machine.selectionSerial) { speak() }
    .onChange(of: count) { _, count in announceCount(count) }
  }

  /// The navigation's sentence beside the field, the card it is under the tab bar.
  @ViewBuilder private var noticeCard: some View {
    if let notice {
      NavigationNoticeCard(notice: notice, dismiss: dismissNotice, identifier: "search.notice")
        .padding(.bottom, fieldAtBottom ? 0 : 8)
    }
  }

  private var hairline: some View {
    Rectangle().fill(Color(uiColor: Palette.border)).frame(height: 1)
  }

  /// The search field after a magnifier glyph and, in a scoped window, the "in harbor" chip; on the phone a Cancel
  /// button after it, since the window there leaves little room to tap outside.
  private var field: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass")
        .appFont(.subheadline)
        .foregroundStyle(Color(uiColor: Palette.muted2))
        .accessibilityHidden(true)
      if let scope = machine.scope {
        Text(SessionSearchRows.chip(scope: scope))
          .appFont(.caption)
          .foregroundStyle(Color(uiColor: Palette.text))
          .lineLimit(1)
          .truncationMode(.middle)
          .padding(.horizontal, 8)
          .padding(.vertical, 3)
          // The fill of a chosen control on the popover glass: it shows on the glass over any backdrop.
          .background(Color(uiColor: ControlGround.surface.selected), in: Capsule())
          .accessibilityIdentifier("search.scope")
      }
      // The field's own height: a UIKit text field hugs loosely and would take the window's spare height.
      SessionSearchQueryField(search: search, link: link, text: machine.query.text)
        .frame(minHeight: 30)
        .fixedSize(horizontal: false, vertical: true)
      if fieldAtBottom {
        Button(UICopy.cancel) { search.cancel(.outside) }
          .appFont(.subheadline)
          .foregroundStyle(Color(uiColor: Palette.text))
          .buttonStyle(.plain)
          .accessibilityIdentifier("search.cancel")
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 10)
  }

  @ViewBuilder private var content: some View {
    if let empty = SessionSearchRows.empty(machine, count: count) {
      note(empty)
    } else {
      Group {
        if count <= SessionSearchOverlay.maxRows {
          // Fits in the window: no scrolling; at a large type even a short list scrolls.
          ViewThatFits(in: .vertical) {
            list
            scrolling
          }
        } else {
          scrolling.frame(maxHeight: rowHeight * CGFloat(SessionSearchOverlay.maxRows))
        }
      }
      .padding(anchored ? 8 : 6)
      if machine.scope != nil, machine.query.isEmpty, rows.count == 1, rows[0].isCurrent {
        note(UICopy.searchOnlyCurrent)
      }
    }
  }

  /// The scrolling list: the selection always stays in view. The rows are live, so tabs that come in or leave before
  /// the selected row move it while the selection stays on its tab; the list scrolls it back, or Return would confirm
  /// a row out of sight. On the phone the list starts at its bottom, where the best match stands.
  private var scrolling: some View {
    ScrollViewReader { proxy in
      ScrollView { list }
        .defaultScrollAnchor(fieldAtBottom ? .bottom : .top)
        .onAppear { proxy.scrollTo(machine.selection, anchor: .center) }
        .onChange(of: machine.selection) { _, id in proxy.scrollTo(id, anchor: .center) }
        .onChange(of: machine.items) { proxy.scrollTo(machine.selection, anchor: .center) }
    }
  }

  /// The rows from the field outward in the machine's order (`SessionSearchMachine.items`): from the top, and on the
  /// phone from the bottom, so the first row is nearest the field and the project rows stand nearest it there. Under
  /// the tab bar a line stands before the project's terminals; a hairline parts the results from the project rows.
  private var list: some View {
    let items = fieldAtBottom ? Array(machine.items.reversed()) : machine.items
    let tabs = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let projects = Dictionary(projects.map { ($0.cwd, $0) }, uniquingKeysWith: { first, _ in first })
    let line = SessionSearchRows.projectsLine(machine, tabs: rows.count)
    return VStack(spacing: 2) {
      ForEach(items, id: \.self) { entry in
        switch entry {
        case let .tab(tab):
          if let item = tabs[tab] { tabRow(item) }
        case let .project(cwd):
          if let item = projects[cwd] { projectRow(item, line: cwd == line) }
        }
      }
    }
  }

  @ViewBuilder private func tabRow(_ item: SessionSearchRow) -> some View {
    if item.id == divider {
      Rectangle()
        .fill(Color(uiColor: Palette.rowSeparator))
        .frame(height: 1)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
    Button {
      search.tapRow(item.id)
    } label: {
      // A pointer (trackpad, mouse) lights the row like a tab and an agent on the list; a finger does not.
      RarogHoverReader { hovered in
        SessionSearchRowView(
          item: item, selected: item.id == machine.selected, hovered: hovered,
          style: anchored ? .project : .search, key: keys[item.id])
      }
    }
    .buttonStyle(.plain)
    // No keyboard focus: the window does not take keys from the screen underneath.
    .focusable(false)
    .accessibilityFocused($spokenRow, equals: .tab(item.id))
    .accessibilityAddTraits(item.id == machine.selected ? .isSelected : [])
    .accessibilityIdentifier("search.row.\(item.key)")
    .id(SessionSearchItem.tab(item.id))
  }

  /// A project row; `line`: the window's hairline above it, parting the results from the project rows. Not a row: it
  /// takes no selection, no tap and no VoiceOver stop.
  @ViewBuilder private func projectRow(_ item: SessionSearchProjectRow, line: Bool) -> some View {
    if line {
      hairline
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }
    SessionSearchProjectRowView(
      item: item, selected: machine.selection == item.id, terminalEnabled: starts.contains(item.cwd),
      open: { search.tapProject(item.cwd) }, terminal: { search.tapProjectTerminal(item.cwd) }, spoken: $spokenRow)
      .id(item.id)
  }

  private func note(_ text: String) -> some View {
    Text(text)
      .appFont(.subheadline)
      .foregroundStyle(Color(uiColor: Palette.muted))
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 14)
      .padding(.vertical, 14)
      .accessibilityIdentifier("search.note")
  }

  /// The key hints; where the whole row does not fit (the 340 pt window under the tab bar) the Option+Return hint gives
  /// way first, so the keys that move, pick and close stay whole.
  private var footer: some View {
    let scoped = machine.scope != nil
    return VStack(spacing: 0) {
      hairline
      ViewThatFits(in: .horizontal) {
        hints(UICopy.searchHints(scoped: scoped))
        hints(UICopy.searchHints(scoped: scoped, terminal: false))
      }
      .padding(.horizontal, 14)
      .padding(.vertical, 8)
    }
    .foregroundStyle(Color(uiColor: Palette.muted2))
    .lineLimit(1)
    .accessibilityHidden(true)
  }

  private func hints(_ hints: [(key: String, action: String)]) -> some View {
    HStack(spacing: 14) {
      ForEach(Array(hints.enumerated()), id: \.offset) { _, hint in
        HStack(spacing: 5) {
          Text(hint.key)
            .appFont(.caption.monospaced())
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle.ghost.strokeBorder(Color(uiColor: Palette.border)))
          Text(hint.action).appFont(.caption)
        }
      }
      Spacer(minLength: 0)
    }
  }

  /// VoiceOver: the focus on the selected row and its sentence after every change. Every change has its own event
  /// (the opening number and the change number), so a quick return to the same row is read too.
  private func speak() {
    spokenRow = machine.selection
    let sentence: String? =
      switch machine.selection {
      case let .tab(tab)?: rows.first { $0.id == tab }?.spoken(now: Date())
      case let .project(cwd)?: projects.first { $0.cwd == cwd }?.spoken
      case nil: nil
      }
    guard let sentence else { return }
    Announcer.shared.say(sentence, eventID: "search-\(machine.opening)-\(machine.selectionSerial)")
  }

  /// VoiceOver: the number of rows after it changed, queued behind what is being read (the typed letter, the row);
  /// with no row the note in its place.
  private func announceCount(_ count: Int) {
    guard search.windowShown else { return }
    Announcer.shared.say(
      SessionSearchRows.countSpoken(machine, count: count),
      eventID: "search-count-\(machine.opening)-\(machine.query.text)-\(count)")
  }
}
#endif

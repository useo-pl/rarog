#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

// The split view of the list and the screen, the right panel beside it on the iPad and the drawers over it, with the
// values that place and move the panel and the notice over the list alone. Owner: app shell.

/// The list stands beside the screen on the iPad; at a compact width the same split view collapses with the screen on
/// top.
/// Cmd+B zwija listę tylko przy otwartym szczególe. Przycisk zwijania stoi w lewym górnym rogu
/// nagłówka sesji (`HeaderListToggle`) przy liście rozwiniętej i zwiniętej, więc zwinięcie nie jest
/// pułapką po odłączeniu klawiatury; systemowy uchwyt z paska listy zdjęty, żeby nie było dwóch przycisków.
/// Beside a session the list and the iPad panel stand in boxes (`ColumnBox`) on the column ground, with no line
/// between the columns. The panel is a sibling of the split view, on the full height of the window: the split view
/// leaves it its width as trailing padding (`panelReserve`), so the session header, the tabs and the status line end
/// at the middle column. Opening and closing slide the box only, and the padding changes at once, so the session
/// column is laid out once at its new width (`PanelMotion`); a session switch with the panel open, a drag of its edge
/// and a new column width change them at once.
/// Where the window gives the list a drawer (`ListPlacement`: every compact width and an unfolded foldable in
/// portrait), the split view stands at the screen alone and the list is drawn over it (`ListDrawer`): over the open
/// screen from the header's toggle, and on the whole window while no screen is open. The split view's own list column
/// is never shown there: at a regular width the system laid it as an overlay or a squeezed column of its own choosing,
/// and the session header did not fit beside it. At a compact width the split view stays collapsed with the screen on
/// top, its Back hidden and its pop gestures off (`SplitPopGestureGuard`): a turn or a fold across the compact width
/// keeps the same session screen and the same view of an opening terminal, where a root of its own per width would
/// build them again. On a phone the right panel never stands beside the session: every phone draws it as a drawer over
/// the split view from the trailing edge (`InspectorDrawer`), at any width and in both orientations, and leaves the
/// list as it is. A horizontal swipe anywhere on the session brings the list or the panel in and takes the iPad's
/// panel away (`PanelSwipeHost`); on the iPad only the panel's box follows the finger (`PanelColumnSwipe`).
struct MainSplitView: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let memory: ConnectionMemory
  let transcriptLink: TranscriptConnectionMemory
  let drafts: ComposerDrafts
  /// Whether the app is active at the moment of the split view's write, read live (tests pass their own).
  var appIsActive: @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }
  /// The device is a phone: only a phone gets the right panel's drawer (tests pass their own).
  var phone: Bool = UIDevice.current.userInterfaceIdiom == .phone
  @Environment(\.dynamicTypeSize) private var typeSize
  /// The window's size class, not the column's: at `compact` the split view collapses with the screen on top (iPhone,
  /// a narrow iPad window).
  @Environment(\.horizontalSizeClass) private var sizeClass
  /// A compact height (a large phone in landscape) keeps the list a column at a regular width (`ListPlacement`).
  @Environment(\.verticalSizeClass) private var heightClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The width of the whole split view with the panel's place, and of the list column: the detail column's room
  /// for the panel is their difference, which does not depend on whether the panel stands.
  @State private var windowWidth: CGFloat = 0
  @State private var listWidth: CGFloat = 0
  /// The panel as drawn: its session and the trailing padding of the split view. It follows `PanelPlacement.target`
  /// one update later, so that only the box's coming and going carries an animation.
  @State private var panel = PanelPlacement()
  /// The iPad panel's box under the window's swipe, before the lift (`PanelColumnSwipe`).
  @State private var pull: PanelPull?
  /// The drawers that follow the window's swipe.
  @State private var swipeFollowers = PanelSwipeFollowers()

  var body: some View {
    let state = store.state
    ZStack(alignment: .trailing) {
      split
        // The list drawn over the split view where it is a drawer; the sheet below stands over both.
        .overlay {
          if navigation.listPlacement == .drawer {
            ListDrawer(navigation: navigation, width: drawerWidth, followers: swipeFollowers) { listColumn }
          }
        }
        // The phone's right panel as a drawer over the session; the sheet below stands over it.
        .overlay {
          if phone {
            InspectorDrawer(
              store: store, navigation: navigation, active: navigation.inspectorPresentation(phone: phone) == .drawer,
              width: CGFloat(InspectorDrawerMotion.frameWidth(window: Double(windowWidth))), followers: swipeFollowers
            ) { [transcriptLink] id in inspectorGitStale(store.state, id, transcriptLink: transcriptLink) }
          }
        }
        // Jedyny arkusz apki: okna (terminal Cmd+F/Cmd+G, historia, diff) i formularze („Nowa sesja",
        // „Ostatnie sesje") — jeden naraz, nad dowolnym ekranem.
        .modifier(SheetHost(store: store, navigation: navigation))
        .padding(.trailing, panel.reserve)
      if let id = panel.sessionId ?? pull?.shownSession {
        panelBox(id, state: state)
          .offset(x: pull?.offset ?? 0)
          .transition(PanelMotion.transition(reduceMotion: reduceMotion))
          // Over the split view also while it leaves: a leaving view without its own order went under the session
          // column, which had already widened under it, and the box vanished at the start of the close.
          .zIndex(1)
      }
    }
    .background { Color(uiColor: Palette.background).ignoresSafeArea() }
    // A horizontal swipe anywhere on the screen brings in the list or the panel and takes the iPad's panel away
    // (`PanelSwipeHost`); the split view's edge gesture is off where it would race it (`splitProbe`).
    .background {
      PanelSwipeHost(
        store: store, navigation: navigation, followers: swipeFollowers, listWidth: listWidth,
        panelReserve: panel.reserve, phone: phone)
    }
    // The iPad panel's box under that swipe.
    .background {
      if !phone {
        PanelColumnSwipe(
          store: store, navigation: navigation, followers: swipeFollowers, window: windowWidth, panel: $panel,
          pull: $pull)
      }
    }
    // The window layout line in `client.log` at every layout change (`LayoutTraceProbe`).
    .background {
      LayoutTraceProbe(
        store: store, splitWidth: windowWidth, listHidden: navigation.listHidden, listWidth: listWidth,
        panelReserve: panel.reserve, drawn: drawnList)
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
    .onChange(
      of: InspectorLayout(width: detailWidth, eligible: inspectorEligible), initial: true
    ) { _, layout in
      navigation.inspector.noteLayout(columnWidth: Double(layout.width), eligible: layout.eligible, phone: phone)
    }
    .onChange(of: placement, initial: true) { _, placement in navigation.noteListPlacement(placement) }
    // The route and list visibility changes in `client.log`, with the size classes and the app state at that moment.
    .modifier(NavigationChangeTraceHost(store: store, navigation: navigation))
    .onChange(of: PanelPlacement.target(navigation: navigation, state: state), initial: true) { old, new in
      PanelMotion.move($panel, from: old, to: new, reduceMotion: reduceMotion)
    }
  }

  private var split: some View {
    NavigationSplitView(columnVisibility: columns, preferredCompactColumn: compactColumn) {
      Group {
        if navigation.listPlacement == .drawer {
          // The list is the drawer over the split view; the column stays empty, with the system's button off and the
          // column hidden by its probe, and the edge gesture off from the detail column below.
          // The placeholder carries the list's `.toolbar(removing: .sidebarToggle)`: with the list out of the split
          // view and no such preference left in it, SwiftUI's bar bridge sets the system button back to automatic at
          // a turn from the column to the drawer, after the probe has turned it off, and a second sidebar button
          // stands beside the app's toggle. The modifier stays here, inside the column; never on the column after
          // `.navigationSplitViewColumnWidth` (the layout loop with the keyboard up, comment in `SessionListView`).
          Color(uiColor: Palette.background)
            .toolbar(removing: .sidebarToggle)
            .background { emptyColumnProbe }
            .accessibilityHidden(true)
        } else {
          listColumn
        }
      }
      // 320 pt jak `.pane--list` w PWA (20 rem); przy największym piśmie kolumna szersza, żeby tytuł
      // nie łamał się co słowo.
      .navigationSplitViewColumnWidth(min: 300, ideal: listIdealWidth, max: 520)
      .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
    } detail: {
      NavigationStack {
        // One screen, replaced in place.
        detailView
          // Where the list is a drawer the collapsed split view keeps the screen on top: no Back to the empty list
          // column. A modifier, not a branch, so a change of width does not build the screen again.
          .navigationBarBackButtonHidden(navigation.listPlacement == .drawer)
      }
      .modifier(DetailChrome())
      .background { SplitColumnProbe(listHidden: navigation.listPlacement == .column ? navigation.listHidden : nil) }
      // The drawer's split view keeps its list column hidden, and the system puts its own sidebar button in the
      // detail's bar beside the app's toggle. A launch straight onto a session never loads that column, so the probe
      // that turns the button off and sets the edge gesture stands on the detail, at every placement.
      .background { splitProbe }
      // And the collapsed split view's pop gestures, which would take the screen off to the empty list column.
      .background { SplitPopGestureGuard(active: navigation.listPlacement == .drawer) }
    }
    .navigationSplitViewStyle(.balanced)
  }

  /// The split view's probe on the detail column: the system's button off; the edge gesture on only beside a phone's
  /// list column, since the window's swipe shows and hides the list everywhere else; and the split view's own column
  /// hidden while the list is a drawer. The only probe that holds the edge gesture: SwiftUI updates the probes one
  /// after the other when a phone's list turns between the drawer and the column, and a second holder still at the
  /// old value would write it back against this one's without end.
  private var splitProbe: some View {
    SplitDisplayModeProbe(store: store, presentsWithGesture: phone && navigation.listPlacement == .column) {
      [navigation] in navigation.listPlacement == .drawer
    }
  }

  /// The same probe on the drawer's empty column: the system's button off and that column hidden; the edge gesture
  /// stays the detail's probe's (`nil`).
  private var emptyColumnProbe: some View {
    SplitDisplayModeProbe(store: store, presentsWithGesture: nil) { [navigation] in
      navigation.listPlacement == .drawer
    }
  }

  /// The panel box at the trailing edge, on the full height of the window, with its width handle on the box's
  /// leading edge. The session's identity: another session closes the diff sheet and leaves none of the previous
  /// one's data.
  private func panelBox(_ id: String, state: AppState) -> some View {
    InspectorPanel(store: store, sessionId: id, gitStale: inspectorGitStale(state, id, transcriptLink: transcriptLink))
      // The handle sits outside the panel's accessibility container and outside the box's clip, so the panel's
      // frame stays the box.
      .overlay(alignment: .leading) {
        InspectorResizeHandle(inspector: navigation.inspector)
          .offset(x: -InspectorResizeHandle.hitWidth / 2)
      }
      .padding(.trailing, ControlMetrics.Box.screenInset)
      .modifier(DetailChrome())
      // The panel measures the keyboard itself (`KeyboardProbe`); SwiftUI does not shrink it a second time.
      .ignoresSafeArea(.keyboard)
      .id(id)
  }

  /// The session list with what stands over it: the column beside the screen or the drawer (`ListDrawer`). Beside a
  /// screen it looks like the column (the box, the open session's row highlighted); alone (a drawer with no screen
  /// open) like the phone's list.
  private var listColumn: some View {
    let beside = navigation.listLooksBeside
    return SessionListView(
      store: store, navigation: navigation, memory: memory, transcriptLink: transcriptLink, besideDetail: beside)
      // „Ustawienia” i „Nowa sesja" jedną grupą w pasku listy.
      .modifier(NewSessionListButton(
        store: store, navigation: navigation, ground: beside ? .box : .phoneList,
        boxInset: beside ? ControlMetrics.Box.screenInset : 0, stacked: !beside))
      // A toast with an action (Undo after a note) stands over the drawer's list while it covers the detail column
      // (`ToastPlacement.listDrawer`: open over a screen, or filling the window with no screen open), where the column
      // under it draws none. Beside a screen in a column the screen shows it.
      .modifier(ToastOverlay(
        navigation: navigation, placement: ToastPlacement.resolve(navigation: navigation, state: store.state),
        actionsOnly: true, slot: .listDrawer))
      // The sentence under the bar over the list alone (a drawer with no screen open) and over the open drawer.
      .modifier(ListNoticeOverlay(navigation: navigation))
  }

  /// Where the list stands for this window (`ListPlacement`).
  private var placement: ListPlacement {
    .of(phone: phone, compactWidth: sizeClass == .compact, compactHeight: heightClass == .compact, width: windowWidth)
  }

  private var listIdealWidth: CGFloat { typeSize.isAccessibilitySize ? 460 : 320 }

  /// The open drawer's width: the column's ideal width, a strip of the session left beside it.
  private var drawerWidth: CGFloat {
    ListDrawerMetrics.width(window: windowWidth, ideal: listIdealWidth)
  }

  /// The list as the layout line names it where it is a drawer; `nil` elsewhere (the split view's columns tell).
  private var drawnList: LayoutTrace.List? {
    guard navigation.listPlacement == .drawer else { return nil }
    if navigation.detail == nil { return .full }
    return navigation.drawerOpen ? .drawer(drawerWidth) : .hidden
  }

  /// The detail column's width without the panel: the split view's whole width less the list's column beside it. The
  /// drawer covers the screen without narrowing it.
  private var detailWidth: CGFloat {
    max(0, windowWidth - (navigation.listBeside ? listWidth : 0))
  }

  /// A regular width: the iPad's panel can stand beside the transcript (whether it fits is the detail column's width,
  /// `InspectorModel.fits`); never at a compact width (a narrow Split View window). A phone's panel is a drawer at any
  /// width.
  private var inspectorEligible: Bool {
    sizeClass == .regular
  }

  private var detailView: some View {
    DetailView(store: store, navigation: navigation, drafts: drafts, memory: memory, transcriptLink: transcriptLink)
  }

  private var columns: Binding<NavigationSplitViewVisibility> {
    Binding(
      get: {
        guard navigation.listPlacement == .drawer else { return navigation.listHidden ? .detailOnly : .all }
        // The drawer keeps the split view at the screen alone (`ListDrawer` draws the list). The navigation learns the
        // placement one update after the window: in a turn straight from a compact width to a column's width the split
        // view expands while the navigation still says drawer, and an expansion at the screen alone would write the
        // list as hidden once the column stands, stored as the owner's hide. So the window's own placement counts too,
        // and the split view expands with the column as the owner left it.
        if placement == .drawer { return .detailOnly }
        return navigation.canToggleList && navigation.listCollapsed ? .detailOnly : .all
      },
      set: { visibility in
        // The system's edge gesture (beside a phone's list column) writes the visibility itself, stored like Cmd+B; a
        // collapse and the background snapshot write it too, and those are not the owner's
        // (`Navigation+SplitWrites.swift`).
        navigation.splitWroteVisibility(
          hidesList: visibility == .detailOnly, name: NavigationChangeTraceHost.name(visibility), at: writeMoment)
      }
    )
  }

  /// The column on top of the collapsed split view: always the detail. A compact width puts the list in the drawer,
  /// so with no route the detail stays empty under the drawer's list, which fills the window. A write to the list
  /// column takes nothing (`Navigation+SplitWrites.swift`).
  private var compactColumn: Binding<NavigationSplitViewColumn> {
    Binding(
      get: { .detail },
      set: { column in navigation.splitWroteCompactColumn(toList: column == .sidebar) }
    )
  }

  /// The app's state and the window's width class when a split view's write arrives.
  private var writeMoment: SplitWriteMoment {
    SplitWriteMoment(appActive: appIsActive(), compactWidth: sizeClass == .compact)
  }
}

/// The sentence under the bar (`navigation.notice`) over the list where the list is on top. The detail column draws the
/// card (`HeaderTabsSlot`), but the list alone (a drawer with no screen open) has no detail on top, and the open drawer
/// covers the detail's header, so a refusal from the list's menus (a new session or terminal from a
/// project's header, a close from a row) would go unseen. Only while the list is on top: one card at a time, one reader
/// announcement; the header under the drawer's list (`RarogNavigation.listCoversDetail`) leaves its card out. Beside a
/// screen in a column the sentence stands in the detail.
struct ListNoticeOverlay: ViewModifier {
  let navigation: RarogNavigation
  /// While the session search window stands, the sentence stands inside it (`SessionSearchOverlay`), not here.
  @Environment(SessionSearch.self) private var search: SessionSearch?

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .top) {
        if navigation.listCoversDetail, search?.windowShown != true, let notice = navigation.notice {
          NavigationNoticeCard(notice: notice) { navigation.clearNotice($0) }
        }
      }
  }
}

/// The detail column's width and whether the panel can stand at all: one value for `onChange`.
struct InspectorLayout: Equatable {
  let width: CGFloat
  let eligible: Bool
}

/// The panel beside the session as `MainSplitView` draws it: the session it belongs to and the width it takes from
/// the split view (the box and its screen inset, `RarogInspector.displayedWidth`); no session — no panel, no width.
struct PanelPlacement: Equatable {
  var sessionId: String?
  var reserve: CGFloat = 0

  /// Where the panel should be now: beside the Claude session on screen while the panel stands.
  @MainActor
  static func target(navigation: RarogNavigation, state: AppState) -> PanelPlacement {
    guard navigation.inspectorVisible(state), let id = navigation.inspectorSession(state) else { return PanelPlacement() }
    return PanelPlacement(sessionId: id, reserve: CGFloat(navigation.inspector.displayedWidth))
  }

  /// The panel comes or goes, rather than changing its session or width.
  static func opens(from old: PanelPlacement, to new: PanelPlacement) -> Bool {
    (old.sessionId == nil) != (new.sessionId == nil)
  }
}

/// How the panel moves in and out (`Motion.Move.surface`): the box slides in from the trailing edge or out to it,
/// and the split view's trailing padding takes its new width at once, at the start of the move. The session column
/// is laid out once at its final width and only the box's layers move: a padding animated with the box laid the
/// transcript out again at every frame, re-wrapping its text and dropping frames. Opening, the column narrows and the
/// box slides over the freed ground; closing, the column widens under the box, which slides away from over it.
/// Under Reduce Motion the box cross-fades instead. A session switch with the panel open, a drag of its edge and a
/// new column width are not a move: they change the placement without animation.
enum PanelMotion {
  /// The placement goes through its binding, so each write lands inside its own transaction; an `inout` state would
  /// be written back after `withAnimation` returned, and the panel would jump in one frame.
  @MainActor
  static func move(
    _ panel: Binding<PanelPlacement>, from old: PanelPlacement, to new: PanelPlacement, reduceMotion: Bool
  ) {
    guard new != panel.wrappedValue else { return }
    guard PanelPlacement.opens(from: old, to: new),
      let animation = Motion.animation(for: .surface, reduceMotion: reduceMotion)
    else {
      withTransaction(Transaction(animation: nil)) { panel.wrappedValue = new }
      return
    }
    // The width jumps; only the box's presence moves.
    withTransaction(Transaction(animation: nil)) { panel.wrappedValue.reserve = new.reserve }
    withAnimation(animation) { panel.wrappedValue.sessionId = new.sessionId }
  }

  /// The box enters from beyond the trailing edge by its own width, fading in, and leaves the same way; under Reduce
  /// Motion it only fades. Its own width, because the reserve is already zero when a closing box leaves.
  static func transition(reduceMotion: Bool) -> AnyTransition {
    reduceMotion ? .opacity : .move(edge: .trailing).combined(with: .opacity)
  }
}
#endif

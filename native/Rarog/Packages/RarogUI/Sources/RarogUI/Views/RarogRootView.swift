#if os(iOS)
import RarogContract
import RarogCore
import SwiftUI

/// Korzeń interfejsu: logowanie albo podział lista ↔ szczegół. Apka tylko skleja — wszystkie
/// ekrany mieszkają tutaj (`RarogUI` rysuje, `RarogCore` wie).
public struct RarogRootView: View {
  let store: RarogStore
  /// Nawigacja (prawa kolumna, pamięć zakładek i projektów, zwinięcie listy). Wybrana sesja
  /// przeżywa wylogowanie: po ponownym zalogowaniu apka wraca tam, skąd 401 wyrzucił.
  /// Ekran logowania podmienia korzeń, więc nie zostawia śladu w historii.
  @State private var navigation = RarogNavigation()
  @State private var memory = ConnectionMemory()
  /// The viewed session's stream memory, next to the global one: every column with the global banners reads both
  /// (the gray card also comes from a session stream that does not come online), and the session column reads it for
  /// the stalled transcript banner.
  @State private var transcriptLink = TranscriptConnectionMemory()
  /// Szkice pól wiadomości: tekst i załączniki przeżywają nawigację i zabicie apki; leżą
  /// w przestrzeni bieżącego serwera — inny serwer to nowy korzeń (`interfaceEpoch`) i nowy katalog.
  @State private var drafts: ComposerDrafts
  /// Dymek o innej sesji i komunikaty apki.
  @State private var toasts = ToastCenter()
  /// The session search window: the tabs of every project (directory `SessionSearch/`).
  @State private var search = SessionSearch()
  /// Notatki projektów: jeden dokument na katalog, dłużej niż dymek i formularz; szkice na urządzeniu.
  @State private var notes: ProjectNotes
  /// The voice conversation across sessions: one owner above navigation, so going from the list to a session and back
  /// keeps the conversation; the list button starts it, and the lit circle in the header on screen shows and ends it.
  @State private var voiceSessions: VoiceAgentSessionsConversation
  /// The tile's Resume and the notification taps that resume the asleep conversation, held until the scene is active.
  @State private var resumeTrigger: VoiceAgentResumeTrigger
  @Environment(\.scenePhase) private var scenePhase

  public init(store: RarogStore) {
    self.store = store
    _drafts = State(initialValue: ComposerDrafts.inSpace(store.dataSpaceDirectory))
    _notes = State(initialValue: ProjectNotes.live(store: store, drafts: NoteDrafts.inSpace(store.dataSpaceDirectory)))
    let voiceSessions = VoiceAgentSessionsConversation.live(store: store)
    _voiceSessions = State(initialValue: voiceSessions)
    _resumeTrigger = State(initialValue: .live(owner: voiceSessions))
  }

  public var body: some View {
    Group {
      switch store.state.auth {
      case .unknown:
        LaunchView()
      case let .loggedOut(reason):
        // Parowanie kluczem, ekran odpięcia albo logowanie tokenem (okres podwójny).
        PairingStartView(store: store, reason: reason)
      case .loggedIn:
        MainSplitView(
          store: store, navigation: navigation, memory: memory, transcriptLink: transcriptLink, drafts: drafts)
          // The voice conversation across sessions: in the list header where it is on screen, else in the header of
          // the detail column's screen (the session's, or the Inbox's at the root of the stack) with the waiting
          // prompt and the end sentence above the screen.
          .modifier(VoiceAgentSessionsBarHost(owner: voiceSessions, navigation: navigation))
      }
    }
    // Szerokość CAŁEGO okna dla ramy okien apki (`WindowLayout`): kolumna szczegółu jest węższa od okna,
    // a środowisko płynie tylko w dół — stąd pomiar na korzeniu sceny.
    .measuresAppWindowWidth()
    // The session search window over the whole app window, its keys and the presentation gate.
    .modifier(SessionSearchHost(store: store, navigation: navigation, search: search))
    // The shortcut sheet under Cmd held alone for 1.5 s, over the sheets.
    .modifier(ShortcutSheetHost(store: store, navigation: navigation, search: search))
    // ⇧⌘= of Make Text Bigger, next to the menu's ⌘=.
    .modifier(TextScaleAlternateKeys())
    // Where text styles have one size (a Mac), the model's text size for every view below.
    .textScaleHost()
    .environment(navigation)
    .environment(toasts)
    .environment(search)
    .environment(notes)
    .environment(voiceSessions)
    // The tile's Resume address and the notification taps for the asleep conversation.
    .modifier(VoiceAgentResumeHost(trigger: resumeTrigger, store: store))
    // Sygnały notatek ze strumienia: nowa epoka (powrót z przerwy), zmiany katalogów, flaga serwera.
    .onChange(of: store.state.notesEpoch) { notes.sync(store.state) }
    .onChange(of: store.state.notesRevision) { notes.sync(store.state) }
    .onChange(of: store.state.notesAvailable, initial: true) {
      // Dymek po zakończeniu formularza z jedną akcją: „Cofnij" skasowanie, „Otwórz" niezapisaną notatkę.
      notes.onEvent = { [toasts, notes, navigation] event in
        let text = UICopy.noteEvent(event)
        switch event {
        case let .deleted(cwd):
          toasts.notice(text, action: ToastAction(label: UICopy.noteUndo, identifier: "toast.note.undo")) {
            notes.document(cwd).undoDelete()
          }
        case let .notSaved(cwd):
          toasts.notice(text, action: ToastAction(label: UICopy.noteOpen, identifier: "toast.note.open")) {
            navigation.openNote(cwd: cwd)
          }
        }
      }
      notes.sync(store.state)
    }
    .onChange(of: scenePhase) { previous, phase in
      // Back from the background as `inactive` the streams wait for `active`: the card counts that wait.
      memory.observeScene(
        RarogCore.ScenePhase(phase), from: RarogCore.ScenePhase(previous), stream: store.state.global,
        loggedIn: store.state.auth == .loggedIn, now: Date())
      // In the background the conversation across sessions ends and no start begins.
      voiceSessions.scene(RarogCore.ScenePhase(phase))
      // After the owner: a resume waiting for the active scene finds the owner in it.
      resumeTrigger.scene(RarogCore.ScenePhase(phase))
      switch phase {
      case .background: NoteBackgroundSave.run(notes, store: store)
      case .active: notes.enterForeground()
      default: break
      }
    }
    // Skróty globalne (`RarogCommands`) czytają stan menu z chwili rysowania i wołają nawigację.
    .focusedSceneValue(\.rarogShortcuts, shortcuts)
    .onChange(of: store.state.global, initial: true) { _, status in
      let before = memory
      let now = Date()
      memory.observe(status, now: now)
      if status == .online,
        let line = DiagnosticsTrace.connection(.global, before: before, card: before.connectionCard, now: now)
      {
        store.trace(line, budget: .connectivity)
      }
    }
    // A session change only resets the memory (the status at that moment belongs to the previous stream); the new
    // session's statuses come through the second `onChange`. Two handlers in this order, so the first status of the
    // new session is not lost.
    .onChange(of: store.state.viewedSessionId, initial: true) { _, sessionId in
      transcriptLink.observe(store.state.sessionStream, sessionId: sessionId, now: Date())
    }
    .onChange(of: store.state.sessionStream, initial: true) { _, status in
      let sessionId = store.state.viewedSessionId
      let before = transcriptLink.connection(for: sessionId)
      let now = Date()
      transcriptLink.observe(status, sessionId: sessionId, now: now)
      let card = before.sessionGapCard(globalOnlineSince: memory.onlineSince)
      if status == .online, let sessionId,
        let line = DiagnosticsTrace.connection(.session(sessionId), before: before, card: card, now: now)
      {
        store.trace(line, budget: .connectivity)
      }
    }
    .onChange(of: store.state.auth == .loggedIn) { _, loggedIn in
      // Arkusz należy do zalogowanego interfejsu: po 401 nie wraca sam (formularz wróciłby pusty).
      if !loggedIn { navigation.dropSheet() }
      // Notatki: odpowiedzi z tego zalogowania już nic nie zmienią, szkice zostają na urządzeniu.
      if !loggedIn { notes.loggedOut() }
    }
    .onChange(of: store.state.transcriptTarget(navigation.transcriptSessionId)) { _, target in
      // Rdzeń pamięta oglądaną sesję także przez wylogowanie; strumień wstaje, gdy pozna listę. Cel liczony
      // z danych sesji: wpis Codexa i agent w terminalu Raroga transkryptu nie mają, a `termId` potrafi
      // przyjść albo zniknąć bez zmiany wyboru.
      store.openSession(target)
    }
    .onChange(of: navigation.selectedSessionId.flatMap { store.state.hostTerminal(ofSession: $0) }, initial: true) {
      // Agent w terminalu Raroga: trasa przechodzi na terminal, żeby powłoka przeżyła zniknięcie jego karty.
      navigation.settleHostedRoute(store.state)
    }
    .onChange(of: navigation.listSelection(store.state), initial: true) { _, id in
      // Lustro zaznaczenia listy w rdzeniu: wiersz, z którego się zeszło, zostaje w zwiniętym projekcie
      // drzewa do spokojnej chwili — także trasa terminala z wpisem agenta i powrót do listy na iPhonie.
      store.selectListRow(id)
      // Session search history: every visited session, also an agent that appears in the watched terminal.
      navigation.noteSessionVisit(store.state)
      // Dymek o tej sesji gaśnie, gdy człowiek do niej doszedł dowolną drogą — także do terminala,
      // w którym stoi jej agent.
      toasts.reached(id)
    }
    .onChange(of: store.state.signal) { _, signal in
      // O tym, czy dymek staje, rozstrzyga ekran z chwili sygnału (tylko inna sesja). Sesją na
      // ekranie jest też agent stojący w oglądanym terminalu; goła powłoka dymków nie pokazuje.
      toasts.offer(signal, state: store.state, viewing: navigation.listSelection(store.state))
    }
    .onReceive(NotificationCenter.default.publisher(for: .rarogAppNotice)) { note in
      // Komunikat apki z UIKit.
      if let text = note.object as? String { toasts.notice(text) }
    }
    .onChange(of: store.state.push.notice) { _, notice in
      // „Włącz powiadomienia": sukces dopiero po odebranym pushu próbnym, porażki ze zdaniem.
      if let notice { toasts.notice(UICopy.pushNotice(notice.kind)) }
    }
    .onChange(of: store.state.readyPushTarget, initial: true) { _, target in
      // Tap w powiadomienie albo `rarog://session/<id>`: cel czekał na logowanie i świeżą listę.
      guard let target else { return }
      navigation.openPushTarget(target, state: store.state)
      store.consumePushTarget(target)
    }
    .onChange(of: store.state.settingsRoute, initial: true) { old, new in
      // A push tap (`device-paired`, `version-changed`) opens its Settings page; a pairing link while logged in
      // ("Pair with …?") opens the list, where the card stands. One observer, so the two resolve with one priority
      // (`Model/SettingsPage.swift`). On the first call `old == new`.
      if navigation.followSettingsRoute(new, previous: old == new ? nil : old) != nil {
        store.consumeSettingsScreenRequest()
      }
    }
    .onChange(of: store.state.readyLink, initial: true) { _, link in
      // Liczba albo tło kafla Live Activity: sesję wybiera świeża lista, a bez sesji tego rodzaju — lista.
      guard let link else { return }
      switch link {
      case let .jump(kind):
        if let session = store.state.firstSession(kind) {
          navigation.openPushTarget(PushTarget(sessionId: session.id), state: store.state)
        } else {
          navigation.openList()
        }
      case .list:
        navigation.openList()
      }
      store.consumeLink(link)
    }
    .onChange(of: visitKey, initial: true) {
      navigation.noteVisit(store.state)
    }
    .onChange(of: navigation.inboxStands, initial: true) { _, stands in
      // The core mirrors the Inbox route: texts load and held cards stay only while it stands; leaving it (another
      // screen on the iPad, Back to the list on the iPhone) ends every hold. A session opened from a card keeps it.
      if stands { store.inboxOpened() } else { store.inboxClosed() }
    }
    // The terminal list poll: a project screen, the list on screen or the session search window. Here, at the root,
    // the horizontal size class is the window's.
    .modifier(TerminalListWatch(store: store, navigation: navigation, search: search))
    .task(id: store.state.global == .online) {
      // Ostatnie projekty nie jadą strumieniem: odczyt po każdym połączeniu (z dławikiem rdzenia).
      if store.state.global == .online { await store.refreshRecentProjects() }
    }
    .onReceive(NotificationCenter.default.publisher(for: .rarogCloseTabShortcut)) { note in
      guard let id = note.object as? String else { return }
      closeShortcut(id)
    }
  }

  /// Zakładka i projekt, w którym stoi człowiek — zmienia się z wyborem i z pojawieniem się
  /// katalogu sesji albo terminala na liście (sesja albo terminal założone przed chwilą).
  private var visitKey: String {
    let state = store.state
    guard let tab = navigation.currentTab(state) else { return "" }
    return "\(tab)\u{0}\(navigation.standingProjectCwd(state) ?? "")"
  }

  private var shortcuts: RarogShortcutContext {
    RarogShortcutContext.live(store: store, navigation: navigation, search: search)
  }

  /// Cmd+X from the session screen: the first press arms, the second closes; the same state as the tab's "×". The
  /// arming speaks when it arms (`RarogNavigation.requestClose`); the shortcut says nothing itself.
  private func closeShortcut(_ sessionId: String) {
    // Under a sheet the shortcut stays silent: a "×" armed under the window would close a session out of sight.
    guard navigation.sheet == nil else { return }
    if navigation.requestClose(sessionId, state: store.state, now: Date()) == .confirmed {
      Task { await navigation.close(sessionId, store: store) }
    }
  }
}

extension RarogCore.ScenePhase {
  /// `scenePhase` → wejście rdzenia: tło zamyka strumienie i od razu zgłasza `visible: false`.
  public init(_ phase: SwiftUI.ScenePhase) {
    switch phase {
    case .active: self = .active
    case .background: self = .background
    default: self = .inactive
    }
  }
}

/// Stan menu poleceń i wykonawca skrótów — wartość sceny dla `RarogCommands`.
public struct RarogShortcutContext {
  public let menu: ShortcutMenu
  public let perform: @MainActor (RarogShortcut) -> Void
  /// Cmd+S: the session search opens, or closes when it stands.
  public let search: @MainActor () -> Void
  /// ⌘+, ⌘- and ⌘0: the app's text size.
  public let textScale: TextScale
  /// Which text size commands are enabled, read while the root view draws.
  public let textSize: TextSizeMenu
}

extension FocusedValues {
  @Entry public var rarogShortcuts: RarogShortcutContext?
}

/// The first frame before the queue is read from disk (a fraction of a second): the background only, like the system
/// launch screen (`UILaunchScreen` → the `LaunchBackground` color in the app's asset catalog). No name and no logo:
/// the HIG ("Launching") wants the launch screen to look like the first screen, and any element that disappears
/// afterwards flashes. The logo stands on the pairing screen (onboarding).
struct LaunchView: View {
  var body: some View {
    Color(uiColor: Palette.background)
      .ignoresSafeArea()
  }
}

/// Lista stale obok szczegółu na iPadzie; na iPhonie ten sam widok zwija się do stosu.
/// Cmd+B zwija listę tylko przy otwartym szczególe. Przycisk zwijania stoi w lewym górnym rogu
/// nagłówka sesji (`HeaderListToggle`) przy liście rozwiniętej i zwiniętej, więc zwinięcie nie jest
/// pułapką po odłączeniu klawiatury; systemowy uchwyt z paska listy zdjęty, żeby nie było dwóch przycisków.
/// Beside a session the list and the iPad panel stand in boxes (`ColumnBox`) on the column ground, with no line
/// between the columns. The panel is a sibling of the split view, on the full height of the window: the split view
/// leaves it its width as trailing padding (`panelReserve`), so the session header, the tabs and the status line end
/// at the middle column. Opening and closing slide the box only, and the padding changes at once, so the session
/// column is laid out once at its new width (`PanelMotion`); a session switch with the panel open, a drag of its edge
/// and a new column width change them at once.
/// Where the window gives the list a drawer (`ListPlacement`, an unfolded foldable in portrait), the split view stands
/// at the screen alone and the list is drawn over it (`ListDrawer`): over the open screen from the header's toggle, and
/// on the whole window while no screen is open. The split view's own list column is never shown there: at that width
/// the system laid it as an overlay or a squeezed column of its own choosing, and the session header did not fit
/// beside it. On a phone the right panel never stands beside the session: an unfolded foldable draws it as a drawer
/// over the split view from the trailing edge (`InspectorDrawer`), in both orientations, and leaves the list as it is.
struct MainSplitView: View {
  let store: RarogStore
  let navigation: RarogNavigation
  let memory: ConnectionMemory
  let transcriptLink: TranscriptConnectionMemory
  let drafts: ComposerDrafts
  /// Whether the app is active at the moment of the split view's write, read live (tests pass their own).
  var appIsActive: @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }
  /// The device is a phone: only a phone gets the drawer (tests pass their own).
  var phone: Bool = UIDevice.current.userInterfaceIdiom == .phone
  @Environment(\.dynamicTypeSize) private var typeSize
  /// Rozmiar okna, nie kolumny: w `compact` podział zwija się do stosu (iPhone, wąskie okno iPada).
  @Environment(\.horizontalSizeClass) private var sizeClass
  /// A compact height (a large phone in landscape) keeps a phone's panel as a sheet.
  @Environment(\.verticalSizeClass) private var heightClass
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// The width of the whole split view with the panel's place, and of the list column: the detail column's room
  /// for the panel is their difference, which does not depend on whether the panel stands.
  @State private var windowWidth: CGFloat = 0
  @State private var listWidth: CGFloat = 0
  /// The panel as drawn: its session and the trailing padding of the split view. It follows `PanelPlacement.target`
  /// one update later, so that only the box's coming and going carries an animation.
  @State private var panel = PanelPlacement()

  var body: some View {
    let state = store.state
    ZStack(alignment: .trailing) {
      split
        // The list drawn over the split view where it is a drawer; the sheet below stands over both.
        .overlay {
          if navigation.listPlacement == .drawer {
            ListDrawer(navigation: navigation, width: drawerWidth) { listColumn }
          }
        }
        // The phone's right panel as a drawer over the session; the sheet below stands over it.
        .overlay {
          if phone {
            InspectorDrawer(
              store: store, navigation: navigation, active: navigation.inspectorPresentation(phone: phone) == .drawer
            ) { [transcriptLink] id in inspectorGitStale(store.state, id, transcriptLink: transcriptLink) }
          }
        }
        // Jedyny arkusz apki: okna (terminal Cmd+F/Cmd+G, historia, diff) i formularze („Nowa sesja",
        // „Ostatnie sesje") — jeden naraz, nad dowolnym ekranem.
        .modifier(SheetHost(store: store, navigation: navigation))
        .padding(.trailing, panel.reserve)
      if let id = panel.sessionId {
        panelBox(id, state: state)
          .transition(PanelMotion.transition(reduceMotion: reduceMotion))
          // Over the split view also while it leaves: a leaving view without its own order went under the session
          // column, which had already widened under it, and the box vanished at the start of the close.
          .zIndex(1)
      }
    }
    .background { Color(uiColor: Palette.background).ignoresSafeArea() }
    // The window layout line in `client.log` at every layout change (`LayoutTraceProbe`).
    .background {
      LayoutTraceProbe(
        store: store, splitWidth: windowWidth, listHidden: navigation.listHidden, listWidth: listWidth,
        panelReserve: panel.reserve, drawn: drawnList)
    }
    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { windowWidth = $0 }
    .onChange(
      of: InspectorLayout(width: detailWidth, eligible: inspectorEligible, compactHeight: heightClass == .compact),
      initial: true
    ) { _, layout in
      navigation.inspector.noteLayout(
        columnWidth: Double(layout.width), eligible: layout.eligible, phone: phone,
        compactHeight: layout.compactHeight)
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
          // The list is the drawer over the split view; the column stays empty, with the system's button and edge
          // gesture off (also from the detail column below).
          Color(uiColor: Palette.background)
            .background { SplitDisplayModeProbe(store: store, presentsWithGesture: false) }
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
      NavigationStack(path: inboxPath) {
        // iPhone: while the Inbox stands it is the stack's root and the session opened from a card is pushed above
        // it, so Back uncovers the Inbox, not the list. iPad: one screen, replaced in place.
        Group {
          if sizeClass == .compact, navigation.inboxStands {
            InboxStackRoot(
              store: store, navigation: navigation, memory: memory, transcriptLink: transcriptLink, drafts: drafts)
          } else {
            detailView
          }
        }
        .navigationDestination(for: InboxSessionPush.self) { _ in detailView }
      }
      .modifier(DetailChrome())
      .background { SplitColumnProbe(listHidden: navigation.listPlacement == .column ? navigation.listHidden : nil) }
      // The drawer's split view keeps its list column hidden, and the system puts its own sidebar button in the
      // detail's bar beside the app's toggle. A launch straight onto a session never loads that column, so the probe
      // that turns the button and the edge gesture off stands on the detail too.
      .background {
        if navigation.listPlacement == .drawer { SplitDisplayModeProbe(store: store, presentsWithGesture: false) }
      }
    }
    .navigationSplitViewStyle(.balanced)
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

  /// The session list with what stands over it: a screen of the stack, the column beside the screen or the drawer
  /// (`ListDrawer`). Beside a screen it looks like the column (the box, the open session's row highlighted); alone
  /// (the stack, a drawer with no screen open) like the phone's list.
  private var listColumn: some View {
    let beside = navigation.listLooksBeside
    return SessionListView(
      store: store, navigation: navigation, memory: memory, transcriptLink: transcriptLink, besideDetail: beside)
      // „Ustawienia” i „Nowa sesja" jedną grupą w pasku listy.
      .modifier(NewSessionListButton(
        store: store, navigation: navigation, ground: beside ? .box : .phoneList,
        boxInset: beside ? ControlMetrics.Box.screenInset : 0, stacked: !beside))
      // iPhone: lista to osobny ekran stosu — dymek z akcją („Cofnij" po notatce) staje też nad nią. Na iPadzie
      // lista stoi obok szczegółu, który dymek już pokazuje.
      .modifier(ToastOverlay(navigation: navigation, placement: beside ? .sessionScreen : .overlay, actionsOnly: true))
      // The sentence under the bar over the list alone (the stack, a drawer with no screen open).
      .modifier(ListNoticeOverlay(navigation: navigation, stacked: !beside))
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
  /// `InspectorModel.fits`), and a phone's opens as the drawer rather than the sheet; never at a compact width (an
  /// iPhone in portrait, a narrow Split View window).
  private var inspectorEligible: Bool {
    sizeClass == .regular
  }

  private var detailView: some View {
    DetailView(store: store, navigation: navigation, drafts: drafts, memory: memory, transcriptLink: transcriptLink)
  }

  /// The detail stack above its root: on the iPhone the session opened from an Inbox card; elsewhere always empty.
  /// The stack's pop (Back, the edge swipe) writes an empty path, which puts the Inbox back on the route.
  private var inboxPath: Binding<[InboxSessionPush]> {
    Binding(
      get: { sizeClass == .compact ? navigation.compactInboxPath : [] },
      set: { path in
        guard sizeClass == .compact, path.isEmpty else { return }
        navigation.compactInboxPopped()
      }
    )
  }

  private var columns: Binding<NavigationSplitViewVisibility> {
    Binding(
      // The drawer keeps the split view at the screen alone (`ListDrawer` draws the list).
      get: { navigation.listPlacement == .drawer || navigation.listHidden ? .detailOnly : .all },
      set: { visibility in
        // The system's edge gesture writes the visibility itself, stored like Cmd+B; a collapse to the stack and the
        // background snapshot write it too, and those are not the owner's (`Navigation+SplitWrites.swift`).
        navigation.splitWroteVisibility(
          hidesList: visibility == .detailOnly, name: NavigationChangeTraceHost.name(visibility), at: writeMoment)
      }
    )
  }

  /// The column on top of the stack (iPhone, a narrow window): the detail while a route stands in it
  /// (`compactShowsDetail`). The stack does not follow the list selection, because a terminal and a project without
  /// a session have no row. Back and the edge gesture take the route off; a write at a regular width (the list beside
  /// the detail) or while the app is not active takes nothing (`Navigation+SplitWrites.swift`).
  private var compactColumn: Binding<NavigationSplitViewColumn> {
    Binding(
      get: { navigation.compactShowsDetail ? .detail : .sidebar },
      set: { column in navigation.stackWroteColumn(toList: column == .sidebar, at: writeMoment) }
    )
  }

  /// The app's state and the window's width class when a split view's write arrives.
  private var writeMoment: SplitWriteMoment {
    SplitWriteMoment(appActive: appIsActive(), compactWidth: sizeClass == .compact)
  }
}

/// Zdanie pod paskiem (`navigation.notice`) nad listą w stosie. Kartę rysuje kolumna
/// szczegółu (`HeaderTabsSlot`), ale w stosie (iPhone, wąskie okno iPada) na wierzchu stoi lista bez szczegółu,
/// a odmowa z jej menu (nowa sesja i terminal z nagłówka projektu, zamknięcie z wiersza) szłaby w próżnię. Tylko
/// gdy szczegółu nie ma na wierzchu: jedna karta naraz, jedno ogłoszenie czytnika. W zwykłej szerokości zdanie stoi
/// obok, w szczególe.
struct ListNoticeOverlay: ViewModifier {
  let navigation: RarogNavigation
  /// Podział zwinięty do stosu — rozmiar OKNA z `MainSplitView`. `horizontalSizeClass` w kolumnie listy jest
  /// `compact` także na iPadzie obok szczegółu (wąska kolumna): z nim karta stała dwa razy (zmierzone).
  let stacked: Bool

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .top) {
        if stacked, !navigation.compactShowsDetail, let notice = navigation.notice {
          NavigationNoticeCard(notice: notice) { navigation.clearNotice($0) }
        }
      }
  }
}

/// The look shared by the detail column and the panel beside it. Achromatycznie: przyciski systemowe i arkusze bez
/// błękitu akcentu — wyróżnia je kontrast, nie kolor (`docs/design.md` „Core principle").
struct DetailChrome: ViewModifier {
  func body(content: Content) -> some View {
    content
      .tint(Color(uiColor: Palette.text))
      .toggleStyle(.appSwitch)
  }
}

/// The box the list and the panel stand in beside a session (iPad, Mac): the `box` fill with the `Radius.box` corner,
/// one screen inset (`ControlMetrics.Box.screenInset`) from the top and bottom edges of the window, with a rim
/// (`PaletteTokens.BoxRim`): a light 1 pt ring just inside the edge, brightest at the top, a dark 1 pt line right
/// outside it and a shadow cast down. The content is clipped to the box, so rows scrolled under the bar do not show in
/// the inset; the rim stands outside that clip, the ring over the content (the bar band and the footer included),
/// the line and the shadow behind the box, and none of them takes touches. The list's box is flush with the session
/// column, which draws over the line and the shadow on that side. Reduce Transparency keeps the whole rim.
/// The view sets its own width; the inset on its outer side is the caller's padding. Off (`enabled == false`, the
/// list in the stack) the modifier draws and clips nothing, through the safe area too, and the view keeps its
/// identity.
struct ColumnBox: ViewModifier {
  typealias Rim = PaletteTokens.BoxRim
  var enabled = true
  @Environment(\.colorScheme) private var colorScheme

  func body(content: Content) -> some View {
    content
      .background {
        if enabled { boxed(shape.fill(Color(uiColor: Palette.box))) }
      }
      // Off, the mask also covers the side safe area, so backgrounds that ignore it are not cut at its edge (the
      // trailing strip of a folded foldable).
      .mask { boxed(shape).ignoresSafeArea(edges: enabled ? [] : .horizontal) }
      .overlay {
        if enabled { boxed(ring).allowsHitTesting(false).accessibilityHidden(true) }
      }
      .background {
        if enabled { boxed(outside).allowsHitTesting(false).accessibilityHidden(true) }
      }
  }

  private var dark: Bool { colorScheme == .dark }
  private var inset: CGFloat { enabled ? ControlMetrics.Box.screenInset : 0 }
  private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: enabled ? Radius.box : 0, style: .continuous) }

  /// The box's frame: one screen inset off the window's top and bottom edges.
  private func boxed(_ view: some View) -> some View {
    view.padding(.vertical, inset).ignoresSafeArea(edges: .vertical)
  }

  /// The light ring inside the edge. Its gradient has a stop in points, so it reads the box's height.
  private var ring: some View {
    GeometryReader { proxy in
      let stops = Rim.ringStops(height: proxy.size.height, dark: dark).map {
        Gradient.Stop(color: .white.opacity($0.alpha), location: $0.location)
      }
      shape.strokeBorder(LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom), lineWidth: 1)
    }
  }

  /// Behind the box: the shadow, cast by an opaque copy of the box so the content is never rasterised for it, and
  /// the dark line on a shape 1 pt larger on every side, its corner 1 pt rounder, like a CSS spread.
  private var outside: some View {
    let black = { (alpha: PaletteTokens.Alpha) in Color.black.opacity(dark ? alpha.dark : alpha.light) }
    return ZStack {
      shape
        .fill(Color(uiColor: Palette.box))
        .shadow(color: black(Rim.shadowAlpha), radius: Rim.shadowBlur / 2, y: Rim.shadowOffsetY)
      RoundedRectangle(cornerRadius: Radius.box + 1, style: .continuous)
        .strokeBorder(black(Rim.lineAlpha), lineWidth: 1)
        .padding(-1)
    }
  }
}

/// The detail column's width, whether the panel can stand at all, and the window's height class: one value for
/// `onChange`.
struct InspectorLayout: Equatable {
  let width: CGFloat
  let eligible: Bool
  let compactHeight: Bool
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

/// The panel's changes in the directory are the last known state: the session stream lost contact, the session is
/// stale or the list comes from memory.
@MainActor
func inspectorGitStale(_ state: AppState, _ id: String, transcriptLink: TranscriptConnectionMemory) -> Bool {
  transcriptLink.connection(for: id).showsServerUnreachable || state.sessions[id]?.stale == true || state.listStale
}
#endif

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
          // the detail column's screen (`SessionHeader`, also on the Inbox) with the waiting prompt and the end
          // sentence above the screen.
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
      // The visit shared by every device: only a new opening goes to the server.
      if let visit = navigation.takeServerVisit(store.state) { store.reportSessionVisit(visit) }
      // Dymek o tej sesji gaśnie, gdy człowiek do niej doszedł dowolną drogą — także do terminala,
      // w którym stoi jej agent.
      toasts.reached(id)
    }
    .onChange(of: navigation.currentTerminalId, initial: true) {
      // A terminal opened: the list selection above stays `nil` between two bare shells, so it has its own trigger.
      if let visit = navigation.takeTerminalVisit() { store.reportTerminalVisit(visit) }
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

/// The look shared by the detail column and the panel beside it. Achromatycznie: przyciski systemowe i arkusze bez
/// błękitu akcentu — wyróżnia je kontrast, nie kolor (`docs/design.md` „Core principle").
struct DetailChrome: ViewModifier {
  func body(content: Content) -> some View {
    content
      .tint(Color(uiColor: Palette.text))
      .toggleStyle(.appSwitch)
  }
}

/// The box the list and the right panel stand in: the `fill` of its place (the list's `box`, the panel's
/// `inspectorFill`) with the `Radius.box` corner,
/// one screen inset (`ControlMetrics.Box.screenInset`) from the top and bottom edges of the window, with a rim
/// (`PaletteTokens.BoxRim`): a light 1 pt ring just inside the edge, brightest at the top, a dark 1 pt line right
/// outside it and a shadow cast down. The content is clipped to the box, so rows scrolled under the bar do not show in
/// the inset; the rim stands outside that clip, the ring over the content (the bar band and the footer included),
/// the line and the shadow behind the box, and none of them takes touches. The list's box is flush with the session
/// column, which draws over the line and the shadow on that side. Reduce Transparency keeps the whole rim.
/// The view sets its own width; the inset on its outer side is the caller's padding. Off (`enabled == false`, the
/// list alone) the modifier draws and clips nothing, through the safe area too, and the view keeps its
/// identity.
struct ColumnBox: ViewModifier {
  typealias Rim = PaletteTokens.BoxRim
  var enabled = true
  var fill = Palette.box
  var rim = Rim.list
  @Environment(\.colorScheme) private var colorScheme

  func body(content: Content) -> some View {
    content
      .background {
        if enabled { boxed(shape.fill(Color(uiColor: fill))) }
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
      let stops = rim.ringStops(height: proxy.size.height, dark: dark).map {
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
        .fill(Color(uiColor: fill))
        .shadow(color: black(rim.shadowAlpha), radius: Rim.shadowBlur / 2, y: Rim.shadowOffsetY)
      RoundedRectangle(cornerRadius: Radius.box + 1, style: .continuous)
        .strokeBorder(black(rim.lineAlpha), lineWidth: 1)
        .padding(-1)
    }
  }
}

/// The panel's changes in the directory are the last known state: the session stream lost contact, the session is
/// stale or the list comes from memory.
@MainActor
func inspectorGitStale(_ state: AppState, _ id: String, transcriptLink: TranscriptConnectionMemory) -> Bool {
  transcriptLink.connection(for: id).showsServerUnreachable || state.sessions[id]?.stale == true || state.listStale
}
#endif

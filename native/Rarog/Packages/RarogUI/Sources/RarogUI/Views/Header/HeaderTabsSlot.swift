#if os(iOS)
import Combine
import GameController
import RarogContract
import RarogCore
import SwiftUI
import UIKit

/// The project's tabs in the header (terminals too) and the card under the bar. The "×" of the current tab stands in
/// it (`TabCloseButton`): a session's runs the session's close, a terminal's (also an agent inside a Rarog terminal
/// and New Terminal while it opens) the terminal screen's (`TerminalChrome`). While a close is armed the card under
/// the bar says what the next press does (`CloseArmCard`). Owner: projects and tabs.
///
/// The bar stands also with one session and on the screen of a project without a session ("+" only); a session the
/// list does not know has no bar. Typing in the message field does NOT collapse the bar.
///
/// The arming of the session's "×" (and of Cmd+X) goes after 5 s, when the message field takes or gives up focus, and
/// when the scene stops being active (background, the app switcher, Control Center). The terminal screen keeps its own
/// arming and 5 s and reports them through `terminal`.
struct HeaderTabsSlot: ViewModifier {
  let store: RarogStore
  let selection: String?
  /// The terminal screen on the route: the state of its "×" and its close.
  let terminal: TerminalChrome
  @Environment(RarogNavigation.self) private var navigation
  /// Notatki projektów; bez rejestru (testy widoków) pasek stoi bez notatki.
  @Environment(ProjectNotes.self) private var notes: ProjectNotes?
  /// The session search: a tap on the siblings chip opens its window with the project's tabs, a tap on the current
  /// tab the window over every project.
  @Environment(SessionSearch.self) private var search: SessionSearch?
  @Environment(\.scenePhase) private var scenePhase
  /// A compact width puts the bar's first tab on the bar's margin.
  @Environment(\.horizontalSizeClass) private var sizeClass
  /// Klawiatura sprzętowa: dymek notatki pokazuje przy niej „⌘J”.
  @State private var hardwareKeyboard = TerminalKeyboard.isConnected()
  /// The tab bar's frame in window coordinates, the anchor of the project's window.
  @State private var barFrame: CGRect?

  func body(content: Content) -> some View {
    let state = store.state
    let cwd = navigation.currentProjectCwd(state)
    // Linia statusu stoi pod paskiem (`HeaderStatusSlot`, ta sama sesja): wtedy kreska należy do niej.
    let statusLine = selection.flatMap { state.sessions[$0] }.map {
      StatusLine.isShown(
        $0, fresh: state.transcripts[$0.id]?.git, backgroundInPanel: navigation.inspectorVisible(state),
        restarting: state.restartInProgress($0.id))
    } ?? false
    // Nad terminalem kreski nie ma: pasek przechodzi w powierzchnię jak w linię statusu sesji (kreska tuż pod
    // zakładkami „podkreślałaby" pasek tylko na ekranie terminala).
    let terminalBelow = navigation.terminalRoute(state) != nil
    let terminalClose = terminal.closeState
    content
      // The card under the bar: the error notice if one stands, else the arming card of the session or the terminal
      // (`closeArmCard` is nil while a notice stands). It is laid out in the room the bar leaves, so it never covers
      // the current tab's "×": a notice there would take, with its tap-to-dismiss, the taps meant for the "×". Under
      // the drawer's list (open over a screen, or filling the window with no screen open) the notice stands over the
      // list (`ListNoticeOverlay`) and not here; while the search window stands, inside the window, which covers
      // the place under the bar.
      .overlay(alignment: .top) {
        if let notice = navigation.notice {
          if !navigation.listCoversDetail, search?.windowShown != true {
            NavigationNoticeCard(notice: notice) { navigation.clearNotice($0) }
          }
        } else if let card = navigation.closeArmCard(state, terminal: terminalClose) {
          CloseArmCard(card: card)
        }
      }
      .safeAreaInset(edge: .top, spacing: 0) {
        if let cwd {
          // The same models Cmd+1…9 counts (`RarogNavigation.stripTabs`), with the session kept beside a terminal.
          let tabs = navigation.stripTabs(state)
          ProjectTabBar(
            tabs: tabs,
            addBlocked: state.launchBlocked ? UICopy.launchBlocked(state.launchBlockedDetail) : nil,
            addBusy: navigation.creating,
            terminalAvailable: state.terminalFeature == .on,
            divider: !statusLine && !terminalBelow,
            note: notes.flatMap { NoteTabModel.make(cwd: cwd, state: state, notes: $0) },
            hardwareKeyboard: hardwareKeyboard,
            // Wejście „dyktuj” zakładki notatki zawsze: trasę (ekran, systemowe, Soniox) bierze notatka.
            voice: true,
            close: navigation.tabClose(state, terminal: terminalClose),
            closePress: { pressClose($0) },
            closeBlur: { navigation.disarmClose() },
            windowOpen: windowOpen(cwd),
            select: { select($0, cwd: cwd) },
            openWindow: { openProjectWindow(cwd) },
            addSession: { Task { await navigation.createSession(in: cwd, store: store) } },
            addTerminal: { navigation.openTerminal(.next, in: cwd, state: store.state) }
          )
          // The bar's place in the window: the project's window stands under it, and follows it when the bar moves
          // while the window stands (the iPad window narrows and the list column hides).
          .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bar in
            barFrame = bar
            search?.anchorMoved(windowAnchor(bar))
          }
        }
      }
      // The arming's clock: whichever way armed it (the tab's "×", Cmd+X, the state card), the arming goes after 5 s.
      // A cancelled wait (the screen went away, a new arming) takes nothing down.
      .task(id: navigation.closeArm) {
        guard let arm = navigation.closeArm else { return }
        guard (try? await Task.sleep(for: .seconds(max(0, arm.until.timeIntervalSinceNow)))) != nil else { return }
        navigation.disarm(arm)
      }
      .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidBeginEditingNotification)) { note in
        if note.object is ComposerTextView { navigation.disarmClose() }
      }
      .onReceive(NotificationCenter.default.publisher(for: UITextView.textDidEndEditingNotification)) { note in
        if note.object is ComposerTextView { navigation.disarmClose() }
      }
      .onChange(of: scenePhase) { _, phase in
        if phase != .active { navigation.disarmClose() }
        // Klawiatura podłączona albo odłączona, gdy apka stała w tle.
        if phase == .active { hardwareKeyboard = TerminalKeyboard.isConnected() }
      }
      .onReceive(Self.keyboardChanges) { _ in hardwareKeyboard = TerminalKeyboard.isConnected() }
      // Wejście w projekt: jeden odczyt notatki na katalog na epokę, gdy bitu nie ma (projekt spoza `notesCwds`).
      .task(id: navigation.currentProjectCwd(store.state)) {
        guard let cwd = navigation.currentProjectCwd(store.state) else { return }
        notes?.probe(cwd, state: store.state)
      }
  }

  /// Podłączenie i odłączenie klawiatury sprzętowej. Zgłoszenia `GCKeyboard` bywają spoza głównego wątku
  /// (jak w `TerminalScreenViewController.keyboardsChanged`), stąd przesiadka na główną kolejkę.
  /// Also the tree's tab digits (`SessionListView`).
  static var keyboardChanges: some Publisher<Notification, Never> {
    NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)
      .merge(with: NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect))
      .receive(on: DispatchQueue.main)
  }

  /// A press of the current tab's "×": the first arms, the second within 5 s closes. A session goes where the screen
  /// went before (`RarogNavigation.close`); a terminal route runs the terminal screen's close, the same as Cmd+X there
  /// (`TerminalChrome.tapClose`). The arming speaks when it arms; the press says nothing itself.
  private func pressClose(_ close: TabCloseModel) {
    guard let sessionId = close.sessionId else { return terminal.tapClose() }
    if navigation.requestClose(sessionId, state: store.state, now: Date()) == .confirmed {
      Task { await navigation.close(sessionId, store: store) }
    }
  }

  /// The window of the project's tabs (the session search scoped to the project), opened by a tap on the siblings
  /// chip: the one place that opens it from the bar. Scoped to the bar's project `cwd`, also with no current tab (a
  /// terminal being opened), and standing under the bar: its leading edge on the first tab's plate.
  private func openProjectWindow(_ cwd: String) {
    if let search {
      SessionSearchHost.openScoped(
        search: search, store: store, navigation: navigation, scope: cwd, anchor: barFrame.map(windowAnchor))
    }
  }

  /// The rectangle the project's window stands under: the bar `bar` (window coordinates) within its side insets.
  private func windowAnchor(_ bar: CGRect) -> CGRect {
    let inset = HeaderMetrics.tabBarSideInset(compact: sizeClass == .compact, columnWidth: bar.width)
    return CGRect(x: bar.minX + inset, y: bar.minY, width: bar.width - 2 * inset, height: bar.height)
  }

  /// The window of the project `cwd` stands: the siblings chip shows it is open.
  private func windowOpen(_ cwd: String) -> Bool {
    guard let machine = search?.machine, machine.isOpen, let scope = machine.scope else { return false }
    return ProjectPath.normalized(scope) == ProjectPath.normalized(cwd)
  }

  /// Tap w zakładkę (`ProjectTabModel.tap`): sesja i terminal nawigują, zaproszenie zakłada slot 1 (wygaszone mówi
  /// dlaczego). A tap on the current tab opens the session search over every project, centred like the magnifier's,
  /// recently visited sessions first; the field takes the focus only with a hardware keyboard, so the tap brings up
  /// no on-screen keyboard.
  private func select(_ tab: ProjectTabModel, cwd: String) {
    switch tab.tap {
    case .search:
      guard let search else { return }
      let keyboard = TerminalKeyboard.isConnected()
      SessionSearchHost.openGlobal(
        search: search, store: store, navigation: navigation, keyboard: keyboard, focus: keyboard ? .field : .window)
    case let .open(target):
      navigation.openTab(target, state: store.state)
    case .invite:
      navigation.openTerminal(.first, in: cwd, state: store.state)
    case .none:
      break
    }
  }
}
#endif

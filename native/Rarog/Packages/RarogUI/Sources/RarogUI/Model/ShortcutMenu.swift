import Foundation
import RarogContract
import RarogCore

// Keyboard shortcuts as data: what the command menu (the iPadOS menu bar) shows and
// what a press does. The menu view (`RarogCommands`) only draws it; the shortcut sheet under a held Cmd lists
// its rows from `ShortcutSheetContent`. Owner: shortcuts.

public enum RarogShortcut: Sendable, Equatable {
  /// Cmd+1 (the project's open session), Cmd+2…8 (a terminal) and Cmd+9 (the last terminal): the tab the digit
  /// pointed at when the menu was drawn, not a number counted anew at the press.
  case tab(ProjectTabRef)
  case previousProject
  case newSession
  /// Cmd+Shift+N: kolejny terminal projektu.
  case newTerminal
  /// Cmd+F (`popup`, goła powłoka) i Cmd+G (`lazygit`): okno nad ekranem.
  case popup(TerminalRole)
  case toggleList
  /// Cmd+I: prawy panel sesji na iPadzie.
  case toggleInspector
  /// Cmd+J: notatka projektu — otwiera formularz, nad formularzem notatki zamyka go z zapisem.
  case note
  /// Shift+Cmd+U: przeczytane ↔ nieprzeczytane wyniku sesji zaznaczonej na liście, jak w Mailu.
  case toggleRead
  /// Option+Cmd+1…4: the filter segment over the session list, in the order the segments stand
  /// (`ListFilter.allCases`); the same path as a tap on the segment.
  case listFilter(ListFilter)
  /// Option+Cmd+0: the session list's Active only mode on or off; the same path as the header's menu.
  case listHidesIdle
}

/// Cmd+X na ekranie sesji. Zaznaczenie w polu wiadomości z fokusem zostaje
/// systemowym „Wytnij" i niczego nie uzbraja; bez niego skrót zamyka zakładkę dwoma
/// naciśnięciami, o ile sesja ma „×". Wykonuje `SessionViewController+KeysTabs`.
public enum CloseTabKey: Sendable, Equatable {
  case cut
  case close
  /// Ani zaznaczenia, ani „×" (Codex, nieznany silnik, nieobsługiwana): skrót wyłączony.
  case unavailable

  /// `covered`: a drawer covers the screen. Then the shortcut neither cuts nor closes: the field may still hold the
  /// caret and its selection until the drawer takes the keys, and the draft and the tab are out of sight.
  public init(covered: Bool, composerFocused: Bool, selectionLength: Int, canClose: Bool) {
    if covered {
      self = .unavailable
    } else if composerFocused, selectionLength > 0 {
      self = .cut
    } else {
      self = canClose ? .close : .unavailable
    }
  }
}

/// Stan menu poleceń z chwili rysowania: numer wskazuje to, co widać na pasku, a polecenie niesie
/// identyfikator tej zakładki.
public struct ShortcutMenu: Sendable, Equatable {
  public struct Tab: Sendable, Equatable {
    public let number: Int
    public let label: String
    public let target: ProjectTabRef
  }

  /// Tabs 1…8: the open session, then the terminals (``Numbering``); empty without a bar or under a sheet, and the
  /// shortcut is silent.
  public var tabs: [Tab] = []
  /// Cmd+9: the last terminal; `nil` when the project has none or no bar stands.
  public var lastTab: ProjectTabRef?
  /// Nazwa projektu celu Cmd+L; `nil` = skrót milczy.
  public var previousProject: String?
  /// Cmd+N: bieżący projekt jest znany (blokadę zakładania ogłasza samo naciśnięcie).
  public var canNewSession = false
  /// Cmd+Shift+N: projekt jest znany, a serwer zna terminal (odmowę mówi naciśnięcie).
  public var canTerminal = false
  /// Cmd+F, Cmd+G: jak ``canTerminal``, ale działają też nad innym oknem (zamykają swoje, zastępują cudze);
  /// milczą tylko przy otwartym formularzu.
  public var canPopup = false
  public var canToggleList = false
  public var listHidden = false
  /// Cmd+I: a Claude session on screen, on a phone at any width or on the iPad at a regular width (a column too narrow
  /// says so in a sentence at the press).
  public var canToggleInspector = false
  /// The panel is shown, so Cmd+I hides it: the drawer open on a phone, the panel standing beside the transcript on
  /// the iPad (the header button's selected state).
  public var inspectorVisible = false
  /// Cmd+J: serwer ma notatki, a na ekranie stoi projekt albo otwarty formularz notatki; nad innym formularzem milczy.
  public var canNote = false
  /// Option+Cmd+1…4 and Option+Cmd+0: the session list is on screen and its segments take taps
  /// (``RarogNavigation/listFilterKeysWork(_:)``).
  public var canListFilter = false

  public init() {}

  /// The Cmd digits of the project's tabs (`RarogNavigation.stripTabs`): Cmd+1 the project's open session
  /// (`session`), Cmd+2…8 the terminals in the bar's order, Cmd+9 the last terminal. The project's other sessions get
  /// no digit: the session search reaches them. `tabs` holds 1…8, `last` the target of Cmd+9 (also when that terminal
  /// already has a digit of its own).
  public struct Numbering: Sendable, Equatable {
    public var tabs: [Tab] = []
    public var last: ProjectTabRef?

    public init(_ strip: [ProjectTabModel], session: ProjectTabRef?) {
      if let session, let tab = strip.first(where: { $0.kind == .session && $0.target == session }) {
        tabs.append(Tab(number: 1, label: tab.label, target: session))
      }
      let terminals = strip.compactMap { tab -> (String, ProjectTabRef)? in
        guard case .terminal = tab.kind, let target = tab.target else { return nil }
        return (tab.label, target)
      }
      tabs += terminals.prefix(7).enumerated().map { index, tab in
        Tab(number: index + 2, label: tab.0, target: tab.1)
      }
      last = terminals.last?.1
    }

    /// The digit of each numbered tab, keyed by tab: the keys in the rows of the project's window (the bar shows only
    /// the current tab). The last terminal past the seventh carries 9. Empty without a hardware keyboard: a digit
    /// without the Cmd key says nothing.
    public func digits(hardwareKeyboard: Bool) -> [ProjectTabRef: Int] {
      guard hardwareKeyboard else { return [:] }
      var digits = Dictionary(uniqueKeysWithValues: tabs.map { ($0.target, $0.number) })
      if let last, digits[last] == nil { digits[last] = 9 }
      return digits
    }
  }
}

extension RarogNavigation {
  /// Cmd+1…9 of the current project over the same list as the bar (`stripTabs`), so a digit points at what is seen,
  /// also a fresh terminal the list does not know yet. Independent of a presented sheet: the session search window
  /// shows the keys while the menu's digits are silent under it.
  func tabNumbering(_ state: AppState) -> ShortcutMenu.Numbering {
    let strip = stripTabs(state)
    return ShortcutMenu.Numbering(strip, session: openSessionTab(strip, state: state))
  }

  /// The project's open session, the target of Cmd+1: the session on screen, else the one the bar keeps beside a
  /// terminal (the last session this device stood on in the project), else the project's last active session among
  /// those with a tab of their own: an agent inside a terminal has none, its terminal carries a digit already.
  private func openSessionTab(_ strip: [ProjectTabModel], state: AppState) -> ProjectTabRef? {
    let sessions = strip.filter { $0.kind == .session }
    if let open = sessions.first(where: { $0.current || $0.kept }) { return open.target }
    guard let cwd = currentProjectCwd(state), let last = AppState.lastActive(state.projectTabs(cwd)) else { return nil }
    return sessions.contains(where: { $0.target == .session(last.id) }) ? .session(last.id) : nil
  }

  public func shortcutMenu(_ state: AppState) -> ShortcutMenu {
    var menu = ShortcutMenu()
    // Pod arkuszem (oknem albo formularzem) milczą wszystkie skróty, które zmieniają ekran pod nim:
    // przeskok pod oknem zostawiłby je nad innym ekranem, a pod formularzem zmieniał to, czego nie
    // widać. Działa tylko skrót okna — i tylko nad innym oknem, nie nad formularzem.
    let free = sheet == nil
    if currentProjectCwd(state) != nil {
      if free {
        let numbering = tabNumbering(state)
        menu.tabs = numbering.tabs
        menu.lastTab = numbering.last
      }
      menu.canNewSession = free
      menu.canTerminal = free && canTogglePopup(state)
    }
    // Also with no project on screen: a window opened from the tree's terminal glyph closes and switches by key.
    menu.canPopup = sheet?.isForm != true && canTogglePopup(state)
    // Nazwa projektu to basename katalogu (tak samo nazywa go wiersz sekcji PROJEKTY); bez
    // przeliczania całej sekcji przy każdej ramce stanu.
    menu.previousProject = free ? previousProjectCwd(state).map(ProjectPath.name) : nil
    menu.canToggleList = free && canToggleList
    menu.listHidden = listHidden
    menu.canToggleInspector = free && inspectorToggleAvailable(state)
    menu.inspectorVisible = inspectorButtonSelected(state, phone: inspector.phone)
    menu.canListFilter = free && listFilterKeysWork(state)
    menu.canNote = state.notesAvailable
      && (noteSheet != nil || (sheet?.isForm != true && (noteBubble ?? currentActionCwd(state)) != nil))
    return menu
  }

  /// The window in which a second call of the same menu shortcut counts as the same press. On the iPad one press can
  /// arrive twice in the same millisecond: the press changes the menu (Cmd+L the title with its target, Cmd+F and
  /// Cmd+G open a window that empties the tab digits), and the redrawn menu fires the command again. A toggle then
  /// undoes itself: the terminal window opens and closes at once. Separate human presses of one shortcut are ≥ 1 s
  /// apart.
  static let shortcutRepeatWindow: TimeInterval = 0.3

  /// Whether `shortcut` at `now` is a new press rather than a second call of the same one; `true` records it. Another
  /// shortcut is always a press of its own. Read ↔ unread is never held back and records nothing: it acts on the list
  /// selection of the moment, which ↓ can move to another session within the window, and a second call of one press
  /// reads the same `seen` (the server's frame has not come yet), so it repeats the same request, which the server
  /// takes idempotently.
  func acceptsPress(_ shortcut: RarogShortcut, at now: Date) -> Bool {
    if shortcut == .toggleRead { return true }
    if let last = lastShortcutPress, last.shortcut == shortcut, now >= last.at,
      now.timeIntervalSince(last.at) < Self.shortcutRepeatWindow
    {
      return false
    }
    lastShortcutPress = (shortcut, now)
    return true
  }

  /// Czy skrót wolno wykonać przy bieżącym arkuszu: pod arkuszem działa tylko skrót okna, a o tym, czy
  /// zamknie, zastąpi albo zamilknie (formularz), rozstrzyga ``togglePopup(_:state:)``. Reszta milczy jak
  /// wygaszona pozycja menu — menu rysuje się rzadziej, niż zmienia się stan.
  func accepts(_ shortcut: RarogShortcut) -> Bool {
    guard sheet != nil else { return true }
    switch shortcut {
    // Notatka: nad formularzem notatki zamyka TĘ prezentację, nad oknem staje zamiast niego (`perform`).
    case .popup, .note: return true
    // Przeczytane ↔ nieprzeczytane zmieniałoby wiersz listy, którego pod arkuszem nie widać.
    // The filter would change rows of a list that is not seen under the sheet.
    case .tab, .previousProject, .newSession, .newTerminal, .toggleList, .toggleInspector, .toggleRead, .listFilter,
      .listHidesIdle:
      return false
    }
  }

  /// Naciśnięty skrót. Nowa sesja jedzie w tle (wynik mówi zdanie pod paskiem).
  public func perform(_ shortcut: RarogShortcut, store: RarogStore, now: Date = Date()) {
    guard accepts(shortcut) else { return }
    let previous = lastShortcutPress?.at
    guard acceptsPress(shortcut, at: now) else {
      let gap = previous.map { Int(now.timeIntervalSince($0) * 1000) } ?? 0
      store.trace(DiagnosticsTrace.shortcutRepeat(shortcut, afterMs: gap))
      return
    }
    let state = store.state
    switch shortcut {
    case let .tab(tab):
      openTab(tab, state: state)
    case .previousProject:
      store.trace(DiagnosticsTrace.previousProject(target: previousProjectCwd(state)))
      openPreviousProject(state)
    case .newSession:
      guard let cwd = currentProjectCwd(state) else { return }
      Task { await createSession(in: cwd, store: store) }
    case .newTerminal:
      guard let cwd = currentProjectCwd(state) else { return }
      openTerminal(.next, in: cwd, state: state)
    case let .popup(role):
      togglePopup(role, state: state)
    case .toggleList:
      toggleList()
    case .toggleInspector:
      // Za wąska kolumna: dymek mówi, jak zrobić miejsce, a preferencja stoi.
      if toggleInspector(state) == .noRoom {
        NotificationCenter.default.post(name: .rarogAppNotice, object: UICopy.inspectorNoRoom)
      }
    case .note:
      toggleNote(state)
    case .toggleRead:
      // Kierunek z wyniku w chwili naciśnięcia; bez stojącego wyniku skrót milczy.
      guard let sessionId = listSelection(state), let toggle = state.readToggle(sessionId) else { return }
      store.setResultRead(sessionId, read: toggle == .markRead)
    case let .listFilter(filter):
      // The menu draws less often than the state changes: the list may have gone since.
      guard listFilterKeysWork(state) else { return }
      selectListFilter(filter, state: state)
    case .listHidesIdle:
      toggleListHidesIdle(state)
    }
  }

  /// Cmd+J: formularz notatki stoi → zamknięcie TEJ prezentacji (zapis robi jej zakończenie, także gdy pod spodem
  /// stoi inny projekt); inny formularz → nic (Cmd+J nie ma prawa skasować wpisanej „Nowej sesji"); dymek notatki →
  /// formularz TEJ notatki (dymek z drzewa bywa o innym projekcie niż ekran); okno albo nic → formularz notatki
  /// projektu z ekranu (on a session screen the session's own directory, ``currentActionCwd(_:)``). Kursor na końcu.
  func toggleNote(_ state: AppState) {
    guard state.notesAvailable else { return }
    if let open = noteSheet {
      closeSheet(id: open.id)
      return
    }
    guard sheet?.isForm != true, let cwd = noteBubble ?? currentActionCwd(state) else { return }
    noteBubble = nil
    openNote(cwd: cwd, start: .edit)
  }
}

import Foundation
import RarogContract
import RarogCore

// Keyboard shortcuts as data: what the command menu (the iPadOS menu bar) shows and
// what a press does. The menu view (`RarogCommands`) only draws it; the shortcut sheet under a held Cmd lists
// its rows from `ShortcutSheetContent`. Owner: shortcuts.

public enum RarogShortcut: Sendable, Equatable {
  /// Cmd+1…8 (pozycja w pasku) i Cmd+9 (ostatnia zakładka): zakładka (sesja albo terminal), którą cyfra
  /// wskazywała w chwili rysowania menu — nie numer liczony od nowa przy naciśnięciu.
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

  public init(composerFocused: Bool, selectionLength: Int, canClose: Bool) {
    if composerFocused, selectionLength > 0 {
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

  /// Zakładki 1…8: najpierw sesje, potem terminale (bez paska albo przy otwartym arkuszu — pusto,
  /// a skrót milczy).
  public var tabs: [Tab] = []
  /// Cmd+9 — ostatnia zakładka; `nil`, gdy paska nie ma.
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
  /// Cmd+I: iPad w zwykłej szerokości i sesja Claude na ekranie (za wąska kolumna mówi zdaniem przy naciśnięciu).
  public var canToggleInspector = false
  public var inspectorVisible = false
  /// Cmd+J: serwer ma notatki, a na ekranie stoi projekt albo otwarty formularz notatki; nad innym formularzem milczy.
  public var canNote = false
  /// Option+Cmd+1…4 and Option+Cmd+0: the session list is on screen and its segments take taps
  /// (``RarogNavigation/listFilterKeysWork(_:)``).
  public var canListFilter = false

  public init() {}

  /// The Cmd digit of each of the project's tabs in the bar's order (`RarogNavigation.stripTabs`): positions 1…8,
  /// and 9 on the last tab when it stands past the eighth, the numbering of `tabs` and `lastTab`. The keys stand in
  /// the rows of the project's window, not on the bar, which shows only the current tab. Empty without a hardware
  /// keyboard: a digit without the Cmd key says nothing.
  public static func tabDigits(_ strip: [ProjectTabRef], hardwareKeyboard: Bool) -> [ProjectTabRef: Int] {
    guard hardwareKeyboard else { return [:] }
    var digits: [ProjectTabRef: Int] = [:]
    for (index, tab) in strip.prefix(8).enumerated() { digits[tab] = index + 1 }
    if let last = strip.last, digits[last] == nil { digits[last] = 9 }
    return digits
  }
}

extension RarogNavigation {
  public func shortcutMenu(_ state: AppState) -> ShortcutMenu {
    var menu = ShortcutMenu()
    // Pod arkuszem (oknem albo formularzem) milczą wszystkie skróty, które zmieniają ekran pod nim:
    // przeskok pod oknem zostawiłby je nad innym ekranem, a pod formularzem zmieniał to, czego nie
    // widać. Działa tylko skrót okna — i tylko nad innym oknem, nie nad formularzem.
    let free = sheet == nil
    if currentProjectCwd(state) != nil {
      // Ta sama lista co pasek (`stripTabs`): numer wskazuje to, co widać, także świeży terminal sprzed listy.
      let tabs = stripTabs(state).compactMap { tab in tab.target.map { (tab.label, $0) } }
      if free {
        menu.tabs = tabs.prefix(8).enumerated().map { index, tab in
          ShortcutMenu.Tab(number: index + 1, label: tab.0, target: tab.1)
        }
        menu.lastTab = tabs.last?.1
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
    menu.canToggleInspector = free && inspector.eligible && inspectorSession(state) != nil
    menu.inspectorVisible = inspectorVisible(state)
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

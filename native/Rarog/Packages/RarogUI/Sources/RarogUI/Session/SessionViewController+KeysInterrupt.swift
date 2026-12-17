#if os(iOS)
import RarogCore
import UIKit

// Esc z klawiatury sprzętowej przerywa turę — mapa mięśniowa z Claude Code w terminalu.
// Esc ma kilku właścicieli i rozstrzyga ich `EscapeInterruptRule`: karta z fokusem (Esc =
// „Odrzuć", `+KeysCards`, obszar kart), otwarte okno (arkusz, popover), składanie znaku w polu i lista
// podpowiedzi komend nad polem (`+CommandSuggestions`) — dopiero potem tura. Dwie drogi:
// - kursor w polu wiadomości: skrót samego pola (`ComposerTextView.canEscape`/`onEscape`) — pole
//   jest pierwsze w łańcuchu respondera, więc ani edytor, ani nic pod nim nie zabierze Esc;
// - bez kursora w polu: skrót ekranu, na liście ZA kartami — przy fokusie na karcie jego werdykt
//   jest `false`, więc Esc karty zostaje nietknięty.
// Przytrzymany klawisz nie jest drugą decyzją (`repeatBehavior`, bramka gestu w rdzeniu).
// Właściciel: przerwanie.
extension SessionViewController {
  var interruptKeyCommands: [UIKeyCommand] {
    let escape = UIKeyCommand(
      title: UICopy.shortcutInterrupt, action: #selector(escapeInterrupt), input: UIKeyCommand.inputEscape)
    escape.wantsPriorityOverSystemBehavior = true
    escape.repeatBehavior = .nonRepeatable
    return [escape]
  }

  /// Esc z kursorem w polu wiadomości (woła `installTurnControl`). Otwarta lista podpowiedzi komend bierze Esc
  /// przed turą: zamyka się i nic więcej, a drugi Esc w oknie łaski (``EscapeGrace``) też tury nie przerywa.
  func installInterruptKeys() {
    composer.textView.canEscape = { [weak self] in
      guard let self else { return false }
      return self.searchAbsorbsEscape || self.drawerAbsorbsEscape || self.suggestionsTakeEscape || self.escapeInterrupts
    }
    composer.textView.onEscape = { [weak self] in
      guard let self, !self.takeEscapeForSearch(), !self.takeEscapeForDrawer() else { return }
      if self.suggestionsTakeEscape, self.composer.dismissCommandSuggestions() {
        EscapeGrace.closedByEscape()
        return
      }
      // A drawer covers the screen under a window that took its Esc: the turn under both works on.
      guard !self.drawerCovers else { return }
      self.interruptTurn(trigger: .escape)
    }
    // Under either open drawer the field takes no focus: its Esc would interrupt the turn and its Return send.
    composer.textView.focusHeld = { [weak self] in self?.drawerCovers ?? false }
    NotificationCenter.default.addObserver(
      self, selector: #selector(drawerReleasedKeys(_:)), name: .rarogDrawerKeysReleased, object: nil)
  }

  /// A drawer over this screen's window let go of the keyboard. A card that came while it covered the screen could not
  /// take the keys then, so the screen claims them for it now, once nobody else took them.
  @objc nonisolated private func drawerReleasedKeys(_ note: Notification) {
    let window = note.object as? UIWindow
    MainActor.assumeIsolated {
      guard let window, window === self.viewIfLoaded?.window else { return }
      self.claimKeyboardForCards()
    }
  }

  /// Esc należy do listy podpowiedzi komend: lista stoi, a nad ekranem nie ma okna (popover modelu przy kursorze
  /// w polu — Esc zamyka okno), fokus nie stoi na karcie i nie trwa okno łaski po innym Esc.
  private var suggestionsTakeEscape: Bool {
    composer.commandSuggestionsOpen && !overlayPresented && !transcriptHasFocus && !EscapeGrace.swallows()
  }

  /// `nil` = akcja nie należy do przerwania.
  func interruptKeyVerdict(_ action: Selector) -> Bool? {
    guard action == #selector(escapeInterrupt) else { return nil }
    return searchAbsorbsEscape || drawerAbsorbsEscape || escapeInterrupts
  }

  private var escapeInterrupts: Bool {
    EscapeInterruptRule.allows(
      cardFocused: transcriptHasFocus,
      overlayPresented: overlayPresented,
      composing: composer.textView.isFirstResponder && composer.textView.markedTextRange != nil,
      afterEscapeClose: EscapeGrace.swallows(),
      searchAbsorbs: searchAbsorbsEscape,
      suggestionsOpen: composer.commandSuggestionsOpen,
      availability: store.state.interruptAvailability(for: sessionId))
  }

  /// The session search owns Esc while its window is open. Its overlay is not a presented window, so
  /// `overlayPresented` does not see it.
  var searchAbsorbsEscape: Bool { search?.absorbsEscape ?? false }

  /// Esc with the search window open is the window's Esc (it clears the field, else closes the window) and does
  /// NOTHING else: no turn interrupt, no card dismissal. `true` = Esc taken. A safety net: the window's own responder
  /// normally takes Esc first.
  func takeEscapeForSearch() -> Bool {
    guard let search, search.absorbsEscape else { return false }
    search.key(.close)
    return true
  }

  /// A drawer covers this screen with no window above it: the list's drawer over the screen on the route, or the right
  /// panel's drawer (a phone at a regular width and height; `inspector.sheet` is set only on a phone), also either on
  /// its way open from a lift. Esc closes the drawer, or ends its opening, and does nothing else. A safety net, like the search's: the drawer's own responder
  /// (`InspectorDrawerKeyResponder`) normally holds the keyboard and takes Esc first.
  var drawerAbsorbsEscape: Bool {
    guard let navigation, !overlayPresented else { return false }
    if listDrawerCovers { return true }
    let panel = navigation.inspectorSheetSession(store.state) == sessionId
      || navigation.inspectorDrawerOpens && navigation.detail == .session(sessionId)
    guard panel else { return false }
    return navigation.inspectorPresentation(phone: true) == .drawer
  }

  /// The list's open drawer stands over this screen: Esc closes this drawer rather than the panel's.
  var listDrawerCovers: Bool {
    guard let navigation else { return false }
    return navigation.listDrawerCoversScreen && navigation.detail == .session(sessionId)
  }

  /// A drawer, the list's or the right panel's, stands over this screen on the route
  /// (`RarogNavigation.drawerCoversScreen`). It holds the keyboard meanwhile, so the screen and its message field take
  /// no focus from code (`canBecomeFirstResponder`, `ComposerTextView.focusHeld`), and the keys that act (Return,
  /// a digit, Esc on a card or the turn) do nothing if they reach the screen anyway. A screen with no navigation (a
  /// test fixture's) is never covered.
  var drawerCovers: Bool {
    guard let navigation, navigation.detail == .session(sessionId) else { return false }
    return navigation.drawerCoversScreen(store.state)
  }

  /// Esc with a drawer over this screen closes it. `true` = Esc taken.
  func takeEscapeForDrawer() -> Bool {
    guard drawerAbsorbsEscape, let navigation else { return false }
    EscapeGrace.closedByEscape()
    if listDrawerCovers {
      navigation.closeDrawerFromOutside()
    } else {
      navigation.closeInspectorSheet()
    }
    return true
  }

  /// Fokus klawiatury stoi w transkrypcie — tam przyjmują go wyłącznie karty decyzji.
  private var transcriptHasFocus: Bool {
    guard let item = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView else { return false }
    return item.isDescendant(of: collectionView)
  }

  /// Okno nad ekranem (arkusz, popover z rzędu pod polem): Esc należy do niego, nigdy do tury pod spodem. Ten sam
  /// warunek nie wpuszcza arkusza „Limity” nad inne okno (`+UsageSheet`).
  var overlayPresented: Bool {
    if presentedViewController != nil || children.contains(where: { $0.presentedViewController != nil }) { return true }
    return view.window?.rootViewController?.presentedViewController != nil
  }

  @objc private func escapeInterrupt() {
    if takeEscapeForSearch() || takeEscapeForDrawer() { return }
    guard escapeInterrupts, !drawerCovers else { return }
    interruptTurn(trigger: .escape)
  }
}
#endif

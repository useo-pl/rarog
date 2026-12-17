#if os(iOS)
import UIKit

/// The message field's keyboard: the keyboard button in the control row (`ComposerActionBar.hideKeyboardButton`) and
/// the keyboard on demand. Owner: sending.
///
/// Keyboard on demand holds under the dictation-first rule (`DictationFirstPolicy`, read through
/// ``keyboardOnDemandRule``): the field's input view is an empty view, so a tap gives the field focus, a caret, the
/// selection handles and the edit menu with no keyboard, and focus from code (Send, a queue take-back, a card's keys)
/// never raises one. Only a keyboard button (the floating row's, `ComposerView+FloatingRow`, and the strip's of a
/// folded phone) asks for the system keyboard (`inputView = nil`); asking again swaps the empty view back, and the
/// field keeps its focus and caret. The request lasts one focus: when the field loses focus the empty view returns.
/// One exception: the session search window takes the focus and gives it back on a close without a jump; a keyboard
/// shown on request then comes back with the focus (`SessionSearchKeyboardLender`).
/// Under the rule the control row has no keyboard button. Outside the rule the field has the system keyboard as
/// elsewhere and the control row's button hides it by taking the focus away.
extension ComposerView {
  /// Keyboard on demand holds now.
  var keyboardOnDemand: Bool { keyboardOnDemandRule?() ?? false }

  /// Gives the field the input view the rule and the request call for: the empty view under the rule without a
  /// request, the system keyboard otherwise. A field with focus swaps it at once, with the system's animation. Called
  /// before the field takes focus, after it lost it and when the rule's inputs change (a hardware keyboard, VoiceOver).
  /// `focused`: the field's focus as the caller knows it; `nil` reads the text view.
  func applyKeyboardMode(focused: Bool? = nil) {
    let onDemand = keyboardOnDemand
    if !onDemand { keyboardRequested = false }
    let wanted: UIView? = onDemand && !keyboardRequested ? noKeyboard : nil
    if textView.inputView !== wanted {
      textView.inputView = wanted
      if focused ?? textView.isFirstResponder { textView.reloadInputViews() }
    }
    applyKeyboardButtonLook()
    placeFloatingRow()
    updateHideKeyboard(editing: focused)
  }

  /// The keyboard button: under the rule it shows the system keyboard (giving the field focus when it has none) or
  /// hides it while the field keeps focus; outside the rule it hides the keyboard by taking the focus away.
  func toggleKeyboard() {
    guard keyboardOnDemand else {
      textView.resignFirstResponder()
      return
    }
    if textView.isFirstResponder, keyboardRequested {
      keyboardRequested = false
      applyKeyboardMode()
      return
    }
    keyboardRequested = true
    applyKeyboardMode()
    if !textView.isFirstResponder, isEditable { textView.becomeFirstResponder() }
  }

  /// Hides a requested keyboard while the field keeps focus (the list's drawer opening over the screen).
  func hideRequestedKeyboard() {
    guard keyboardRequested else { return }
    keyboardRequested = false
    applyKeyboardMode()
  }

  /// The session search window takes the focus now from a field whose keyboard shows on request.
  var lendsKeyboard: Bool { keyboardOnDemand && keyboardRequested && textView.isFirstResponder }

  /// The session search window gives the focus back: with `keyboard` the request comes back with it. A refused focus
  /// leaves no request behind, so a later focus from code raises no keyboard.
  func takeFocusBack(keyboard: Bool) -> Bool {
    if keyboard, keyboardOnDemand { keyboardRequested = true }
    if textView.becomeFirstResponder() { return true }
    if keyboardRequested { keyboardFocusEnded() }
    return false
  }

  /// The field lost focus: a request ends with it. No reload: UIKit may still report the field as first responder
  /// while it ends editing.
  func keyboardFocusEnded() {
    keyboardRequested = false
    applyKeyboardMode(focused: false)
  }

  /// Przycisk zwinięcia klawiatury: tylko na iPhonie (iPad ma klawisz zwijania na klawiaturze ekranowej,
  /// a przy sprzętowej nie ma czego zwijać) i tylko, gdy pole ma fokus. Stuknięcie odpala od razu — bez
  /// czekania na podwójne stuknięcie, które opóźnia zwinięcie stuknięciem w tekst transkryptu (~0,3 s).
  /// Under keyboard on demand the floating row's Keyboard takes its place (`ComposerView+FloatingRow`).
  static func showsHideKeyboard(idiom: UIUserInterfaceIdiom, editing: Bool, onDemand: Bool) -> Bool {
    idiom == .phone && editing && !onDemand
  }

  /// Under the rule the button shows the keyboard while the system keyboard is down and hides it while it is up;
  /// outside the rule it only hides.
  func applyKeyboardButtonLook() {
    let button = actionBar.hideKeyboardButton
    let shows = keyboardOnDemand && !systemKeyboardShown
    let symbol = shows ? "keyboard" : "keyboard.chevron.compact.down"
    if button.configuration?.image != UIImage(systemName: symbol) {
      button.configuration?.image = UIImage(systemName: symbol)
    }
    button.accessibilityLabel = shows ? UICopy.showKeyboard : UICopy.hideKeyboard
    floatingRow.showKeyboard(shown: systemKeyboardShown)
  }

  /// Rząd bez wymiarów (ekran przed pierwszym układem: przy klawiaturze sprzętowej pole dostaje fokus już
  /// w `viewDidAppear`) dostaje przycisk bez animacji. Blok animacji kończy się układem całego okna, więc pierwszy
  /// układ ekranu sesji szedłby w tej animacji, a transkrypt dochodziłby do dna jej ścieżką zamiast od razu
  /// (`settleAtBottom`; zmierzone na symulatorze iPhone'a).
  /// `editing`: the field's focus as the caller knows it; `nil` reads the text view.
  func updateHideKeyboard(editing: Bool? = nil) {
    let button = actionBar.hideKeyboardButton
    let shown = Self.showsHideKeyboard(
      idiom: traitCollection.userInterfaceIdiom, editing: editing ?? textView.isFirstResponder,
      onDemand: keyboardOnDemand)
    guard button.isHidden == shown else { return }
    guard window != nil, actionBar.bounds.width > 0, !UIAccessibility.isReduceMotionEnabled else {
      button.isHidden = !shown
      return
    }
    UIView.animate(withDuration: 0.2) {
      button.isHidden = !shown
      self.actionBar.layoutIfNeeded()
    }
  }
}
/// The message field lends its keyboard to the session search window: the window gives it back with the focus.
extension ComposerTextView: SessionSearchKeyboardLender {
  var lendsKeyboard: Bool { composer?.lendsKeyboard ?? false }

  func takeFocusBack(keyboard: Bool) -> Bool {
    composer?.takeFocusBack(keyboard: keyboard) ?? becomeFirstResponder()
  }

  private var composer: ComposerView? { delegate as? ComposerView }
}
#endif

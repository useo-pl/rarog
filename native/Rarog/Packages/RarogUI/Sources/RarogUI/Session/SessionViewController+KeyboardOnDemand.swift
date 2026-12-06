#if os(iOS)
import GameController
import UIKit

// The message field's keyboard on demand on the session screen (`ComposerView+Keyboard`): the rule's reading, its
// changes while the screen stands, and the "keyboard shown" signal for the header (`ComposerKeyboardChrome`). Owner:
// session screen, keyboard.
//
// What happens to the keyboard under the rule:
// - a tap in the field: a caret, no keyboard; the keyboard button (the control row, the strip of a folded phone) shows
//   it and hides it again, the field keeps its focus and caret;
// - Send, a queue take-back, a card's keys: the keyboard stays as it was; focus from code never raises it;
// - the field losing focus (another session, back to the list, the right panel's drawer taking the keys): the next
//   focus has no keyboard;
// - the app going to the background and back: the system brings back what was shown;
// - a sheet over the screen (the right panel on a narrow phone): the system lowers the keyboard and brings it back;
// - the list's drawer opening over the screen: the keyboard goes down and stays down after the drawer closes.
// A hardware keyboard connected or VoiceOver turned on ends the rule at once, also with the field focused: the field
// gets the system keyboard back.
extension SessionViewController {
  /// `viewDidLoad`, after `buildComposer`.
  func installKeyboardOnDemand() {
    composer.keyboardOnDemandRule = { [weak self] in self?.dictationFirst ?? false }
    let center = NotificationCenter.default
    let names: [Notification.Name] = [
      .GCKeyboardDidConnect, .GCKeyboardDidDisconnect, UIAccessibility.voiceOverStatusDidChangeNotification,
    ]
    for name in names {
      center.addObserver(self, selector: #selector(keyboardRuleInputChanged), name: name, object: nil)
    }
    composer.applyKeyboardMode()
  }

  /// A hardware keyboard or VoiceOver changed: the field takes the input view the rule now calls for. The coalesced
  /// keyboard can still be `nil` right after its connection note, so the reading is taken again a moment later.
  func keyboardRuleChanged() {
    composer.applyKeyboardMode()
    publishKeyboard()
  }

  @objc nonisolated private func keyboardRuleInputChanged() {
    Task { @MainActor in
      self.keyboardRuleChanged()
      try? await Task.sleep(for: .milliseconds(500))
      self.keyboardRuleChanged()
    }
  }

  /// The system keyboard covers the screen: its keyboard layout guide reaches into the view. The guide's height alone
  /// is not the measure: where the view does not reach the window's bottom, the guide has the band under the view
  /// without any keyboard (`placeFoot`).
  var keyboardCoversScreen: Bool {
    view.bounds.maxY - view.keyboardLayoutGuide.layoutFrame.minY > 0
  }

  /// The field offers the keyboard on demand now: the rule holds and the field stands and takes text.
  var keyboardOnDemandOffered: Bool {
    dictationFirst && !composer.isHidden && composer.isEditable
  }

  /// `viewDidLayoutSubviews` and the rule's changes: the keyboard button's look and the header's reading follow the
  /// keyboard layout guide. The header is written on the next turn, never in the middle of a SwiftUI update.
  func publishKeyboard() {
    composer.systemKeyboardShown = keyboardCoversScreen
    guard let keyboardChrome,
      keyboardChrome.available != keyboardOnDemandOffered || keyboardChrome.shown != keyboardCoversScreen
    else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, let chrome = self.keyboardChrome else { return }
      chrome.show(available: self.keyboardOnDemandOffered, shown: self.keyboardCoversScreen, from: self)
    }
  }

  /// `viewWillAppear`: the header reads this screen's keyboard.
  func attachKeyboardChrome() {
    keyboardChrome?.attach(self)
    publishKeyboard()
  }

  /// `viewDidDisappear`.
  func detachKeyboardChrome() {
    keyboardChrome?.detach(self)
  }

  /// The list's drawer opened over the screen: a requested keyboard goes down (it would cover the list) and stays
  /// down after the drawer closes; the field keeps its focus.
  func listDrawerChanged(open: Bool) {
    guard open, isViewLoaded else { return }
    composer.hideRequestedKeyboard()
  }
}
#endif

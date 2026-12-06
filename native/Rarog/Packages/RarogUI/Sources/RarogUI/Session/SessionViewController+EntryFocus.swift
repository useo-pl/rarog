#if os(iOS)
import GameController
import UIKit

// The message field's focus on entry to the session screen. Owner: session screen, keyboard.
//
// With a hardware keyboard the field takes the focus when the screen appears. Right after a cold start neither
// condition may hold yet: the list and the transcript come from the cache, so the field stays read-only until the
// session's fresh transcript arrives (`Selectors+Stale`), and `GCKeyboard` may report the keyboard a moment after
// launch. The entry's focus then waits, once, for the render that makes the field editable or for the keyboard's
// connection, unless something else took the keyboard meanwhile or the screen went away.
extension SessionViewController {
  func installEntryFocus() {
    NotificationCenter.default.addObserver(
      self, selector: #selector(entryKeyboardConnected), name: .GCKeyboardDidConnect, object: nil)
  }

  /// `viewDidAppear`: the entry owes the field its focus.
  func beginEntryFocus() {
    entryFocusPending = true
    takeEntryFocus(retry: false)
  }

  /// After a render: the focus the entry still owes.
  func retryEntryFocus() {
    takeEntryFocus(retry: true)
  }

  /// `keyboardConnected`: the connection note itself is the fact, since the coalesced keyboard can still be `nil` right
  /// after it (`SessionSearchWatch`).
  private func takeEntryFocus(retry: Bool, keyboardConnected: Bool = false) {
    guard entryFocusPending, let window = view.window else { return }
    if composer.textView.isFirstResponder {
      entryFocusPending = false
      return
    }
    if retry {
      // A late focus goes only to the window in front. It never takes the keyboard from a place where text is typed
      // (another field, a card's answer, a terminal), from the search window (losing the keys closes it) or from a
      // sheet over the screen. The session list or this screen holding the keys gives way, as on appearing. While a
      // card that takes the focus stands, the keys follow the cards' rule (`+KeysCards`).
      guard window.isKeyWindow, !hasFocusableCard else { return }
      let holder = currentResponder()
      if holder is UIKeyInput || holder is SessionSearchKeyResponder || holder is InspectorDrawerKeyResponder
        || window.rootViewController?.presentedViewController != nil
      {
        entryFocusPending = false
        return
      }
    }
    guard keyboardConnected || hardwareKeyboard(), composer.isEditable else { return }
    entryFocusPending = false
    composer.textView.becomeFirstResponder()
  }

  @objc nonisolated private func entryKeyboardConnected() {
    Task { @MainActor in
      guard SessionSearchWatch.connectCounts() else { return }
      self.takeEntryFocus(retry: true, keyboardConnected: true)
    }
  }
}
#endif

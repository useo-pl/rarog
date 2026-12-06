#if os(iOS)
import Foundation
import Observation

/// The message field's keyboard as the header reads it: whether the session screen offers the keyboard on demand
/// (`ComposerView+Keyboard`) and whether the system keyboard shows, with the keyboard button's action. The session
/// screen (UIKit) publishes it from its keyboard layout guide, the one source of "keyboard shown"; the strip of a
/// folded phone (`HeaderStripItems`) reads it and calls ``toggle()``. The detail column owns one and hands it down
/// through the environment.
///
/// One screen is attached at a time: the last attached wins, and an old screen (leaving the route, a rebuilt view)
/// neither takes down nor overwrites the new one's state. Owner: message field.
@MainActor
@Observable
final class ComposerKeyboardChrome {
  /// The attached screen's field offers the keyboard on demand: the dictation-first rule holds and the field stands
  /// and takes text.
  private(set) var available = false
  /// The system keyboard covers the attached screen.
  private(set) var shown = false
  @ObservationIgnored private weak var screen: SessionViewController?

  func attach(_ screen: SessionViewController) {
    self.screen = screen
  }

  func detach(_ screen: SessionViewController) {
    guard self.screen === screen else { return }
    self.screen = nil
    if available { available = false }
    if shown { shown = false }
  }

  /// The attached screen's state; another screen is ignored.
  func show(available: Bool, shown: Bool, from screen: SessionViewController) {
    guard self.screen === screen else { return }
    if self.available != available { self.available = available }
    if self.shown != shown { self.shown = shown }
  }

  /// The keyboard button: shows or hides the system keyboard on the attached screen.
  func toggle() { screen?.composer.toggleKeyboard() }
}
#endif

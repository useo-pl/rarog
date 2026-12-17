#if os(iOS)
import SwiftUI
import UIKit

// The open drawers' hold on the keyboard: the right panel's drawer and the list's. Owner: panel.

/// Places the drawer's key responder in the open panel, and in the open list drawer (`ListDrawer`) (zero size, no
/// touches).
struct InspectorDrawerKeys: UIViewRepresentable {
  let close: @MainActor () -> Void
  @Environment(\.firstResponderLookup) private var lookup
  /// The session search window, an overlay over the drawer: the drawer leaves the keyboard to it while it stands.
  @Environment(SessionSearch.self) private var search: SessionSearch?

  func makeUIView(context: Context) -> InspectorDrawerKeyResponder {
    let view = InspectorDrawerKeyResponder()
    view.search = search
    return view
  }

  func updateUIView(_ view: InspectorDrawerKeyResponder, context: Context) {
    view.onEscape = close
    view.search = search
    if let lookup { view.currentResponder = lookup }
  }
}

/// The open drawer's hold on the keyboard (the right panel's drawer and the list's), in the pattern of the session
/// search's receiver (`SessionSearch/SessionSearchKeyResponder.swift`): it becomes the first responder as soon as the
/// drawer is in a window, so the message field of the covered session (its Esc that interrupts the turn, Return that
/// sends, typing), the cards' keys and a covered terminal are out of the responder chain. Esc closes the drawer; Tab,
/// the arrows and Space go on to the keyboard focus over the drawer's rows; other keys without Cmd (Return among them)
/// do nothing; keys with Cmd go on to the app's shortcuts. The responder before the drawer is kept
/// weakly and gets the keyboard back when the drawer leaves the window, on the next turn of the main loop, only if it
/// had it, nobody took the keyboard meanwhile and it is still in a window: the drawer never gives the field a focus it
/// did not have. A sheet opened from the drawer (the diff) keeps this responder as its own previous one and gives the
/// keyboard back to it. While the drawer is open and nobody holds the keyboard, the drawer takes it back: after a
/// field ended its editing (a rename in the list ended with Return) and when the scene becomes active again
/// (the search window closes with the scene and gives the keys to nobody). Not under a presentation in the window, not
/// while the search window stands and not while the scene is inactive. Taking them back keeps the responder from
/// before the drawer. One drawer opened over the other (Cmd+B and Cmd+I) closes it in the same change and takes over
/// the responder the closing one kept, whoever holds the keyboard inside the closing drawer. After the give-back it
/// posts `rarogDrawerKeysReleased` for its window: the screen it uncovered takes the keys for a card that came under it
/// (`SessionViewController+KeysInterrupt`).
final class InspectorDrawerKeyResponder: UIView {
  var onEscape: @MainActor () -> Void = {}
  /// The current first responder — injected in tests (the test process has no `UIApplication`).
  var currentResponder: @MainActor () -> UIResponder? = { FirstResponder.current() }
  /// The session search window: while it stands, the keyboard is its (its field and its receiver pass it between
  /// them), and the drawer does not take it back.
  weak var search: SessionSearch?
  /// Who held the keyboard before the drawer (the message field, a card's screen).
  private(set) weak var previous: UIResponder?

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
    let center = NotificationCenter.default
    center.addObserver(
      self, selector: #selector(editingEnded(_:)), name: UITextField.textDidEndEditingNotification, object: nil)
    center.addObserver(
      self, selector: #selector(editingEnded(_:)), name: UITextView.textDidEndEditingNotification, object: nil)
    center.addObserver(self, selector: #selector(sceneActivated(_:)), name: UIScene.didActivateNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  override var canBecomeFirstResponder: Bool { window != nil }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    guard window != nil else { return }
    // Out of the layout pass that placed the view.
    DispatchQueue.main.async { [weak self] in self?.take(entering: true) }
  }

  /// Takes the keyboard and remembers who had it. `entering`: the drawer has just come into the window; a search window
  /// closed by the command that opened it hands over the responder it held the keyboard for
  /// (`SessionSearch.takeHandedOverFocus`), which stands for whoever had the keyboard before the drawer. `false` =
  /// UIKit refused (no window).
  @discardableResult
  func take(entering: Bool = false) -> Bool {
    let handed = entering ? search?.takeHandedOverFocus() as? UIResponder : nil
    guard window != nil else { return false }
    if isFirstResponder { return true }
    let before = currentResponder() ?? handed
    guard let window, becomeFirstResponder() else { return false }
    if let other = Self.drawers(in: window).first(where: { $0 !== self }) {
      // The other drawer, closing in the same change (one drawer at a time), hands over the responder it kept, whoever
      // holds the keyboard inside it (its responder or its own field): both leave the window with it.
      previous = other.previous ?? previous
    } else if let before, before !== self {
      // Taken back from nobody, the responder from before the drawer stays.
      previous = before
    }
    return true
  }

  /// A field ended its editing; one in another window (another scene) is not this drawer's.
  @objc nonisolated private func editingEnded(_ note: Notification) {
    let field = note.object as? UIView
    MainActor.assumeIsolated {
      if let other = field?.window, other !== self.window { return }
      self.reclaim()
    }
  }

  /// A scene became active; another scene than the drawer's changes nothing here.
  @objc nonisolated private func sceneActivated(_ note: Notification) {
    let scene = note.object as? UIScene
    MainActor.assumeIsolated {
      if let scene, let own = self.window?.windowScene, scene !== own { return }
      self.reclaim()
    }
  }

  /// A window over the drawer (the terminal window) went, and the holder it would give the keyboard back to takes none
  /// (a rename field that ended when the window took its keys): the open drawers in `window` take the keyboard back,
  /// on the conditions of ``reclaim()``.
  static func reclaim(in window: UIWindow) {
    drawers(in: window).forEach { $0.reclaim() }
  }

  /// The drawers' key responders standing in `window`.
  private static func drawers(in window: UIWindow) -> [InspectorDrawerKeyResponder] {
    var views: [UIView] = [window], found: [InspectorDrawerKeyResponder] = []
    while let view = views.popLast() {
      if let drawer = view as? InspectorDrawerKeyResponder { found.append(drawer) } else { views += view.subviews }
    }
    return found
  }

  /// Takes the keyboard back on the next turn of the main loop, read only then: the field that ended may still be
  /// leaving the list, and whoever takes the keyboard next (another field, the search window) keeps it. Not while a
  /// controller is presented in the window or the search window stands (`InspectorDrawer.edgeBlocked`): the search
  /// field that let go of the caret hands the focus to the window's own receiver on that same turn.
  private func reclaim() {
    DispatchQueue.main.async { [weak self] in
      guard let self, let window = self.window, !self.isFirstResponder, self.currentResponder() == nil,
        !InspectorDrawer.edgeBlocked(window: window, search: self.search),
        (window.windowScene?.activationState ?? .foregroundActive) == .foregroundActive
      else { return }
      self.take()
    }
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    guard newWindow == nil else { return }
    let previous = self.previous
    self.previous = nil
    let window = self.window
    if isFirstResponder { _ = resignFirstResponder() }
    let currentResponder = currentResponder
    DispatchQueue.main.async {
      if let previous, let next = window.flatMap(Self.drawers(in:))?.first {
        // The other drawer opened as this one left, before it took the keyboard: it keeps the responder from before.
        if next.previous == nil { next.previous = previous }
      } else if let previous, currentResponder() == nil, FirstResponder.standsInWindow(previous) {
        // A view or a controller (a card's screen) that left the window meanwhile gets nothing.
        previous.becomeFirstResponder()
      }
      // After the give-back, so the screen the drawer uncovered settles its keys with the drawer gone: a card that came
      // under the drawer takes them (`SessionViewController.claimKeyboardForCards`).
      NotificationCenter.default.post(name: .rarogDrawerKeysReleased, object: window)
    }
  }

  // MARK: - Keys

  override var keyCommands: [UIKeyCommand]? { Self.commands }

  private static let commands: [UIKeyCommand] = {
    let escape = UIKeyCommand(
      input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(InspectorDrawerKeyResponder.escapeKey))
    escape.wantsPriorityOverSystemBehavior = true
    // A held Esc that closed the drawer is not a second press for the screen under it.
    escape.repeatBehavior = .nonRepeatable
    return [escape]
  }()

  @objc func escapeKey() {
    EscapeGrace.closedByEscape()
    onEscape()
  }

  // Keys without Cmd stop here: nothing of the covered session (Return, letters, digits) takes them. Esc goes on,
  // because UIKit matches the key commands while the press goes up the chain through `super`, and so do the focus
  // keys, which the drawer's own chain leaves to the keyboard focus over its rows.
  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = Self.passing(presses)
    if !passed.isEmpty { super.pressesBegan(passed, with: event) }
  }

  override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = Self.passing(presses)
    if !passed.isEmpty { super.pressesChanged(passed, with: event) }
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = Self.passing(presses)
    if !passed.isEmpty { super.pressesEnded(passed, with: event) }
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = Self.passing(presses)
    if !passed.isEmpty { super.pressesCancelled(passed, with: event) }
  }

  private static func passing(_ presses: Set<UIPress>) -> Set<UIPress> {
    presses.filter { press in
      guard let key = press.key else { return false }
      return key.modifierFlags.contains(.command) || key.charactersIgnoringModifiers == UIKeyCommand.inputEscape
        || focusKeys.contains(key.keyCode)
    }
  }

  /// Tab and the arrows move the keyboard focus, Space activates the focused row. Return is not one: a blind Return
  /// could send under the drawer.
  private static let focusKeys: Set<UIKeyboardHIDUsage> = [
    .keyboardTab, .keyboardUpArrow, .keyboardDownArrow, .keyboardLeftArrow, .keyboardRightArrow, .keyboardSpacebar,
  ]
}
#endif

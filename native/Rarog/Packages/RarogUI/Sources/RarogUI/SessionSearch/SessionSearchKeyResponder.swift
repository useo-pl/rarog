#if os(iOS)
import SwiftUI
import UIKit

// The keys and the focus of the session search window. The window takes the hardware keyboard like a command
// palette: a UIKit view in the overlay (this receiver) or the window's text field (`SessionSearchTextField`) becomes
// the first responder, so Return, Esc, the arrows and Tab go through THEIR responder chain and never reach the message
// field or the terminal under the window; a digit without Cmd does nothing, and Cmd+digit goes on to the menu's tab
// shortcut. The receiver owns the focus of the window: it takes it from the responder before the window at once (the
// field appears only on the next pass of SwiftUI), hands it to the field when the machine asks for the field, and
// keeps a move between the two from closing the window. Same pattern as the sheet anchor
// (`Views/Presentation/SheetKeyboardAnchor.swift`): the previous responder is kept weakly and gets the keyboard back
// after a close without a jump, if nobody else took it meanwhile. A responder whose on-screen keyboard came on request
// (the message field under keyboard on demand, `SessionSearchKeyboardLender`) gets that keyboard back with the focus,
// since losing the focus to the window ended the request. The machine (`SessionSearchMachine`) decides when the window
// takes or releases the keyboard. Owner: shortcuts.

/// A responder whose on-screen keyboard shows only on request and goes with its focus (the message field under
/// keyboard on demand). The window that takes its focus gives it back with the keyboard as it was.
@MainActor
protocol SessionSearchKeyboardLender: UIResponder {
  /// The on-screen keyboard shows now on this responder's request.
  var lendsKeyboard: Bool { get }
  /// Takes the focus back, with the keyboard asked for again when `keyboard`; `false` = refused, and no request stays
  /// behind for a later focus.
  func takeFocusBack(keyboard: Bool) -> Bool
}

/// Ties the window's text field to the key receiver: both live in the overlay, in different representables.
@MainActor
final class SessionSearchFocusLink {
  weak var receiver: SessionSearchKeyResponder?
}

/// Places the key receiver in the search window overlay. The view stays for the life of the overlay (zero size, no
/// touches) and takes the keyboard only on request.
struct SessionSearchKeyAnchor: UIViewRepresentable {
  let search: SessionSearch
  var link: SessionSearchFocusLink?
  @Environment(\.firstResponderLookup) private var lookup

  func makeUIView(context: Context) -> SessionSearchKeyResponder {
    let view = SessionSearchKeyResponder()
    if let lookup { view.currentResponder = lookup }
    view.attach(to: search)
    link?.receiver = view
    return view
  }

  func updateUIView(_ view: SessionSearchKeyResponder, context: Context) {
    if let lookup { view.currentResponder = lookup }
    view.attach(to: search)
    link?.receiver = view
  }
}

/// The window's keys, one table for the receiver and the field: with and without Cmd (a Cmd held for another shortcut
/// changes nothing). Return, Esc and Tab do not repeat: a held key that closed the window is not a second press.
@MainActor
enum SessionSearchKeyTable {
  struct Entry {
    let input: String
    let modifiers: UIKeyModifierFlags
    /// `nil`: the key is swallowed (Shift+Tab): nothing happens and nothing goes under the window.
    let key: SessionSearchKey?
    let repeats: Bool
  }

  static let entries: [Entry] = [
    Entry(input: UIKeyCommand.inputDownArrow, modifiers: [], key: .down, repeats: true),
    Entry(input: UIKeyCommand.inputDownArrow, modifiers: .command, key: .down, repeats: true),
    Entry(input: UIKeyCommand.inputUpArrow, modifiers: [], key: .up, repeats: true),
    Entry(input: UIKeyCommand.inputUpArrow, modifiers: .command, key: .up, repeats: true),
    Entry(input: "n", modifiers: .control, key: .down, repeats: true),
    Entry(input: "n", modifiers: [.control, .command], key: .down, repeats: true),
    Entry(input: "p", modifiers: .control, key: .up, repeats: true),
    Entry(input: "p", modifiers: [.control, .command], key: .up, repeats: true),
    Entry(input: "\r", modifiers: [], key: .confirm, repeats: false),
    Entry(input: "\r", modifiers: .command, key: .confirm, repeats: false),
    Entry(input: "\r", modifiers: .alternate, key: .terminal, repeats: false),
    Entry(input: "\r", modifiers: [.alternate, .command], key: .terminal, repeats: false),
    Entry(input: UIKeyCommand.inputEscape, modifiers: [], key: .close, repeats: false),
    Entry(input: UIKeyCommand.inputEscape, modifiers: .command, key: .close, repeats: false),
    Entry(input: ".", modifiers: .command, key: .close, repeats: false),
    Entry(input: "\t", modifiers: [], key: .scope, repeats: false),
    Entry(input: "\t", modifiers: .shift, key: nil, repeats: false),
  ]

  static func commands(_ action: Selector) -> [UIKeyCommand] {
    entries.map { entry in
      let command = UIKeyCommand(input: entry.input, modifierFlags: entry.modifiers, action: action)
      command.wantsPriorityOverSystemBehavior = true
      if !entry.repeats { command.repeatBehavior = .nonRepeatable }
      return command
    }
  }

  /// The entry of a key command the table made.
  static func entry(_ command: UIKeyCommand) -> Entry? {
    entries.first { $0.input == command.input && $0.modifiers == command.modifierFlags }
  }

  /// The window's key for a key command the table made, with the arrows following the rows on screen.
  static func key(_ command: UIKeyCommand, search: SessionSearch?) -> SessionSearchKey? {
    let anchored = search?.machine.anchor != nil
    return entry(command)?.key?.onScreen(rowsBottomUp: SessionSearchOverlay.fieldAtBottom(anchored: anchored))
  }

  private static let modifierMask: UIKeyModifierFlags = [.command, .shift, .alternate, .control]

  /// The press is one of the table's keys (the input compared without case: a letter with Shift may come uppercase).
  static func contains(_ key: UIKey) -> Bool {
    let input = key.charactersIgnoringModifiers.lowercased()
    let modifiers = key.modifierFlags.intersection(modifierMask)
    return entries.contains { $0.input.lowercased() == input && $0.modifiers == modifiers }
  }
}

/// The first responder of the search window while it holds the keyboard without the field, and the owner of the
/// window's focus.
final class SessionSearchKeyResponder: UIView {
  /// A key of the window (``keyCommands``); Shift+Tab is swallowed without reaching ``onKey``.
  var onKey: @MainActor (SessionSearchKey) -> Void = { _ in }
  /// Somebody else became the first responder while the window held the keyboard (code under the window called
  /// `becomeFirstResponder`, a sheet took it): the window closes. A move between this receiver and the field is no
  /// loss.
  var onLost: @MainActor () -> Void = {}
  /// The focus moved between the field and this receiver.
  var onFocusMoved: @MainActor (SessionSearchFocus) -> Void = { _ in }
  /// The current first responder — injected in tests (the test process has no `UIApplication`).
  var currentResponder: @MainActor () -> UIResponder? = { FirstResponder.current() }
  /// The window the keys go to: its placement decides which way the arrows run on screen.
  private weak var search: SessionSearch?
  /// Who held the keyboard before the window (the message field, the terminal); set once per opening.
  private weak var previous: UIResponder?
  /// The previous responder's on-screen keyboard showed on its request (`SessionSearchKeyboardLender`).
  private var previousKeyboard = false
  /// The responder from before the window that a close gives the keyboard back to on the next turn of the main loop,
  /// until then: a command that opened a drawer over the screen as it closed the window takes it for that drawer
  /// (``handOver()``).
  private weak var returning: UIResponder?
  /// The window holds the keyboard (this receiver or the field): the key commands work, and losing the first
  /// responder to anybody else closes the window.
  private(set) var holding = false
  /// Only inside ``take(_:)``: nobody else (a sheet anchor giving the keyboard back) makes this view the first
  /// responder of a closed window.
  private var accepting = false
  /// The text field of the open window, while it is in a window.
  private(set) weak var field: SessionSearchTextField?
  /// The machine asked for the field: it takes the focus as soon as it is in a window.
  private var wantsField = false
  /// The focus moves from this receiver to the field: the resign on the way does not close the window.
  private var handingOver = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    isAccessibilityElement = false
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) unused") }

  /// Wires the view to the search window: the machine's keyboard effects come here, the keys go to the machine.
  func attach(to search: SessionSearch) {
    self.search = search
    onKey = { [weak search] key in search?.key(key) }
    onLost = { [weak search] in search?.cancel(.responderLost) }
    onFocusMoved = { [weak search] target in search?.focusMoved(target) }
    search.onTakeFocus = { [weak self] target in self?.take(target) ?? false }
    search.onReleaseFocus = { [weak self] restore in self?.release(restore: restore) }
    search.onHandOverFocus = { [weak self] in self?.handOver() }
  }

  override var canBecomeFirstResponder: Bool { accepting || holding }

  /// Takes the keyboard from the responder before the window: this receiver at once, then the field when `target` is
  /// the field (now, or as soon as the field is in a window). `false` = UIKit refused (no window).
  @discardableResult
  func take(_ target: SessionSearchFocus = .window) -> Bool {
    if !(isFirstResponder || field?.isFirstResponder == true) {
      let before = currentResponder()
      // Read before the focus moves: the lender's request ends with its focus.
      let lent = Self.lendsKeyboard(before)
      accepting = true
      defer { accepting = false }
      guard becomeFirstResponder() else { return false }
      if !holding { keep(previous: before === self || before === field ? nil : before, keyboard: lent) }
    }
    holding = true
    wantsField = target == .field
    if wantsField { focusField() }
    return true
  }

  /// Gives the keyboard up. `restore`: back to the responder from before the window — read only on the next turn of
  /// the main loop, so the key that closed the window does not reach it, and only if nobody took the keyboard
  /// meanwhile, the previous responder is still in a window and no drawer took it over (``handOver()``). A previous
  /// responder that went (freed, or out of the window) or takes no keys (a rename field in an open drawer, which the
  /// window's taking the keys ended) leaves them to the open drawer under the window
  /// (`InspectorDrawerKeyResponder.reclaim(in:)`).
  func release(restore: Bool) {
    let previous = self.previous
    let keyboard = previousKeyboard
    keep(previous: nil, keyboard: false)
    wantsField = false
    guard holding else { return }
    holding = false
    let window = self.window
    if isFirstResponder { _ = resignFirstResponder() }
    if let field, field.isFirstResponder { _ = field.resignFirstResponder() }
    guard restore, previous != nil || window != nil else { return }
    returning = previous
    let currentResponder = currentResponder
    DispatchQueue.main.async { [weak self] in
      if let self {
        guard self.returning === previous else { return }
        self.returning = nil
      }
      guard currentResponder() == nil else { return }
      if let previous, FirstResponder.standsInWindow(previous), Self.takeBack(previous, keyboard: keyboard) { return }
      if let window { InspectorDrawerKeyResponder.reclaim(in: window) }
    }
  }

  /// A command that closed the window opened a drawer over the screen: the give-back under way is called off, and the
  /// responder it was for goes to that drawer, without the focus in between.
  private func handOver() -> UIResponder? {
    defer { returning = nil }
    return returning
  }

  override func resignFirstResponder() -> Bool {
    let resigned = super.resignFirstResponder()
    if resigned, holding, !handingOver { lost() }
    return resigned
  }

  private func lost() {
    holding = false
    wantsField = false
    keep(previous: nil, keyboard: false)
    onLost()
  }

  /// The responder from before the window and whether its keyboard showed on its request.
  private func keep(previous: UIResponder?, keyboard: Bool) {
    self.previous = previous
    previousKeyboard = previous != nil && keyboard
  }

  private static func lendsKeyboard(_ responder: UIResponder?) -> Bool {
    (responder as? SessionSearchKeyboardLender)?.lendsKeyboard ?? false
  }

  /// The focus back to the responder from before the window, a lender with its keyboard as it was.
  private static func takeBack(_ responder: UIResponder, keyboard: Bool) -> Bool {
    guard let lender = responder as? SessionSearchKeyboardLender else { return responder.becomeFirstResponder() }
    return lender.takeFocusBack(keyboard: keyboard)
  }

  // MARK: - The field

  /// The field entered a window or left it. Entering, it takes the focus the machine asked for — on the next turn of
  /// the main loop, out of the SwiftUI pass that placed it.
  func fieldMoved(_ field: SessionSearchTextField) {
    guard field.window != nil else {
      if self.field === field { self.field = nil }
      return
    }
    self.field = field
    guard wantsField else { return }
    DispatchQueue.main.async { [weak self] in self?.focusField() }
  }

  private func focusField() {
    guard holding, wantsField, let field, field.window != nil, !field.isFirstResponder else { return }
    _ = field.becomeFirstResponder()
  }

  /// The field becomes the first responder through `become`, asked by the machine or by a tap; the receiver's resign
  /// on the way is a hand-over. A tap on the field of a window that held no focus takes it from the responder before.
  func fieldTakes(_ become: () -> Bool) -> Bool {
    let before = holding ? nil : currentResponder()
    let lent = Self.lendsKeyboard(before)
    handingOver = true
    let took = become()
    handingOver = false
    guard took else { return false }
    if !holding {
      keep(previous: before === self ? nil : before, keyboard: lent)
      holding = true
    }
    onFocusMoved(.field)
    return true
  }

  /// The field resigned while the window held the keyboard. Read on the next turn of the main loop, once UIKit has
  /// a new first responder: nobody (the on-screen keyboard's hide key) — this receiver holds the focus again and the
  /// window stays; somebody else — the window closes.
  func fieldResigned() {
    guard holding, !isFirstResponder else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.holding, !self.isFirstResponder, self.field?.isFirstResponder != true else { return }
      guard self.currentResponder() == nil, self.window != nil, self.becomeFirstResponder() else { return self.lost() }
      self.wantsField = false
      self.onFocusMoved(.window)
    }
  }

  // MARK: - Keys

  override var keyCommands: [UIKeyCommand]? { Self.commands }

  private static let commands = SessionSearchKeyTable.commands(#selector(SessionSearchKeyResponder.searchKey(_:)))

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(searchKey(_:)) { return holding }
    return super.canPerformAction(action, withSender: sender)
  }

  @objc func searchKey(_ sender: UIKeyCommand) {
    guard let key = SessionSearchKeyTable.key(sender, search: search) else { return }
    onKey(key)
  }

  // Other keys without Cmd do nothing and do not go up the chain; the window's keys (their key commands) and keys
  // with Cmd (menu shortcuts) go on.
  override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = passing(presses)
    if !passed.isEmpty { super.pressesBegan(passed, with: event) }
  }

  override func pressesChanged(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = passing(presses)
    if !passed.isEmpty { super.pressesChanged(passed, with: event) }
  }

  override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = passing(presses)
    if !passed.isEmpty { super.pressesEnded(passed, with: event) }
  }

  override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
    let passed = passing(presses)
    if !passed.isEmpty { super.pressesCancelled(passed, with: event) }
  }

  /// UIKit matches the key commands while the press goes up the chain through `super.pressesBegan`, so the window's
  /// own keys must go on too (dropping them killed the arrows and Return on the device and in XCUITest).
  private func passing(_ presses: Set<UIPress>) -> Set<UIPress> {
    guard holding else { return presses }
    return presses.filter { press in
      guard let key = press.key else { return false }
      return key.modifierFlags.contains(.command) || SessionSearchKeyTable.contains(key)
    }
  }
}
#endif

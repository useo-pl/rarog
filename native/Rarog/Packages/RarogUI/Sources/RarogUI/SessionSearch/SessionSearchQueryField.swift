#if os(iOS)
import SwiftUI
import UIKit

// The text field at the top of the session search window. A `UITextField`, not SwiftUI's field: the window's keys
// (the table in `SessionSearchKeyTable`) must win over the field's own Return, Tab and arrows, the field must step
// aside while a character is being composed, and the focus moves through the window's key receiver
// (`SessionSearchKeyResponder`), which owns it. Owner: shortcuts.

/// The field in the window, with the text of the machine's query.
struct SessionSearchQueryField: UIViewRepresentable {
  let search: SessionSearch
  let link: SessionSearchFocusLink
  /// The machine's query: a clear by Esc or Tab comes from outside; typing does not echo back.
  let text: String

  func makeUIView(context: Context) -> SessionSearchTextField {
    let field = SessionSearchTextField()
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    field.attach(search: search, receiver: link.receiver)
    return field
  }

  func updateUIView(_ field: SessionSearchTextField, context: Context) {
    field.attach(search: search, receiver: link.receiver)
    field.show(text)
  }
}

/// The field: typing filters at once; the window's keys go to the machine; no autocorrection, capitals, suggestions or
/// spell check (names of sessions, projects and branches). While a character is being composed (`markedTextRange`),
/// Return, Esc, Tab and the arrows belong to the composition.
final class SessionSearchTextField: UITextField, UITextFieldDelegate {
  private weak var search: SessionSearch?
  private weak var receiver: SessionSearchKeyResponder?

  override init(frame: CGRect) {
    super.init(frame: frame)
    delegate = self
    font = TextStyleScaling.font(.body, category: TextScale.shared.effective)
    adjustsFontForContentSizeCategory = !TextStyleScaling.isFlat
    textColor = Palette.text
    tintColor = Palette.accent
    attributedPlaceholder = NSAttributedString(
      string: UICopy.searchPlaceholder, attributes: [.foregroundColor: Palette.muted])
    returnKeyType = .go
    autocorrectionType = .no
    autocapitalizationType = .none
    spellCheckingType = .no
    inlinePredictionType = .no
    smartQuotesType = .no
    smartDashesType = .no
    smartInsertDeleteType = .no
    clearButtonMode = .never
    accessibilityIdentifier = "search.field"
    accessibilityLabel = UICopy.searchPlaceholder
    addTarget(self, action: #selector(textEdited), for: .editingChanged)
    Fonts.follow(self, scale: .shared) { [weak self] in
      guard let self, TextStyleScaling.isFlat else { return }
      self.font = TextStyleScaling.font(.body, category: TextScale.shared.effective)
      self.invalidateIntrinsicContentSize()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  func attach(search: SessionSearch, receiver: SessionSearchKeyResponder?) {
    self.search = search
    if self.receiver !== receiver {
      self.receiver = receiver
      if window != nil { receiver?.fieldMoved(self) }
    }
  }

  /// The machine's query on screen; the caret stays where typing put it when the text is the same.
  func show(_ query: String) {
    if (text ?? "") != query, markedTextRange == nil { text = query }
  }

  override func didMoveToWindow() {
    super.didMoveToWindow()
    receiver?.fieldMoved(self)
  }

  // MARK: - Focus

  override func becomeFirstResponder() -> Bool {
    guard let receiver else { return super.becomeFirstResponder() }
    return receiver.fieldTakes { super.becomeFirstResponder() }
  }

  override func resignFirstResponder() -> Bool {
    let resigned = super.resignFirstResponder()
    if resigned { receiver?.fieldResigned() }
    return resigned
  }

  // MARK: - Keys

  override var keyCommands: [UIKeyCommand]? { Self.commands }

  private static let commands = SessionSearchKeyTable.commands(#selector(SessionSearchTextField.searchKey(_:)))

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(searchKey(_:)) { return markedTextRange == nil && search?.windowShown == true }
    return super.canPerformAction(action, withSender: sender)
  }

  @objc func searchKey(_ sender: UIKeyCommand) {
    guard let key = SessionSearchKeyTable.key(sender, search: search) else { return }
    press(key)
  }

  private func press(_ key: SessionSearchKey) {
    guard let search else { return }
    search.key(key)
    // Esc on a text and Tab clear the query: the field shows it at once, without waiting for SwiftUI.
    show(search.machine.query.text)
  }

  /// Backspace in a field that was already empty drops the scope; a Backspace that deletes text is a query change.
  override func deleteBackward() {
    let empty = (text ?? "").isEmpty && markedTextRange == nil
    super.deleteBackward()
    if empty { press(.backspace) }
  }

  /// The text changed (`.editingChanged`): the rows filter at once.
  @objc func textEdited() {
    search?.queryChanged(text ?? "")
  }

  /// Return of the on-screen keyboard (a hardware Return is a key command above); during a composition it belongs
  /// to the composition.
  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    if markedTextRange == nil { press(.confirm) }
    return false
  }

  /// Tab of the on-screen keyboard comes as text: it scopes the window like the hardware Tab and types nothing.
  func textField(
    _ textField: UITextField, shouldChangeCharactersIn range: NSRange, replacementString string: String
  ) -> Bool {
    guard string == "\t" else { return true }
    press(.scope)
    return false
  }
}
#endif

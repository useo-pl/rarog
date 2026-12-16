#if os(iOS)
import RarogCore
import UIKit

/// Pole wiadomości z klawiszami sprzętowymi: Enter z klawiatury SPRZĘTOWEJ wysyła,
/// Shift+Enter i Cmd+Enter łamią linię. `UIKeyCommand` dostaje wyłącznie klawisze sprzętowe —
/// Return klawiatury ekranowej wstawia nową linię, bo kciuk na szkle wysyłałby pół promptu.
/// Rozstrzyga więc obecność klawiatury ekranowej, nie typ urządzenia, a pasek
/// skrótów iPadOS przy Magic Keyboard nie jest klawiaturą ekranową. W trakcie składania znaku
/// (IME, dyktowanie) Enter należy do edytora; pole tylko do odczytu nie wysyła.
final class ComposerTextView: UITextView {
  var onHardwareReturn: (() -> Void)?
  /// Wklejenie: elementy schowka, które są załącznikami (zdjęcie, plik). `true` = obsłużone.
  var onPasteAttachments: (([NSItemProvider]) -> Bool)?
  /// Szerokość pola zmieniła się (pierwszy układ, obrót) — wysokość trzeba policzyć od nowa.
  var onWidthChange: (() -> Void)?
  /// Esc z kursorem w polu (`SessionViewController+KeysInterrupt`): `canEscape` rozstrzyga, czy Esc
  /// należy do przerwania tury; bez niego Esc zostaje edytorowi i reszcie łańcucha.
  var canEscape: (() -> Bool)?
  var onEscape: (() -> Void)?
  /// Podpowiedzi komend nad polem: czy klawisz należy teraz do listy (↑/↓, Tab, Return) i jego
  /// wykonanie. Bez otwartej listy klawisze idą jak zawsze. Esc rozstrzyga `canEscape`/`onEscape` ekranu sesji.
  var suggestionTakes: ((CommandSuggestions.Key) -> Bool)?
  var onSuggestionKey: ((CommandSuggestions.Key) -> Void)?
  /// ↑ on an empty field takes the queue back (`SessionViewController+QueueTakeBack`), as in Claude Code: whether the
  /// screen has a queue to take now, and the take-back. An open suggestion list keeps ↑ first.
  var canTakeBackQueue: (() -> Bool)?
  var onTakeBackQueue: (() -> Void)?
  /// Something over the screen holds the keyboard (a drawer, the list's or the right panel's, `+KeysInterrupt`): the
  /// field takes no focus until it lets go. Every focus from code passes here, so none of them (the entry's, a queue
  /// take-back's, a blank send's, a card's key) puts the caret into the covered field, and the keys that reach the
  /// field anyway act on nothing: Return sends nothing and Shift/Cmd+Return adds no line (both stay the field's, so
  /// the text editor never gets them), ↑ takes no queue back, ↑, ↓ and Tab leave the suggestion list alone (they
  /// are not the field's then and go on as with no list), and Cut and Paste (Cmd+X, Cmd+V, the edit menu) change
  /// nothing in the hidden draft.
  var focusHeld: (() -> Bool)?

  override var canBecomeFirstResponder: Bool {
    super.canBecomeFirstResponder && !(focusHeld?() ?? false)
  }

  override var bounds: CGRect {
    didSet {
      if oldValue.width != bounds.width { onWidthChange?() }
    }
  }

  /// A disabled field adds „wyłączone” for VoiceOver only in the getter; UIKit computes the other traits.
  /// Setting `textView.accessibilityTraits` would replace them with a fixed value, and on iOS 27 XCUITest then
  /// does not see the keyboard focus in the field (UI tests with `typeText` in `composer.field`, e.g.
  /// `FlowUITests.testLoginListTranscriptSendEcho`).
  override var accessibilityTraits: UIAccessibilityTraits {
    get { isEditable ? super.accessibilityTraits : super.accessibilityTraits.union(.notEnabled) }
    set { super.accessibilityTraits = newValue }
  }

  override var keyCommands: [UIKeyCommand]? {
    let send = UIKeyCommand(title: UICopy.send, action: #selector(hardwareReturn), input: "\r")
    send.wantsPriorityOverSystemBehavior = true
    // Przytrzymany Return, który wstawił podpowiedź komendy, nie wysyła jej powtórzeniem: powtórzenie szuka
    // skrótu od nowa, a po wstawieniu lista jest już zamknięta, więc trafiłoby w wysyłkę.
    send.repeatBehavior = .nonRepeatable
    let shift = UIKeyCommand(title: UICopy.newLineCommand, action: #selector(lineBreak), input: "\r", modifierFlags: .shift)
    shift.wantsPriorityOverSystemBehavior = true
    let command = UIKeyCommand(action: #selector(lineBreak), input: "\r", modifierFlags: .command)
    command.wantsPriorityOverSystemBehavior = true
    let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapeKey))
    escape.wantsPriorityOverSystemBehavior = true
    // Przytrzymany Esc, który zamknął okno nad ekranem (okno powłoki, arkusz), nie przerywa tury pod nim.
    escape.repeatBehavior = .nonRepeatable
    // Podpowiedzi komend: bez otwartej listy `canPerformAction` mówi „nie”, a klawisz idzie dalej — kursor,
    // Tab na kartę decyzji — jak przed listą.
    let up = UIKeyCommand(input: UIKeyCommand.inputUpArrow, modifierFlags: [], action: #selector(suggestionUp))
    up.wantsPriorityOverSystemBehavior = true
    let down = UIKeyCommand(input: UIKeyCommand.inputDownArrow, modifierFlags: [], action: #selector(suggestionDown))
    down.wantsPriorityOverSystemBehavior = true
    let tab = UIKeyCommand(input: "\t", modifierFlags: [], action: #selector(suggestionTab))
    tab.wantsPriorityOverSystemBehavior = true
    tab.repeatBehavior = .nonRepeatable
    return [send, shift, command, escape, up, down, tab]
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if held, action == #selector(cut(_:)) || action == #selector(paste(_:)) { return false }
    if action == #selector(hardwareReturn) { return isEditable && markedTextRange == nil }
    if action == #selector(lineBreak) { return isEditable && markedTextRange == nil }
    if action == #selector(escapeKey) { return markedTextRange == nil && (canEscape?() ?? false) }
    if action == #selector(suggestionUp), !(suggestionTakes?(.up) ?? false) {
      return !held && isEditable && markedTextRange == nil && takesBackQueue
    }
    if let key = Self.suggestionKeys[action] {
      return !held && isEditable && markedTextRange == nil && (suggestionTakes?(key) ?? false)
    }
    // Zdjęcie i plik w schowku też da się wkleić (Cmd+V, menu) — sama obecność elementów, bez
    // czytania treści (odczyt treści przy sprawdzaniu pytałby człowieka o zgodę na schowek).
    if action == #selector(paste(_:)), isEditable, UIPasteboard.general.numberOfItems > 0 { return true }
    return super.canPerformAction(action, withSender: sender)
  }

  /// Wklejenie: zdjęcia i pliki trafiają do paska nad polem, a kursor zostaje w polu.
  /// Schowek z tekstem i adresem naraz wkleja TEKST: kod wyglądający jak URL wkleiłby
  /// się z `%20`.
  override func paste(_ sender: Any?) {
    let pasteboard = UIPasteboard.general
    if let onPasteAttachments, onPasteAttachments(pasteboard.itemProviders) { return }
    if pasteboard.hasStrings, pasteboard.hasURLs, let text = pasteboard.string {
      pasteText(text)
      return
    }
    super.paste(sender)
  }

  /// The text of a pasteboard with text and an address together, in place of the selection. A method of its own:
  /// the UIKit test host may not read the pasteboard.
  func pasteText(_ text: String) {
    insertFromCode(text)
  }

  /// Paste of the pasteboard's items (the floating row's Paste), by the rules of ``paste(_:)``: attachments go to the strip; otherwise the text, before an
  /// address, which goes in as text only without any; at the caret as it stands when the item has loaded. An item
  /// that fails to load (the paste denied) changes nothing.
  func pasteItems(_ itemProviders: [NSItemProvider]) {
    if let onPasteAttachments, onPasteAttachments(itemProviders) { return }
    if let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: String.self) }) {
      _ = provider.loadObject(ofClass: String.self) { [weak self] text, _ in
        guard let text else { return }
        Task { @MainActor in self?.pasteText(text) }
      }
    } else if let provider = itemProviders.first(where: { $0.canLoadObject(ofClass: URL.self) }) {
      _ = provider.loadObject(ofClass: URL.self) { [weak self] url, _ in
        guard let text = url?.absoluteString else { return }
        Task { @MainActor in self?.pasteText(text) }
      }
    }
  }

  /// The floating row's Delete: what Backspace removes (the selection, else the character before the caret, a whole
  /// emoji or flag), reported to the delegate first like ``insertFromCode(_:)`` and removed through
  /// `deleteBackward()`, so the field's undo takes it back.
  func deleteFromCode() {
    guard isEditable else { return }
    let current = (text ?? "") as NSString
    var range = selectedRange
    if let marked = markedTextRange {
      range = NSRange(
        location: offset(from: beginningOfDocument, to: marked.start), length: offset(from: marked.start, to: marked.end))
    }
    if range.length == 0 {
      guard range.location > 0, range.location <= current.length else { return }
      range = current.rangeOfComposedCharacterSequence(at: range.location - 1)
    }
    guard delegate?.textView?(self, shouldChangeTextIn: range, replacementText: "") ?? true else { return }
    deleteBackward()
  }

  /// An edit the field's own code makes (the paste above, Shift+Return, the floating row's Enter, a picked command):
  /// `text` in place of the composed character (IME) or the selection, reported to the delegate first
  /// (`shouldChangeTextIn`) like an edit from the keyboard. `insertText` from code does not ask the delegate, and the
  /// voice conversation follows its prompt by the reported range (`ComposerView.lastEdit`).
  func insertFromCode(_ text: String) {
    var range = selectedRange
    if let marked = markedTextRange {
      range = NSRange(
        location: offset(from: beginningOfDocument, to: marked.start), length: offset(from: marked.start, to: marked.end))
    }
    guard delegate?.textView?(self, shouldChangeTextIn: range, replacementText: text) ?? true else { return }
    insertText(text)
  }

  /// Return z otwartą listą podpowiedzi wstawia zaznaczoną komendę; drugi Return (lista już zamknięta) wysyła.
  /// Under a drawer that holds the keyboard (``focusHeld``) the key is swallowed: no send, and no new line in the
  /// hidden draft.
  @objc private func hardwareReturn() {
    guard !held else { return }
    if markedTextRange == nil, suggestionTakes?(.enter) == true {
      onSuggestionKey?(.enter)
      return
    }
    onHardwareReturn?()
  }

  private static let suggestionKeys: [Selector: CommandSuggestions.Key] = [
    #selector(suggestionUp): .up, #selector(suggestionDown): .down, #selector(suggestionTab): .tab,
  ]

  /// A drawer over the screen holds the keyboard (``focusHeld``): the field's keys act on nothing.
  private var held: Bool { focusHeld?() == true }

  /// ↑ belongs to an open suggestion list first; otherwise, on an empty field with a queue, it takes the queue back.
  @objc private func suggestionUp() {
    guard !held else { return }
    if suggestionTakes?(.up) ?? false {
      onSuggestionKey?(.up)
    } else if takesBackQueue {
      onTakeBackQueue?()
    }
  }

  /// An empty field (no text, nothing being composed) and a queue the screen can take back.
  private var takesBackQueue: Bool {
    (text ?? "").isEmpty && markedTextRange == nil && (canTakeBackQueue?() ?? false)
  }
  @objc private func suggestionDown() {
    guard !held else { return }
    onSuggestionKey?(.down)
  }
  @objc private func suggestionTab() {
    guard !held else { return }
    onSuggestionKey?(.tab)
  }

  @objc private func lineBreak() {
    guard !held else { return }
    insertFromCode("\n")
  }

  @objc private func escapeKey() {
    onEscape?()
  }

  /// Zapis całego tekstu z kodu (wysyłka, odmowa, Esc, dyktowanie). Opróżnienie pola, które ma fokus, idzie
  /// drogą Backspace'a: zaznaczenie wszystkiego i `deleteBackward()`, nie przypisanie `text`. Programowe
  /// wyczyszczenie sfokusowanego pola każe UIKit przeliczyć kontekst klawiatury i na iPadOS 26+ z klawiaturą
  /// sprzętową wystawia pod polem pigułkę „PL EN + mikrofon”; edycja jak klawiszem
  /// jej nie daje. Skutek uboczny: Cmd+Z po wysyłce oddaje wysłany tekst. W trakcie składania znaku (IME)
  /// i bez fokusu — zwykłe przypisanie.
  func replace(all newValue: String) {
    let current = text ?? ""
    if newValue.isEmpty, !current.isEmpty, isFirstResponder, isEditable, markedTextRange == nil,
      let all = textRange(from: beginningOfDocument, to: endOfDocument) {
      selectedTextRange = all
      deleteBackward()
      if (text ?? "").isEmpty { return }
    }
    text = newValue
  }
}
#endif

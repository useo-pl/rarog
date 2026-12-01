#if os(iOS)
import RarogCore
import SwiftUI
import UIKit

// The controls of the Files section of the right panel: what All | Changed and the file search field get, and the
// field with its `.*` and clear buttons. The search itself runs in `FileSearchRunner`; the rules are `Model/FileSearch.swift`.
// Owner: session files (native app).

/// What the controls under the Files header show and do.
@MainActor
struct InspectorFilesControls {
  /// The toggle's choice; `nil` = no toggle (the fallback tree has only changes anyway).
  var mode: FileTreeMode?
  var setMode: (FileTreeMode) -> Void
  /// The search field stands.
  var searchShown: Bool
  var text: String
  var setText: (String) -> Void
  var regex: Bool
  var setRegex: (Bool) -> Void
  /// Esc in an EMPTY field goes on to the container (the phone sheet closes); `false` = the field keeps it and does
  /// nothing, so it never reaches the session screen.
  var emptyEscapeGoesOn: Bool
  /// Try Again after the file list failed.
  var retry: () -> Void

  /// No toggle and no field.
  static let hidden = InspectorFilesControls(
    mode: nil, setMode: { _ in }, searchShown: false, text: "", setText: { _ in }, regex: false, setRegex: { _ in },
    emptyEscapeGoesOn: false, retry: {})
}

/// The search field: a `ctl` capsule of the small control size with a magnifier, the text, "×" while there is text,
/// and `.*` (a regular expression, lit when on). The two buttons are circles as tall as the capsule.
struct InspectorFilesSearchField: View {
  let controls: InspectorFilesControls

  /// The capsule's ground: a control at rest in the box.
  static var fill: UIColor { ControlGround.box.rest }
  /// The placeholder and the magnifier.
  static var placeholderInk: UIColor { Palette.muted }

  var body: some View {
    HStack(spacing: 2) {
      Image(systemName: "magnifyingglass")
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: Self.placeholderInk))
        .padding(.leading, 12)
        .padding(.trailing, 4)
        .accessibilityHidden(true)
      FileSearchTextField(
        text: controls.text, setText: controls.setText, emptyEscapeGoesOn: controls.emptyEscapeGoesOn)
        .frame(maxWidth: .infinity)
      if !controls.text.isEmpty {
        button(symbol: "xmark.circle.fill", ink: Palette.muted) { controls.setText("") }
          .accessibilityLabel(UICopy.inspectorFilesSearchClear)
          .accessibilityIdentifier("inspector.files.searchClear")
      }
      Button { controls.setRegex(!controls.regex) } label: {
        Text(".*")
          .appFont(.footnote.monospaced().weight(.semibold))
          .foregroundStyle(Color(uiColor: controls.regex ? Palette.accent : Palette.muted))
          .frame(width: FileSearchFieldMetrics.button, height: FileSearchFieldMetrics.button)
          .background(controls.regex ? Color(uiColor: Palette.accent).opacity(0.14) : .clear, in: Circle())
          .contentShape(Circle())
          .rarogHover(.fill, in: Circle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(UICopy.inspectorFilesSearchRegex)
      .accessibilityAddTraits(controls.regex ? .isSelected : [])
      .accessibilityIdentifier("inspector.files.searchRegex")
    }
    .frame(minHeight: FileSearchFieldMetrics.height)
    .background(Capsule().fill(Color(uiColor: Self.fill)))
  }

  private func button(symbol: String, ink: UIColor, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol)
        .appFont(.footnote)
        .foregroundStyle(Color(uiColor: ink))
        .frame(width: FileSearchFieldMetrics.button, height: FileSearchFieldMetrics.button)
        .contentShape(Circle())
        .rarogHover(.fill, in: Circle())
    }
    .buttonStyle(.plain)
  }
}

private enum FileSearchFieldMetrics {
  /// The field's height at the default text size: the small control.
  static let height: CGFloat = ControlMetrics.Icon.small
  /// The clear and `.*` circles, as tall as the field.
  static let button: CGFloat = ControlMetrics.Icon.small
}

/// `UITextField` behind the search field: SwiftUI's field cannot take Esc before the key commands above it (the phone
/// sheet closes on Esc), so the field offers its own.
private struct FileSearchTextField: UIViewRepresentable {
  let text: String
  let setText: (String) -> Void
  let emptyEscapeGoesOn: Bool

  func makeUIView(context: Context) -> FileSearchTextFieldView {
    let field = FileSearchTextFieldView()
    field.setContentHuggingPriority(.defaultLow, for: .horizontal)
    field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return field
  }

  func updateUIView(_ field: FileSearchTextFieldView, context: Context) {
    field.onChange = setText
    field.emptyEscapeGoesOn = emptyEscapeGoesOn
    // A clear by "×" or a text kept for the session comes from outside; typing does not echo back.
    if field.text != text { field.text = text }
  }
}

/// The field: no autocorrection or capitals (paths), Return ends the editing, and Esc from a hardware keyboard clears
/// a non-empty field and does nothing else. An empty field keeps Esc in the panel column and lets it go on in the
/// phone sheet. While a character is being composed, Esc belongs to the editor.
final class FileSearchTextFieldView: UITextField, UITextFieldDelegate {
  var onChange: ((String) -> Void)?
  var emptyEscapeGoesOn = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    delegate = self
    font = TextStyleScaling.font(.footnote, category: TextScale.shared.effective, design: .monospaced)
    adjustsFontForContentSizeCategory = !TextStyleScaling.isFlat
    textColor = Palette.text
    tintColor = Palette.accent
    attributedPlaceholder = NSAttributedString(
      string: UICopy.inspectorFilesSearchPlaceholder,
      attributes: [.foregroundColor: InspectorFilesSearchField.placeholderInk])
    returnKeyType = .search
    autocorrectionType = .no
    autocapitalizationType = .none
    spellCheckingType = .no
    smartQuotesType = .no
    smartDashesType = .no
    smartInsertDeleteType = .no
    clearButtonMode = .never
    accessibilityIdentifier = "inspector.files.search"
    accessibilityLabel = UICopy.inspectorFilesSearchPlaceholder
    addTarget(self, action: #selector(edited), for: .editingChanged)
    Fonts.follow(self, scale: .shared) { [weak self] in
      guard let self, TextStyleScaling.isFlat else { return }
      self.font = TextStyleScaling.font(.footnote, category: TextScale.shared.effective, design: .monospaced)
      self.invalidateIntrinsicContentSize()
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

  /// Esc with priority over the system, as in the message field.
  override var keyCommands: [UIKeyCommand]? {
    let escape = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escapeKey))
    escape.wantsPriorityOverSystemBehavior = true
    escape.repeatBehavior = .nonRepeatable
    return [escape]
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(escapeKey) {
      guard markedTextRange == nil else { return false }
      return !(text ?? "").isEmpty || !emptyEscapeGoesOn
    }
    return super.canPerformAction(action, withSender: sender)
  }

  @objc private func escapeKey() {
    guard !(text ?? "").isEmpty else { return }
    // A second quick Esc after the clear does not interrupt the turn either.
    EscapeGrace.closedByEscape()
    text = ""
    edited()
  }

  @objc private func edited() {
    onChange?(text ?? "")
  }

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    resignFirstResponder()
    return false
  }
}
#endif

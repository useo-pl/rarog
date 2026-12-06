#if os(iOS)
import UIKit
import UniformTypeIdentifiers

/// The floating row of the message field under the dictation-first rule (`DictationFirstPolicy`): three 44 pt buttons
/// over the card's trailing corner, with the keyboard down as with it up. Paste is the system paste control, Delete
/// removes what Backspace would and repeats while held, Keyboard shows and hides the system keyboard (filled blue
/// while it shows). While the command suggestions show, only Keyboard stays. `ComposerView+FloatingRow` places the row
/// and decides when it shows. Owner: message field.
final class ComposerFloatingRow: UIView {
  /// The system paste control: tapping it pastes without asking for the pasteboard. Its target routes what it
  /// pastes like the field's own paste (``ComposerPasteTarget``).
  let paste: UIPasteControl
  let delete = DeleteKey(type: .system)
  let keyboard = UIButton(type: .system)
  let pasteTarget = ComposerPasteTarget()
  /// Delete, once per press and then repeated while the finger stays on it.
  var onDelete: (() -> Void)?
  var onKeyboard: (() -> Void)?

  /// The side of each button: the touch target.
  static let side: CGFloat = 44
  static let spacing: CGFloat = 8
  /// The gap between the row and the card under it.
  static let gap: CGFloat = 8
  /// Held Delete: the first repeat comes after `repeatDelay`, the next ones every `repeatInterval`, like Backspace on
  /// the system keyboard. Tests shorten them.
  var repeatDelay: TimeInterval = 0.5
  var repeatInterval: TimeInterval = 0.1
  private var repeatTimer: Timer?
  private let stack = UIStackView()

  override init(frame: CGRect) {
    let config = UIPasteControl.Configuration()
    config.displayMode = .iconOnly
    config.cornerStyle = .capsule
    paste = UIPasteControl(configuration: config)
    super.init(frame: frame)
    paste.target = pasteTarget
    paste.accessibilityIdentifier = "composer.floating.paste"
    buildDelete()
    buildKeyboard()
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = Self.spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    for item in [paste, delete, keyboard] as [UIView] {
      item.translatesAutoresizingMaskIntoConstraints = false
      stack.addArrangedSubview(item)
      // Below required: a hidden arranged item gets the stack's own required zero width, so the suggestions'
      // hiding of Paste and Delete never breaks a constraint.
      let width = item.widthAnchor.constraint(equalToConstant: Self.side)
      width.priority = .required - 1
      NSLayoutConstraint.activate([width, item.heightAnchor.constraint(equalToConstant: Self.side)])
    }
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: topAnchor),
      stack.bottomAnchor.constraint(equalTo: bottomAnchor),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
    NotificationCenter.default.addObserver(
      self, selector: #selector(stopRepeat), name: UIApplication.willResignActiveNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  /// The row passes on every touch outside its visible buttons: it stands over the transcript.
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    stack.arrangedSubviews.contains { item in
      !item.isHidden && item.point(inside: convert(point, to: item), with: event)
    }
  }

  /// With the command suggestions showing only Keyboard stays.
  func show(suggestions: Bool) {
    for item in [paste, delete] as [UIView] where item.isHidden != suggestions {
      item.isHidden = suggestions
    }
    if suggestions { stopRepeat() }
  }

  /// Keyboard names what it does and is filled blue while the system keyboard shows.
  func showKeyboard(shown: Bool) {
    let symbol = shown ? "keyboard.chevron.compact.down" : "keyboard"
    var config: UIButton.Configuration = shown ? .prominentGlass() : .glass()
    config.image = UIImage(systemName: symbol)
    config.preferredSymbolConfigurationForImage = Self.symbol
    config.cornerStyle = .capsule
    config.contentInsets = .zero
    if shown {
      config.baseBackgroundColor = Palette.new
      config.baseForegroundColor = Palette.onState
    }
    keyboard.configuration = config
    keyboard.accessibilityLabel = shown ? UICopy.hideKeyboard : UICopy.showKeyboard
    keyboard.accessibilityTraits = shown ? [.button, .selected] : .button
  }

  override var isHidden: Bool {
    didSet { if isHidden { stopRepeat() } }
  }

  override func willMove(toWindow newWindow: UIWindow?) {
    super.willMove(toWindow: newWindow)
    if newWindow == nil { stopRepeat() }
  }

  /// Delete is repeating now (a finger holds it).
  var repeating: Bool { repeatTimer != nil }

  private static let symbol = UIImage.SymbolConfiguration(pointSize: 17, weight: .medium)

  private func buildDelete() {
    var config = UIButton.Configuration.glass()
    config.image = UIImage(systemName: "delete.left")
    config.preferredSymbolConfigurationForImage = Self.symbol
    config.cornerStyle = .capsule
    config.contentInsets = .zero
    delete.configuration = config
    delete.accessibilityLabel = UICopy.deleteBackward
    delete.accessibilityIdentifier = "composer.floating.delete"
    // A press deletes at once and starts the repeat; any end of the touch stops it.
    delete.addAction(UIAction { [weak self] _ in self?.pressDelete() }, for: .touchDown)
    delete.onActivate = { [weak self] in self?.onDelete?() }
    for event in [UIControl.Event.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit] {
      delete.addAction(UIAction { [weak self] _ in self?.stopRepeat() }, for: event)
    }
  }

  private func buildKeyboard() {
    keyboard.accessibilityIdentifier = "composer.floating.keyboard"
    keyboard.addAction(UIAction { [weak self] _ in self?.onKeyboard?() }, for: .primaryActionTriggered)
    showKeyboard(shown: false)
  }

  private func pressDelete() {
    stopRepeat()
    onDelete?()
    let timer = Timer(timeInterval: repeatDelay, repeats: false) { [weak self] _ in
      MainActor.assumeIsolated { self?.startRepeat() }
    }
    RunLoop.main.add(timer, forMode: .common)
    repeatTimer = timer
  }

  private func startRepeat() {
    guard window != nil, !isHidden, !delete.isHidden else {
      stopRepeat()
      return
    }
    onDelete?()
    let timer = Timer(timeInterval: repeatInterval, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.repeatTick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    repeatTimer = timer
  }

  private func repeatTick() {
    guard window != nil, !isHidden, !delete.isHidden else {
      stopRepeat()
      return
    }
    onDelete?()
  }

  @objc func stopRepeat() {
    repeatTimer?.invalidate()
    repeatTimer = nil
  }
}

/// Delete in the floating row. VoiceOver activates it without a touch: one delete, no repeat.
final class DeleteKey: UIButton {
  var onActivate: (() -> Void)?

  override func accessibilityActivate() -> Bool {
    onActivate?()
    return true
  }
}

/// The paste control's target: the control asks it whether the pasteboard holds something the field takes and hands
/// it the pasteboard's items on a tap. The control never calls the field's `paste(_:)`, so the items go the field's
/// paste way through ``onPaste`` (`ComposerTextView.pasteItems(_:)`): attachments to the strip, text before an
/// address. A target of its own, not the text view: the text view keeps UIKit's paste and drop untouched elsewhere
/// (the iPad, the edit menu). Owner: message field.
final class ComposerPasteTarget: NSObject, UIPasteConfigurationSupporting {
  var pasteConfiguration: UIPasteConfiguration? = UIPasteConfiguration(
    acceptableTypeIdentifiers: [UTType.text, .url, .data, .package].map(\.identifier))
  var onPaste: (([NSItemProvider]) -> Void)?
  /// Whether the field takes text now.
  var accepting: () -> Bool = { false }

  /// Types only, never the content: reading it would ask the person for the pasteboard. Not the field's state: the
  /// control asks again only when the pasteboard changes, so a field that starts taking text later would keep a grey
  /// Paste; the row hides while the field takes none, and ``paste(_:)`` checks again.
  @objc(canPasteItemProviders:)
  func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
    itemProviders.contains(where: ComposerTextView.takesPaste)
  }

  @objc(pasteItemProviders:)
  func paste(_ itemProviders: [NSItemProvider]) {
    guard accepting() else { return }
    onPaste?(itemProviders)
  }
}
#endif

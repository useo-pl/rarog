#if os(iOS)
import UIKit

/// The floating row of the message field under the dictation-first rule (`DictationFirstPolicy`): five buttons over
/// the card's trailing corner, with the keyboard down as with it up, each a ``circle`` wide filled circle in the
/// field's control look (`RoundIconLook` on the card's ground, like the paperclip and the microphone) inside a 44 pt
/// touch target. Search opens the session search over every project (only while the screen gives it an action),
/// Paste reads the pasteboard on a tap (iOS may ask the person first) and hands it to the field's paste,
/// Delete removes what Backspace would and repeats while held, Enter inserts a line break (it never sends), Keyboard
/// shows and hides the system keyboard (filled blue while it shows). While the command suggestions show, only Keyboard
/// stays. At the row's leading side, on the buttons' height, stands the field's status pill (`ComposerStatusPill`).
/// `ComposerView+FloatingRow` places the row and decides when it shows. Owner: message field.
final class ComposerFloatingRow: UIView {
  let search = UIButton(type: .system)
  let paste = UIButton(type: .system)
  let delete = DeleteKey(type: .system)
  let enter = UIButton(type: .system)
  let keyboard = UIButton(type: .system)
  /// The field's status line beside the buttons (`ComposerStatusPill`); over them while it is wide.
  let pill = ComposerStatusPill()
  /// The row showed or hid (`ComposerView.placeFloatingRow`): the session screen moves the status line with it.
  var onShownChange: (() -> Void)?
  /// Search's action; `nil` = no search on this screen, and Search hides.
  var onSearch: (() -> Void)? {
    didSet { showSearch() }
  }
  var onPaste: (() -> Void)?
  /// What Paste pastes, read only on its tap: the system pasteboard's items (iOS may ask the person first); tests hand
  /// their own.
  var pasteboardItems: () -> [NSItemProvider] = { UIPasteboard.general.itemProviders }
  /// Delete, once per press and then repeated while the finger stays on it.
  var onDelete: (() -> Void)?
  var onEnter: (() -> Void)?
  var onKeyboard: (() -> Void)?

  /// The side of each button: the touch target.
  static let side: CGFloat = 44
  /// The visible circle inside each target.
  static let circle: CGFloat = 32
  /// The target's band around the circle.
  static let inset = (side - circle) / 2
  /// The circles stand as far apart as the control row's buttons (`ControlMetrics.Icon.fieldSpacing`), so the 44 pt
  /// targets overlap by the rest; the button on the right takes a touch in the overlap.
  static let spacing: CGFloat = ControlMetrics.Icon.fieldSpacing - 2 * inset
  /// The gap between the row and the card under it: the circles stand 8 pt over the card.
  static let gap: CGFloat = 8 - inset
  /// Held Delete: the first repeat comes after `repeatDelay`, the next ones every `repeatInterval`, like Backspace on
  /// the system keyboard. Tests shorten them.
  var repeatDelay: TimeInterval = 0.5
  var repeatInterval: TimeInterval = 0.1
  private var repeatTimer: Timer?
  private let stack = UIStackView()
  /// The command suggestions show: only Keyboard stays.
  private var suggestions = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    buildSearch()
    buildPaste()
    buildDelete()
    buildEnter()
    buildKeyboard()
    stack.axis = .horizontal
    stack.alignment = .center
    stack.spacing = Self.spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    for item in [search, paste, delete, enter, keyboard] as [UIView] {
      item.translatesAutoresizingMaskIntoConstraints = false
      stack.addArrangedSubview(item)
      // Below required: a hidden arranged item gets the stack's own required zero width, so the suggestions'
      // hiding of Search, Paste, Delete and Enter never breaks a constraint.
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
    // Over the buttons, so a wide pill covers them; its width and its leading place come from the field's card
    // (`ComposerView+StatusPill`).
    pill.translatesAutoresizingMaskIntoConstraints = false
    addSubview(pill)
    pill.centerYAnchor.constraint(equalTo: stack.centerYAnchor).isActive = true
    pill.onExpansionChange = { [weak self] wide in
      if wide { self?.stopRepeat() }
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(stopRepeat), name: UIApplication.willResignActiveNotification, object: nil)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  /// The row passes on every touch outside its visible buttons and its shown status pill: it stands over the
  /// transcript. A wide pill covers the buttons, and only the pill takes a touch then; so does the pill still on
  /// screen while it narrows. A pill fading out takes none, and neither do the buttons under it.
  override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
    if pill.isVisible, pill.point(inside: convert(point, to: pill), with: event) { return pill.isShowing }
    if pill.expansion.isExpanded { return false }
    return stack.arrangedSubviews.contains { item in
      !item.isHidden && item.point(inside: convert(point, to: item), with: event)
    }
  }

  /// With the command suggestions showing only Keyboard stays.
  func show(suggestions: Bool) {
    self.suggestions = suggestions
    for item in [paste, delete, enter] as [UIView] where item.isHidden != suggestions {
      item.isHidden = suggestions
    }
    showSearch()
    if suggestions { stopRepeat() }
  }

  /// Search stands while it has an action and the command suggestions do not show.
  private func showSearch() {
    let hidden = onSearch == nil || suggestions
    if search.isHidden != hidden { search.isHidden = hidden }
  }

  /// Keyboard names what it does and is filled blue while the system keyboard shows.
  func showKeyboard(shown: Bool) {
    let symbol = shown ? "keyboard.chevron.compact.down" : "keyboard"
    style(keyboard, symbol: symbol, size: Self.keyboardSymbol, lit: shown)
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

  /// Two points under the control row's glyphs (paperclip 15 pt, keyboard 12 pt): at the control row's size the floating
  /// glyphs nearly filled their 32 pt circles. Keyboard stays smaller because the symbol is wider.
  private static let symbol = UIImage.SymbolConfiguration(pointSize: 13, weight: .medium)
  private static let keyboardSymbol = UIImage.SymbolConfiguration(pointSize: 11, weight: .medium)

  /// The field's control circle at rest or under the finger.
  private static func look(pressed: Bool, enabled: Bool) -> RoundIconLook {
    RoundIconLook.resolve(ground: .field, selected: false, hovered: false, pressed: pressed, enabled: enabled)
  }

  /// A ``circle`` wide filled circle centred in the button's 44 pt bounds; `lit` fills it blue with the state ink
  /// (Keyboard while the system keyboard shows).
  private func style(_ button: UIButton, symbol: String, size: UIImage.SymbolConfiguration, lit: Bool = false) {
    var config = UIButton.Configuration.plain()
    config.image = UIImage(systemName: symbol)
    config.preferredSymbolConfigurationForImage = size
    config.contentInsets = .zero
    config.cornerStyle = .fixed
    config.background.backgroundInsets = NSDirectionalEdgeInsets(
      top: Self.inset, leading: Self.inset, bottom: Self.inset, trailing: Self.inset)
    config.background.cornerRadius = Self.circle / 2
    button.configuration = config
    button.configurationUpdateHandler = { button in
      guard var config = button.configuration else { return }
      let look = Self.look(pressed: button.isHighlighted, enabled: button.isEnabled)
      config.baseForegroundColor = lit ? Palette.onState : look.ink
      config.background.backgroundColor = lit ? Palette.new : look.fill
      button.configuration = config
    }
    button.setNeedsUpdateConfiguration()
  }

  /// The magnifier of the other session search entries (the list's toolbar), with their label.
  private func buildSearch() {
    style(search, symbol: "magnifyingglass", size: Self.symbol)
    search.accessibilityLabel = UICopy.shortcutSearch
    search.accessibilityIdentifier = "composer.floating.search"
    search.addAction(UIAction { [weak self] _ in self?.onSearch?() }, for: .primaryActionTriggered)
    search.isHidden = true
  }

  /// The terminal key bar's Paste symbol, so the app has one Paste glyph.
  private func buildPaste() {
    style(paste, symbol: TerminalBarKey.paste.symbol, size: Self.symbol)
    paste.accessibilityLabel = UICopy.paste
    paste.accessibilityIdentifier = "composer.floating.paste"
    paste.addAction(UIAction { [weak self] _ in self?.onPaste?() }, for: .primaryActionTriggered)
  }

  private func buildDelete() {
    style(delete, symbol: "delete.left", size: Self.symbol)
    delete.accessibilityLabel = UICopy.deleteBackward
    delete.accessibilityIdentifier = "composer.floating.delete"
    // A press deletes at once and starts the repeat; any end of the touch stops it.
    delete.addAction(UIAction { [weak self] _ in self?.pressDelete() }, for: .touchDown)
    delete.onActivate = { [weak self] in self?.onDelete?() }
    for event in [UIControl.Event.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit] {
      delete.addAction(UIAction { [weak self] _ in self?.stopRepeat() }, for: event)
    }
  }

  /// A line break at the caret, never a send: Send has its own button.
  private func buildEnter() {
    style(enter, symbol: "return", size: Self.symbol)
    enter.accessibilityLabel = UICopy.newLine
    enter.accessibilityIdentifier = "composer.floating.enter"
    enter.addAction(UIAction { [weak self] _ in self?.onEnter?() }, for: .primaryActionTriggered)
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
#endif

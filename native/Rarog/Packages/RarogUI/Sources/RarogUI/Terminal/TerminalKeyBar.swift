import CoreGraphics
import Foundation

// The terminal key bar: the keys the on-screen keyboard lacks and without which there is no way out of vim. Enter
// and the pad toward the trailing edge, then Keyboard (hides and shows the on-screen keyboard), History last; the bar stands ONLY without a hardware keyboard (with a Magic
// Keyboard Copy, Paste and History are under Cmd+C/V/Y and in the nav bar's "⋯" menu). Modifiers are one-shot: a tap
// arms, a second disarms, and the first chunk sent disarms both. The part without UIKit (keys, bytes, modifiers,
// metrics) is tested on macOS (`TerminalKeyBarTests`). Owner: terminal.
//
// Treść terminala nie trafia tu nigdzie poza wywołującym: pasek nie loguje i nie zapisuje.

/// A key of the bar. The order is fixed on purpose: the exits on the leading side, the clipboard in the middle, Enter
/// and right after it the arrow pad, then Keyboard, History last. The finger learns the POSITION, not the glyph, so a new key never
/// moves the keys before it.
public enum TerminalBarKey: String, CaseIterable, Sendable {
  case esc, tab, ctrl, cmd, copy, paste, enter, pad, keyboard, history

  /// Bajty klawisza, który sam coś wysyła; `nil` = modyfikator albo akcja.
  public var bytes: String? {
    switch self {
    case .esc: "\u{1B}"
    case .tab: "\t"
    case .enter: "\r"
    case .ctrl, .cmd, .pad, .copy, .paste, .keyboard, .history: nil
    }
  }

  /// Ctrl i Cmd nic nie wysyłają — uzbrajają następny klawisz.
  public var isModifier: Bool { self == .ctrl || self == .cmd }

  /// Etykieta dla czytnika ekranu (ikona na pasku nie mówi nic).
  public var label: String {
    switch self {
    case .esc: UICopy.terminalKeyEsc
    case .tab: UICopy.terminalKeyTab
    case .enter: UICopy.terminalKeyEnter
    case .ctrl: UICopy.terminalKeyCtrl
    case .cmd: UICopy.terminalKeyCmd
    case .pad: UICopy.terminalKeyPad
    case .copy: UICopy.terminalCopy
    case .paste: UICopy.terminalPaste
    case .keyboard: UICopy.showKeyboard
    case .history: UICopy.terminalSelectOutput
    }
  }

  public var hint: String? {
    switch self {
    case .esc, .tab, .enter, .keyboard: nil
    case .ctrl: UICopy.terminalKeyCtrlHint
    case .cmd: UICopy.terminalKeyCmdHint
    case .pad: UICopy.terminalKeyPadHint
    case .copy: UICopy.terminalCopyHint
    case .paste: UICopy.terminalPasteHint
    case .history: UICopy.terminalHistoryHint
    }
  }

  /// Ikona SF Symbols (glify z klawiatury Apple).
  public var symbol: String {
    switch self {
    case .esc: "escape"
    case .tab: "arrow.right.to.line"
    case .enter: "return"
    case .ctrl: "control"
    case .cmd: "command"
    case .pad: "dpad"
    case .copy: "doc.on.doc"
    case .paste: "doc.on.clipboard"
    case .keyboard: "keyboard"
    case .history: "selection.pin.in.out"
    }
  }
}

/// Bajty modyfikatorów paska — lustro `ctrlChunk` i `metaChunk` z PWA (wektory w `TerminalKeyBarTests`).
public enum TerminalControlBytes {
  /// What the emulator sends on focus in and out to a program that asked for it (mode 1004).
  static let focusReports: Set<String> = ["\u{1B}[I", "\u{1B}[O"]

  /// Znak po Ctrl → znak sterujący (`c` → 0x03): klasyczne C0 dla liter i `@[\]^_`, spacja → NUL, `?` → DEL.
  /// Kombinacja, której nie ma (strzałka, wklejka, litera narodowa), wraca BEZ ZMIAN — udawany bajt sterujący
  /// zrobiłby w vimie coś, o co nikt nie prosił.
  public static func control(_ chunk: String) -> String {
    let scalars = chunk.unicodeScalars
    guard scalars.count == 1, let scalar = scalars.first else { return chunk }
    let value = scalar.value
    switch value {
    case 0x61...0x7A: return String(UnicodeScalar(UInt8(value - 0x60)))  // a–z
    case 0x40...0x5F: return String(UnicodeScalar(UInt8(value - 0x40)))  // @, A–Z, [ \ ] ^ _
    case 0x20: return "\u{00}"  // Ctrl+Spacja = NUL
    case 0x3F: return "\u{7F}"  // Ctrl+? = DEL
    default: return chunk
    }
  }

  /// Znak po Cmd → prefiks Meta (ESC + znak), konwencja „Option as Meta"; działa też na bajcie z Ctrl
  /// (ESC+C-x = M-C-x). Wejście dłuższe niż jeden znak (wklejka, dyktowanie) wraca bez zmian.
  public static func meta(_ chunk: String) -> String {
    chunk.unicodeScalars.count == 1 ? "\u{1B}" + chunk : chunk
  }
}

/// Uzbrojone modyfikatory paska: jednorazowe, bez blokady i bez przytrzymania (PWA `sendInput`).
public struct TerminalModifiers: Sendable, Equatable {
  public private(set) var ctrl = false
  public private(set) var cmd = false

  public init() {}

  public var isArmed: Bool { ctrl || cmd }

  /// Tap w Ctrl albo Cmd: uzbraja, drugi tap rozbraja. Zwraca stan po zmianie.
  @discardableResult
  public mutating func toggle(_ key: TerminalBarKey) -> Bool {
    switch key {
    case .ctrl:
      ctrl.toggle()
      return ctrl
    case .cmd:
      cmd.toggle()
      return cmd
    default:
      return false
    }
  }

  /// Fragment wejścia z uzbrojonymi modyfikatorami: najpierw C0 z Ctrl, potem ESC-prefiks z Cmd (odwrotnie
  /// Ctrl zjadłby ESC). Pierwszy fragment rozbraja oba — także taki, na który modyfikator nie działa.
  /// The emulator's focus report is no key: it passes unchanged and leaves the modifiers armed for the next key, so
  /// hiding or showing the keyboard between Ctrl and its letter costs nothing.
  public mutating func apply(_ chunk: String) -> String {
    guard isArmed, !TerminalControlBytes.focusReports.contains(chunk) else { return chunk }
    var data = ctrl ? TerminalControlBytes.control(chunk) : chunk
    if cmd { data = TerminalControlBytes.meta(data) }
    disarm()
    return data
  }

  /// Wklejka to nie klawisz: gasi modyfikatory, zanim poleci (jednoznakowy schowek nie stanie się bajtem
  /// sterującym).
  public mutating func disarm() {
    ctrl = false
    cmd = false
  }
}

/// The terminal's keyboard button: what it does now. The key bar shows it, or the window's vertical bar where there is
/// one.
enum TerminalKeyboardControl: Equatable, Sendable {
  /// No button: a hardware keyboard types, so there is no on-screen keyboard to hide.
  case absent
  /// The on-screen keyboard is up; the button hides it.
  case shown
  /// The on-screen keyboard is down; the button brings it up.
  case hidden

  var symbol: String { self == .shown ? "keyboard.chevron.compact.down" : TerminalBarKey.keyboard.symbol }
  var label: String { self == .shown ? UICopy.hideKeyboard : UICopy.showKeyboard }
}

/// Bar metrics: every key a target of at least 44 pt in one row. At `minimumWidth` or wider the keys share the width
/// equally; below it (most iPhones in portrait) they keep 44 pt and the row scrolls sideways. A key DRAWS smaller
/// than its touch target: the background is inset by `keyInsetY` and `keyInsetX`, the target is 44 pt.
public enum TerminalKeyBarMetrics {
  public static let target: CGFloat = 44
  public static let spacing: CGFloat = 2
  public static let inset: CGFloat = 2
  /// Wcięcie tła klawisza w jego celu dotyku (góra i dół, boki): widoczny klawisz ma 36 pt wysokości.
  public static let keyInsetY: CGFloat = 4
  public static let keyInsetX: CGFloat = 2
  /// Najwęższy telefon z iOS 26 (iPhone SE 2./3. generacji) — 375 pt.
  public static let narrowestPhone: CGFloat = 375

  /// The width that fits `keys` keys at their minimum.
  public static func minimumWidth(keys: Int) -> CGFloat {
    let count = CGFloat(keys)
    return count * target + (count - 1) * spacing + 2 * inset
  }

  /// A bar narrower than `minimumWidth` scrolls its keys sideways; a wider one fits them and does not scroll.
  public static func needsScrolling(width: CGFloat, keys: Int) -> Bool { width < minimumWidth(keys: keys) }
}

#if os(iOS)
import UIKit

/// Pasek klawiszy na dole ekranu terminala (nad klawiaturą ekranową przez `keyboardLayoutGuide` — to robi
/// ekran). Klawisze wysyłające i akcje idą do `onKey`, pad do `onArrow`.
/// Tło paska = tło terminala: pasek czyta się jako część ekranu, nie osobna belka.
/// The keys sit in a horizontal scroll view: below `TerminalKeyBarMetrics.minimumWidth` they keep their 44 pt targets
/// and the row scrolls (no indicator); at that width or wider they share the bar and the row does not scroll.
/// "Paste" is a plain key that reads the clipboard in the screen, like "Paste" in "⋯", not a system
/// `UIPasteControl`: on the phone that control can stop drawing and taking taps for the rest of the process
/// (a new terminal gets a dead one too, only an app restart brings it back), and nothing in the app can see it.
final class TerminalKeyBar: UIView {
  var onKey: ((TerminalBarKey) -> Void)?
  /// The pad's arrows (``TerminalArrowPadView/onArrow``): `false` ends its series and its touch.
  var onArrow: ((PadDirection) -> Bool)? {
    get { pad.onArrow }
    set { pad.onArrow = newValue }
  }

  private let scroller = TerminalKeyBarScrollView()
  private let stack = UIStackView()
  private var buttons: [TerminalBarKey: UIButton] = [:]
  /// Podpowiedź „Historia (⌘Y)” po najechaniu kursorem: ten sam skrót działa z klawiatury sprzętowej.
  private var historyTip: ShortcutTipTracker?
  let pad = TerminalArrowPadView()

  init() {
    super.init(frame: .zero)
    build()
    // A step on the flat path, where no trait change comes: the key glyphs take the new size.
    Fonts.follow(self) { [weak self] in
      guard let self else { return }
      for button in self.buttons.values {
        button.configuration?.preferredSymbolConfigurationForImage = TerminalKeyBar.symbolConfiguration
      }
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("init(coder:) nieużywany") }

  private func build() {
    backgroundColor = Palette.background
    accessibilityIdentifier = "terminal.keyBar"
    isAccessibilityElement = false
    accessibilityLabel = UICopy.terminalKeyBar
    stack.axis = .horizontal
    stack.distribution = .fillEqually
    stack.spacing = TerminalKeyBarMetrics.spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    buildScroller()
    scroller.addSubview(stack)
    let content = scroller.contentLayoutGuide
    let frame = scroller.frameLayoutGuide
    let inset = TerminalKeyBarMetrics.inset
    // The row fills the bar while every key keeps its 44 pt; when it cannot, it stays at the keys' minimum and
    // scrolls. The height follows the keys: the scroll view adds none of its own.
    let fill = stack.widthAnchor.constraint(equalTo: frame.widthAnchor, constant: -2 * inset)
    fill.priority = .required - 1
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: content.topAnchor, constant: inset),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -inset),
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: inset),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -inset),
      stack.heightAnchor.constraint(equalTo: frame.heightAnchor, constant: -2 * inset),
      stack.widthAnchor.constraint(greaterThanOrEqualTo: frame.widthAnchor, constant: -2 * inset),
      fill,
      stack.heightAnchor.constraint(greaterThanOrEqualToConstant: TerminalKeyBarMetrics.target),
    ])
    for key in TerminalBarKey.allCases {
      let item: UIView
      switch key {
      case .pad:
        pad.accessibilityIdentifier = "terminal.key.pad"
        item = pad
      default:
        let button = makeButton(key)
        buttons[key] = button
        if key == .history {
          historyTip = ShortcutTipTracker(view: button, line: ShortcutTipLine(UICopy.terminalSelectOutput, .terminalHistory))
        }
        item = button
      }
      let width = item.widthAnchor.constraint(greaterThanOrEqualToConstant: TerminalKeyBarMetrics.target)
      // Below required: a hidden arranged item gets the stack's own required zero width. Shown, the key is as wide as
      // the others, which are at least the target.
      if key == .keyboard { width.priority = .required - 1 }
      width.isActive = true
      stack.addArrangedSubview(item)
    }
  }

  private func buildScroller() {
    scroller.translatesAutoresizingMaskIntoConstraints = false
    scroller.showsHorizontalScrollIndicator = false
    scroller.showsVerticalScrollIndicator = false
    scroller.alwaysBounceHorizontal = false
    scroller.alwaysBounceVertical = false
    scroller.scrollsToTop = false
    // The screen places the bar; an automatic safe-area inset would make the row scroll vertically.
    scroller.contentInsetAdjustmentBehavior = .never
    // A key reacts at touch down, with no scroll delay; a drag that starts on a key still scrolls.
    scroller.delaysContentTouches = false
    scroller.mayBegin = { [weak self] point in self?.scrollMayBegin(at: point) ?? false }
    addSubview(scroller)
    NSLayoutConstraint.activate([
      scroller.topAnchor.constraint(equalTo: topAnchor),
      scroller.bottomAnchor.constraint(equalTo: bottomAnchor),
      scroller.leadingAnchor.constraint(equalTo: leadingAnchor),
      scroller.trailingAnchor.constraint(equalTo: trailingAnchor),
    ])
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // A row that fits neither scrolls nor bounces, so no drag on a key turns into a scroll.
    let keys = stack.arrangedSubviews.filter { !$0.isHidden }.count
    let scrolls = TerminalKeyBarMetrics.needsScrolling(width: bounds.width, keys: keys)
    if scroller.isScrollEnabled != scrolls { scroller.isScrollEnabled = scrolls }
  }

  /// Whether a drag that starts at `point` (in the bar's coordinates) may scroll the row: never from the arrow pad,
  /// whose drag sends the arrows.
  func scrollMayBegin(at point: CGPoint) -> Bool {
    !pad.convert(pad.bounds, to: self).contains(point)
  }

  private func makeButton(_ key: TerminalBarKey) -> UIButton {
    var configuration = UIButton.Configuration.filled()
    configuration.image = UIImage(systemName: key.symbol)
    configuration.preferredSymbolConfigurationForImage = TerminalKeyBar.symbolConfiguration
    configuration.baseBackgroundColor = Palette.surface2
    configuration.baseForegroundColor = Palette.text
    configuration.cornerStyle = .fixed
    configuration.background.roundCorners(Radius.inner)
    configuration.background.backgroundInsets = TerminalKeyBar.keyInsets
    let button = UIButton(configuration: configuration, primaryAction: UIAction { [weak self] _ in
      self?.onKey?(key)
    })
    button.accessibilityIdentifier = "terminal.key.\(key.rawValue)"
    button.accessibilityLabel = key.label
    button.accessibilityHint = key.hint
    return button
  }

  /// Stan modyfikatorów: odwrócone kolory (PWA `aria-pressed`) i „uzbrojony" dla czytnika.
  func show(_ modifiers: TerminalModifiers) {
    for (key, armed) in [(TerminalBarKey.ctrl, modifiers.ctrl), (.cmd, modifiers.cmd)] {
      guard let button = buttons[key] else { continue }
      var configuration = button.configuration
      configuration?.baseBackgroundColor = armed ? Palette.text : Palette.surface2
      configuration?.baseForegroundColor = armed ? Palette.background : Palette.text
      button.configuration = configuration
      button.isSelected = armed
      button.accessibilityTraits = armed ? [.button, .selected] : .button
      button.accessibilityValue = armed ? UICopy.terminalKeyArmed : nil
    }
  }

  /// The Keyboard key names what it does and is filled blue while the on-screen keyboard shows, like Keyboard in the
  /// session's floating row; `.absent` takes it out of the row (the window's vertical bar has the button).
  func show(_ keyboard: TerminalKeyboardControl) {
    guard let button = buttons[.keyboard] else { return }
    let absent = keyboard == .absent
    if button.isHidden != absent {
      button.isHidden = absent
      setNeedsLayout()
    }
    guard !absent else { return }
    let shown = keyboard == .shown
    button.configuration?.image = UIImage(systemName: keyboard.symbol)
    button.configuration?.baseBackgroundColor = shown ? Palette.new : Palette.surface2
    button.configuration?.baseForegroundColor = shown ? Palette.onState : Palette.text
    button.accessibilityLabel = keyboard.label
    button.accessibilityTraits = shown ? [.button, .selected] : .button
  }

  /// Historia bez punktu wpięcia (ekran bez `onHistory`) jest wygaszona — nigdy martwy przycisk.
  func setHistoryEnabled(_ enabled: Bool) {
    buttons[.history]?.isEnabled = enabled
  }

  func button(_ key: TerminalBarKey) -> UIButton? { buttons[key] }

  /// Glif klawisza: o stopień mniejszy niż tekst (`subheadline`), jak ikony paska nawigacji. On the flat path the
  /// style's font at the model's size, read again after a step.
  static var symbolConfiguration: UIImage.SymbolConfiguration {
    TextStyleScaling.isFlat
      ? UIImage.SymbolConfiguration(font: Fonts.text(.subheadline))
      : UIImage.SymbolConfiguration(textStyle: .subheadline)
  }

  static let keyInsets = NSDirectionalEdgeInsets(
    top: TerminalKeyBarMetrics.keyInsetY, leading: TerminalKeyBarMetrics.keyInsetX,
    bottom: TerminalKeyBarMetrics.keyInsetY, trailing: TerminalKeyBarMetrics.keyInsetX)
}

/// The bar keeps every horizontal move that starts on it, the arrow pad's included, also where its keys fit and do
/// not scroll: the window's swipe gives way to it.
extension TerminalKeyBar: PanelSwipeMotionOwner {
  func panelSwipeClaim(at point: CGPoint) -> PanelSwipe.MotionClaim? { .owner }
}

/// The bar's scroll view: its pan does not begin where the bar says no (the arrow pad), and a drag that starts on a
/// key button may scroll (by default a scroll view leaves a control's touch alone once it went to the control).
private final class TerminalKeyBarScrollView: UIScrollView {
  var mayBegin: ((CGPoint) -> Bool)?

  override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
    guard gestureRecognizer === panGestureRecognizer, let mayBegin, let bar = superview else {
      return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    // Where the finger went down, not where it is now: the pan begins only after it moved.
    let now = panGestureRecognizer.location(in: self)
    let moved = panGestureRecognizer.translation(in: self)
    let start = convert(CGPoint(x: now.x - moved.x, y: now.y - moved.y), to: bar)
    return mayBegin(start) && super.gestureRecognizerShouldBegin(gestureRecognizer)
  }

  override func touchesShouldCancel(in view: UIView) -> Bool {
    view is UIControl ? true : super.touchesShouldCancel(in: view)
  }
}

#endif

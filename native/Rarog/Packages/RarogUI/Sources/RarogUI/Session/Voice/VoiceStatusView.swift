#if os(iOS)
import UIKit

// The dictation status row under the field; the mic is in `VoiceButtons.swift`. Owner: dictation.

/// Wiersz stanu dyktowania między polem a rzędem kontrolek: kropka i jedno zdanie (+ „Ustawienia"
/// przy odmowie zgody na mikrofon albo na rozpoznawanie mowy, `VoiceNotice.opensSettings`). Pojawia się nad przyciskami, więc kciuk zastaje mikrofon i „Wyślij" tam,
/// gdzie były. Do czytnika idzie ZMIANA STANU (ogłoszenie), nie każde tyknięcie licznika.
/// While dictation records, the wave after the sentence draws the level (`VoiceWaveView`).
/// The voice conversation shows its state in the same row; one owner at a time (`VoiceStatusOwner`).
@MainActor
final class VoiceStatusView: UIView {
  /// Bok kropki; kółko, więc promień to połowa boku (poza skalą `Radius`, jak kapsuły).
  private static let dotSide: CGFloat = 8
  private let dot = UIView()
  private let label = UILabel()
  private let settings = UIButton(type: .system)
  private let wave = VoiceWaveView()
  /// The space before the wave and its width; both zero while it is hidden, so the row lays out as without it.
  private var waveGap: NSLayoutConstraint!
  private var waveWidth: NSLayoutConstraint!
  private var level: CGFloat = 0
  /// The dot breathes with the voice conversation's level.
  private var pulsing = false
  /// The wave draws dictation's level: dictation owns the row and records.
  private var waving = false
  /// Dictation's state; shown unless the voice conversation owns the row (`VoiceStatusOwner`).
  private var dictation = VoiceView()
  /// The voice conversation's state (`SessionViewController+VoiceAgent.swift`); `nil` = none.
  private(set) var agent: VoiceAgentIndicator?

  var onSettings: (() -> Void)?
  /// The end sentence of the conversation was dismissed (tap on the row, field edit): its owner forgets it.
  var onAgentNoticeDismissed: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    build()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) nieużywany")
  }

  private func build() {
    accessibilityIdentifier = "composer.voice"
    dot.layer.cornerRadius = Self.dotSide / 2
    dot.isAccessibilityElement = false
    label.font = Fonts.text(.footnote)
    label.adjustsFontForContentSizeCategory = true
    label.textColor = Palette.muted
    label.numberOfLines = 0
    label.accessibilityIdentifier = "composer.voice.status"
    var config = UIButton.Configuration.plain()
    config.title = UICopy.voiceSettings
    config.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
    settings.configuration = config
    // The title font comes from the button's own traits: without them the font has the system's text size, not the
    // size set on the scene. A size change (a trait change, or a step on the flat path) asks for a new configuration.
    settings.configurationUpdateHandler = { button in
      guard var config = button.configuration else { return }
      let font = Fonts.text(.footnote, traits: button.traitCollection)
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
        var next = attributes
        next.font = font
        return next
      }
      button.configuration = config
    }
    settings.registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (button: UIButton, _) in
      button.setNeedsUpdateConfiguration()
    }
    Fonts.follow(self) { [weak self] in
      self?.label.font = Fonts.text(.footnote)
      self?.settings.setNeedsUpdateConfiguration()
    }
    settings.accessibilityIdentifier = "composer.voice.settings"
    settings.accessibilityHint = UICopy.voiceSettingsHint
    settings.addAction(UIAction { [weak self] _ in self?.onSettings?() }, for: .primaryActionTriggered)

    for view in [dot, label, wave, settings] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    settings.setContentCompressionResistancePriority(.required, for: .horizontal)
    settings.setContentHuggingPriority(.required, for: .horizontal)
    waveGap = wave.leadingAnchor.constraint(equalTo: label.trailingAnchor)
    waveWidth = wave.widthAnchor.constraint(equalToConstant: 0)
    wave.isHidden = true
    NSLayoutConstraint.activate([
      dot.widthAnchor.constraint(equalToConstant: Self.dotSide),
      dot.heightAnchor.constraint(equalToConstant: Self.dotSide),
      dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      dot.centerYAnchor.constraint(equalTo: label.firstBaselineAnchor, constant: -4),
      label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
      label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
      // On the first line, like the dot; no top or bottom, so the wave never sets the row's height.
      wave.centerYAnchor.constraint(equalTo: dot.centerYAnchor),
      wave.heightAnchor.constraint(equalToConstant: VoiceWave.height),
      waveGap,
      waveWidth,
      settings.leadingAnchor.constraint(greaterThanOrEqualTo: wave.trailingAnchor, constant: 4),
      settings.trailingAnchor.constraint(equalTo: trailingAnchor),
      settings.centerYAnchor.constraint(equalTo: label.centerYAnchor),
    ])
    // Weaker than the label's hugging: the label keeps its text's width and the wave follows the sentence.
    let tight = wave.trailingAnchor.constraint(equalTo: trailingAnchor)
    tight.priority = UILayoutPriority(UILayoutPriority.defaultLow.rawValue - 1)
    tight.isActive = true
    isHidden = true
    // A tap dismisses the end sentence of the voice conversation (dictation's notices go with a field edit).
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    NotificationCenter.default.addObserver(
      self, selector: #selector(reduceMotionChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
  }

  /// Rysuje stan; `text` puste chowa wiersz.
  func render(_ view: VoiceView) {
    dictation = view
    apply()
  }

  /// The state of the voice conversation; while it runs it owns the row.
  func renderAgent(_ indicator: VoiceAgentIndicator?) {
    agent = indicator
    apply()
  }

  /// The field was edited: dictation's notice goes, and so does the end sentence of the conversation; the state of
  /// a running conversation stays (`VoiceStatusOwner.afterEdit`).
  func noticeEdit() {
    dictation = VoiceView()
    let kept = VoiceStatusOwner.afterEdit(agent)
    if kept != agent {
      agent = kept
      onAgentNoticeDismissed?()
    }
    apply()
  }

  private func apply() {
    let dictationText = UICopy.voiceStatus(dictation)
    switch VoiceStatusOwner.pick(dictationText: dictationText, agent: agent) {
    case .none:
      label.text = ""
      isHidden = true
      settings.isHidden = true
      pulsing = false
      waving = false
    case .dictation:
      label.text = dictationText
      isHidden = false
      settings.isHidden = dictation.notice?.opensSettings != true
      // Kolor niesie znaczenie: czerwień „nagrywam" i błąd, bursztyn „coś się dzieje", szarość reszta.
      dot.backgroundColor =
        if dictation.notice?.isError == true { Palette.err }
        else if dictation.phase == .recording { Palette.err }
        else if dictation.phase == .idle { Palette.muted2 }
        else { Palette.wait }
      // The wave carries dictation's level; the dot stays still in its colour.
      pulsing = false
      waving = dictation.phase == .recording
    case let .voiceAgent(indicator):
      label.text = UICopy.voiceAgentStatus(indicator)
      isHidden = false
      settings.isHidden = !indicator.opensSettings
      dot.backgroundColor = Self.color(indicator.tone)
      pulsing = indicator.motion != .none
      waving = false
    }
    if !pulsing, dot.transform != .identity {
      level = 0
      dot.transform = .identity
    }
    showWave(waving)
  }

  /// Shows or hides the wave; a wave that appears starts from silence (the still shape under Reduce Motion).
  private func showWave(_ visible: Bool) {
    guard wave.isHidden == visible else { return }
    wave.isHidden = !visible
    waveGap.constant = visible ? 8 : 0
    waveWidth.constant = visible ? VoiceWave.width : 0
    if visible {
      level = 0
      wave.show(level: 0, reduceMotion: UIAccessibility.isReduceMotionEnabled)
    }
  }

  /// `Palette` color of a conversation state (dot, filled button).
  static func color(_ tone: VoiceAgentIndicator.Tone) -> UIColor {
    switch tone {
    case .wait: Palette.wait
    case .run: Palette.run
    case .new: Palette.new
    case .err: Palette.err
    case .quiet: Palette.muted2
    }
  }

  /// The sound level (the frame's peak, 0…1) as the heights of the wave's bars, the only motion of dictation.
  /// Under Reduce Motion the bars stand still (`VoiceWave.heights`); the red dot and the sentence say it records.
  func level(_ peak: Float) {
    guard waving else { return }
    // Quick up, slow down: the bars do not flicker with every frame.
    let target = CGFloat(min(1, max(0, peak * 3)))
    level = max(target, level * 0.75)
    wave.show(level: level, reduceMotion: UIAccessibility.isReduceMotionEnabled)
  }

  /// The level of the voice conversation (already smoothed, 0…1) as the breath of the dot.
  func agentLevel(_ value: Double) {
    guard pulsing, agent?.isActive == true, !UIAccessibility.isReduceMotionEnabled else { return }
    level = CGFloat(value)
    show(level: level)
  }

  @objc private func tapped() {
    guard let agent, !agent.isActive else { return }
    self.agent = nil
    onAgentNoticeDismissed?()
    apply()
  }

  private func show(level: CGFloat) {
    let scale = 1 + level * 0.5
    UIView.animate(withDuration: 0.1, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
      self.dot.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
  }

  @objc private func reduceMotionChanged() {
    let reduceMotion = UIAccessibility.isReduceMotionEnabled
    if reduceMotion {
      level = 0
      dot.transform = .identity
    }
    if waving { wave.show(level: level, reduceMotion: reduceMotion) }
  }
}
#endif

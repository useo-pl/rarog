#if os(iOS)
import UIKit

// The dictation status row under the field; the mic is in `VoiceButtons.swift`, the running recording at the top of
// the field card (`DictationBandRow.swift`). Owner: dictation.

/// Wiersz stanu dyktowania między polem a rzędem kontrolek: kropka i jedno zdanie (+ „Ustawienia"
/// przy odmowie zgody na mikrofon albo na rozpoznawanie mowy, `VoiceNotice.opensSettings`). Pojawia się nad przyciskami, więc kciuk zastaje mikrofon i „Wyślij" tam,
/// gdzie były. Do czytnika idzie ZMIANA STANU (ogłoszenie), nie każde tyknięcie licznika.
/// The session's field gives it only the notices of an idle field; its running recording stands at the top of the field
/// card (`DictationBandRow`).
/// The voice conversation shows its state in the same row; one owner at a time (`VoiceStatusOwner`).
@MainActor
final class VoiceStatusView: UIView {
  /// Bok kropki; kółko, więc promień to połowa boku (poza skalą `Radius`, jak kapsuły).
  private static let dotSide: CGFloat = 8
  private let dot = UIView()
  private let label = UILabel()
  private let settings = UIButton(type: .system)
  private var level: CGFloat = 0
  /// The dot breathes with the voice conversation's level.
  private var pulsing = false
  /// Dictation's state; shown unless the voice conversation owns the row (`VoiceStatusOwner`).
  private var dictation = VoiceView()
  /// The voice conversation's state (`SessionViewController+VoiceAgent.swift`); `nil` = none.
  private(set) var agent: VoiceAgentIndicator?
  /// The field's recording runs in the band (`render(_:recordingInBand:)`).
  private var recordingInBand = false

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

    for view in [dot, label, settings] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    settings.setContentCompressionResistancePriority(.required, for: .horizontal)
    settings.setContentHuggingPriority(.required, for: .horizontal)
    NSLayoutConstraint.activate([
      dot.widthAnchor.constraint(equalToConstant: Self.dotSide),
      dot.heightAnchor.constraint(equalToConstant: Self.dotSide),
      dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
      dot.centerYAnchor.constraint(equalTo: label.firstBaselineAnchor, constant: -4),
      label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 8),
      label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
      label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
      settings.leadingAnchor.constraint(greaterThanOrEqualTo: label.trailingAnchor, constant: 4),
      settings.trailingAnchor.constraint(equalTo: trailingAnchor),
      settings.centerYAnchor.constraint(equalTo: label.centerYAnchor),
    ])
    isHidden = true
    // A tap dismisses the end sentence of the voice conversation (dictation's notices go with a field edit).
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
    NotificationCenter.default.addObserver(
      self, selector: #selector(reduceMotionChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil)
  }

  /// Rysuje stan; `text` puste chowa wiersz.
  /// `recordingInBand`: the field's recording stands in the field card's band, so the row stays hidden, also over an
  /// end sentence of an earlier voice conversation, which would otherwise show beside the recording.
  func render(_ view: VoiceView, recordingInBand: Bool = false) {
    dictation = view
    self.recordingInBand = recordingInBand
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
    switch VoiceStatusOwner.pick(dictationText: dictationText, agent: agent, recordingInBand: recordingInBand) {
    case .none:
      label.text = ""
      isHidden = true
      settings.isHidden = true
      pulsing = false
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
      pulsing = false
    case let .voiceAgent(indicator):
      label.text = UICopy.voiceAgentStatus(indicator)
      isHidden = false
      settings.isHidden = !indicator.opensSettings
      dot.backgroundColor = Self.color(indicator.tone)
      pulsing = indicator.motion != .none
    }
    if !pulsing, dot.transform != .identity {
      level = 0
      dot.transform = .identity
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
    guard UIAccessibility.isReduceMotionEnabled else { return }
    level = 0
    dot.transform = .identity
  }
}
#endif

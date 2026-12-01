#if os(iOS)
import UIKit

// The status row of a running voice conversation: the first line of the field card, in the activity row's place
// (`ComposerView.installTopLine`, `SessionViewController+FootActivity`). Owner: voice agent.

/// A dot and one sentence in the state's tone (`VoiceAgentIndicator`), on the activity row's geometry: the dot in the
/// glyph's 16 pt column 14 pt from the card's edge, the sentence in medium footnote, one line. The dot breathes with
/// the level of whoever speaks; with Reduce Motion it stands and the tone and the sentence carry the state. Hidden
/// while no conversation runs; the end sentence stands under the field (`VoiceAgentLine`).
@MainActor
final class VoiceAgentStatusRow: UIView {
  /// Side of the dot; a circle, so its radius is half the side (outside the `Radius` scale, like capsules).
  private static let dotSide: CGFloat = 8
  private let dot = UIView()
  private let label = UILabel()
  private(set) var indicator: VoiceAgentIndicator?
  /// Reduce Motion from the system; tests replace the reading.
  var reduceMotion: () -> Bool = { UIAccessibility.isReduceMotionEnabled }

  override init(frame: CGRect) {
    super.init(frame: frame)
    build()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  private func build() {
    accessibilityIdentifier = "composer.voiceAgent.row"
    dot.layer.cornerRadius = Self.dotSide / 2
    dot.isAccessibilityElement = false
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 1
    label.lineBreakMode = .byTruncatingTail
    label.accessibilityTraits = [.staticText, .updatesFrequently]
    // The same identifier as the dictation row's sentence: UI tests find the conversation's state by it, and the two
    // never show a running conversation at once.
    label.accessibilityIdentifier = "composer.voice.status"
    applyFont()
    Fonts.follow(self) { [weak self] in self?.applyFont() }

    let column = UIView()
    column.isAccessibilityElement = false
    for view in [column, dot, label] {
      view.translatesAutoresizingMaskIntoConstraints = false
    }
    addSubview(column)
    column.addSubview(dot)
    addSubview(label)
    // The band's height comes from the activity row under this one (`installTopLine`): the content sits at the centre
    // of the activity row's line (6 pt over it, 2 pt under) and gives way rather than push the band.
    label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    NSLayoutConstraint.activate([
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
      column.widthAnchor.constraint(equalToConstant: 16),
      column.topAnchor.constraint(equalTo: label.topAnchor),
      column.bottomAnchor.constraint(equalTo: label.bottomAnchor),
      dot.widthAnchor.constraint(equalToConstant: Self.dotSide),
      dot.heightAnchor.constraint(equalToConstant: Self.dotSide),
      dot.centerXAnchor.constraint(equalTo: column.centerXAnchor),
      dot.centerYAnchor.constraint(equalTo: label.centerYAnchor),
      label.leadingAnchor.constraint(equalTo: column.trailingAnchor, constant: 6),
      label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
      label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
      label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
      label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
    ])
    isHidden = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(reduceMotionChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification,
      object: nil)
  }

  private func applyFont() {
    label.font = Fonts.text(.footnote, weight: .medium)
  }

  /// The state of a running conversation (`VoiceAgentLine.top`); `nil` hides the row.
  func render(_ indicator: VoiceAgentIndicator?) {
    self.indicator = indicator
    guard let indicator else {
      isHidden = true
      rest()
      return
    }
    let tone = VoiceStatusView.color(indicator.tone)
    label.text = UICopy.voiceAgentStatus(indicator)
    label.textColor = tone
    dot.backgroundColor = tone
    isHidden = false
    if indicator.motion == .none { rest() }
  }

  /// The conversation's level (already smoothed, 0…1) as the breath of the dot.
  func level(_ value: Double) {
    guard let indicator, indicator.motion != .none, !reduceMotion() else { return }
    let scale = 1 + CGFloat(min(1, max(0, value))) * 0.5
    UIView.animate(withDuration: 0.1, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
      self.dot.transform = CGAffineTransform(scaleX: scale, y: scale)
    }
  }

  /// The shown sentence, for the tests (`nil` = hidden).
  var sentence: String? { isHidden ? nil : label.text }

  private func rest() {
    if dot.transform != .identity { dot.transform = .identity }
  }

  @objc private func reduceMotionChanged() {
    if reduceMotion() { rest() }
  }
}
#endif

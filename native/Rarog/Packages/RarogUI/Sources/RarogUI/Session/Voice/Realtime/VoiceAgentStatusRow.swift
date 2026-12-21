#if os(iOS)
import SwiftUI
import UIKit

// The status row of a running voice conversation: the first line of the field card, or the status pill beside the
// field's floating row, in the activity row's place (`ComposerView.installTopLine`,
// `SessionViewController+FootActivity`). Owner: voice agent.

/// A dot and one sentence in the state's tone (`VoiceAgentIndicator`; in the status pill the dot alone carries the
/// tone and the sentence is `muted`), on the activity row's geometry: the dot in the
/// glyph's 16 pt column 14 pt from the card's edge, the sentence in medium footnote, one line. The dot breathes with
/// the level of whoever speaks; with Reduce Motion it stands and the tone and the sentence carry the state. Hidden
/// while no conversation runs; the end sentence stands under the field (`VoiceAgentLine`). In the conversation's last
/// minutes the time left stands at the trailing edge (`VoiceAgentRowTimeLeft`, drawn by the system timer); the
/// sentence gives way to it on the same line, so the row keeps its height.
@MainActor
final class VoiceAgentStatusRow: UIView, FieldStatusLine {
  /// Side of the dot; a circle, so its radius is half the side (outside the `Radius` scale, like capsules).
  private static let dotSide: CGFloat = 8
  private let dot = UIView()
  private let label = UILabel()
  /// The time left, a SwiftUI view for the system timer; it reads the microphone's model itself, so the time appears at
  /// the threshold's report without a call from the screen.
  private let time = UIHostingController(rootView: VoiceAgentRowTimeLeft(model: nil, endsAt: { nil }))
  /// The conversation whose end the time reads.
  private weak var timeOwner: AnyObject?
  private(set) var indicator: VoiceAgentIndicator?
  /// The row's geometry in the band and in the status pill (``fit(_:)``).
  private var bandFit: [NSLayoutConstraint] = []
  private var pillFit: [NSLayoutConstraint] = []
  private var place = FieldStatusFit.band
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
    time.sizingOptions = [.intrinsicContentSize]
    time.view.backgroundColor = .clear
    time.view.setContentHuggingPriority(.required, for: .horizontal)
    time.view.setContentCompressionResistancePriority(.required, for: .horizontal)
    time.view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    for view in [column, dot, label, time.view!] {
      view.translatesAutoresizingMaskIntoConstraints = false
    }
    addSubview(column)
    column.addSubview(dot)
    addSubview(label)
    addSubview(time.view)
    // The band's height comes from the activity row under this one (`installTopLine`): the content sits at the centre
    // of the activity row's line (6 pt over it, 2 pt under) and gives way rather than push the band.
    label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    // In the status pill the content sits at the pill's centre with the pill's sides, and the sentence holds its height
    // (the pill grows with it), since no activity row stands under it there.
    let band = FieldStatusFit.band
    let pill = FieldStatusFit.pill
    bandFit = [
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: band.side),
      time.view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -band.side),
      label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
    ]
    pillFit = [
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pill.side),
      time.view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pill.side),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
    ]
    NSLayoutConstraint.activate(bandFit)
    NSLayoutConstraint.activate([
      column.widthAnchor.constraint(equalToConstant: 16),
      column.topAnchor.constraint(equalTo: label.topAnchor),
      column.bottomAnchor.constraint(equalTo: label.bottomAnchor),
      dot.widthAnchor.constraint(equalToConstant: Self.dotSide),
      dot.heightAnchor.constraint(equalToConstant: Self.dotSide),
      dot.centerXAnchor.constraint(equalTo: column.centerXAnchor),
      dot.centerYAnchor.constraint(equalTo: label.centerYAnchor),
      label.leadingAnchor.constraint(equalTo: column.trailingAnchor, constant: 6),
      label.trailingAnchor.constraint(lessThanOrEqualTo: time.view.leadingAnchor, constant: -6),
      time.view.centerYAnchor.constraint(equalTo: label.centerYAnchor),
      time.view.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
      time.view.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
      label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
      label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
    ])
    isHidden = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(reduceMotionChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification,
      object: nil)
  }

  /// The row's geometry for where it stands: the field card's band or the status pill.
  func fit(_ layout: FieldStatusFit) {
    layout.swap(band: bandFit, pill: pillFit)
    place = layout
    label.setContentCompressionResistancePriority(layout == .pill ? .required : .defaultLow, for: .vertical)
    paintSentence()
  }

  /// In the band the sentence takes the state's tone. In the pill it takes `muted` and the dot alone carries the
  /// tone: on the pill's control fill the light theme's `run` and `wait` fall under 4.5:1.
  private func paintSentence() {
    guard let indicator else { return }
    label.textColor = place == .pill ? Palette.muted : VoiceStatusView.color(indicator.tone)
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
    label.text = UICopy.voiceAgentStatus(indicator)
    paintSentence()
    dot.backgroundColor = VoiceStatusView.color(indicator.tone)
    isHidden = false
    if indicator.motion == .none { rest() }
  }

  /// The microphone's model of the time left and the conversation this row shows (`owner`) with the reading of its
  /// end; the time stands while the model shows that end. The end is read when the time is drawn, not here: a
  /// conversation has none before it is ready, and readiness need not call this again. `nil` = no conversation.
  func timeLeft(_ model: VoiceAgentTimeLeft?, of owner: AnyObject?, endsAt: @escaping () -> Date?) {
    guard time.rootView.model !== model || timeOwner !== owner else { return }
    timeOwner = owner
    time.rootView = VoiceAgentRowTimeLeft(model: model, endsAt: endsAt)
  }

  /// The shown time's end, for the tests (`nil` = no time).
  var shownTimeLeft: Date? {
    guard !isHidden, let shown = time.rootView.model?.endsAt, shown == time.rootView.endsAt() else { return nil }
    return shown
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

/// The time left at the status row's trailing edge, in the row's tone of muted text, while the microphone's model
/// shows the end of the row's conversation; nothing otherwise. It reads the model in its own body, so the time
/// appears at the threshold's report and goes at the end without the screen.
struct VoiceAgentRowTimeLeft: View {
  let model: VoiceAgentTimeLeft?
  /// The end of the row's conversation now; `nil` before it is ready and after its end.
  let endsAt: () -> Date?

  var body: some View {
    if let shown = model?.endsAt, shown == endsAt() {
      VoiceAgentTimeLeftText(endsAt: shown)
        .foregroundStyle(Color(uiColor: Palette.muted))
        .fixedSize()
    }
  }
}
#endif

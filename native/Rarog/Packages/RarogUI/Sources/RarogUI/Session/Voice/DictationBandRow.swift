#if os(iOS)
import UIKit

// The status row of the field's recording: the first line of the field card, or the status pill beside the field's
// floating row, in the activity row's place (`ComposerView.installTopLine`, `SessionViewController+FootActivity`), like
// the voice conversation's status row.
// Its notices (a refused microphone with Settings, a failed stream, silence) stand under the field
// (`VoiceStatusView`). Owner: dictation.

/// A dot, one sentence and the wave on the activity row's geometry: the dot in the glyph's 16 pt column 14 pt from the
/// card's edge, the sentence in medium footnote, one line, the wave after it while it records. The dot says the phase
/// (red records, amber starts, reconnects or finishes); the wave draws the level's recent history (`VoiceWaveView`).
/// Hidden while the field does not record.
@MainActor
final class DictationBandRow: UIView, FieldStatusLine {
  /// Side of the dot; a circle, so its radius is half the side (outside the `Radius` scale, like capsules).
  private static let dotSide: CGFloat = 8
  private let dot = UIView()
  private let label = UILabel()
  let wave = VoiceWaveView()
  /// The space before the wave and its width; both zero while it is hidden.
  private var waveGap: NSLayoutConstraint!
  private var waveWidth: NSLayoutConstraint!
  /// The row's geometry in the band and in the status pill (``fit(_:)``).
  private var bandFit: [NSLayoutConstraint] = []
  private var pillFit: [NSLayoutConstraint] = []
  /// The shown recording; `nil` while the field does not record.
  private(set) var view: VoiceView?

  override init(frame: CGRect) {
    super.init(frame: frame)
    build()
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  private func build() {
    accessibilityIdentifier = "composer.dictation.row"
    dot.layer.cornerRadius = Self.dotSide / 2
    dot.isAccessibilityElement = false
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 1
    label.lineBreakMode = .byTruncatingTail
    label.textColor = Palette.muted
    label.accessibilityTraits = [.staticText, .updatesFrequently]
    // The identifier of the row under the field and of the voice conversation's row: UI tests find the recording's
    // state by it, and only one of the three shows a state at a time.
    label.accessibilityIdentifier = "composer.voice.status"
    applyFont()
    Fonts.follow(self) { [weak self] in self?.applyFont() }

    let column = UIView()
    column.isAccessibilityElement = false
    for view in [column, dot, label, wave] {
      view.translatesAutoresizingMaskIntoConstraints = false
    }
    addSubview(column)
    column.addSubview(dot)
    addSubview(label)
    addSubview(wave)
    // The band's height comes from the activity row under this one (`installTopLine`): the content sits at the centre
    // of the activity row's line (6 pt over it, 2 pt under) and gives way rather than push the band.
    label.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    waveGap = wave.leadingAnchor.constraint(equalTo: label.trailingAnchor)
    waveWidth = wave.widthAnchor.constraint(equalToConstant: 0)
    wave.isHidden = true
    // In the status pill the content sits at the pill's centre with the pill's sides, and the sentence holds its height
    // (the pill grows with it), since no activity row stands under it there.
    let band = FieldStatusFit.band
    let pill = FieldStatusFit.pill
    bandFit = [
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: band.side),
      label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 2),
      wave.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -band.side),
    ]
    pillFit = [
      column.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pill.side),
      label.centerYAnchor.constraint(equalTo: centerYAnchor),
      wave.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -pill.side),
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
      label.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
      label.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
      wave.centerYAnchor.constraint(equalTo: label.centerYAnchor),
      wave.heightAnchor.constraint(equalToConstant: VoiceWave.height),
      waveGap,
      waveWidth,
    ])
    isHidden = true
    NotificationCenter.default.addObserver(
      self, selector: #selector(reduceMotionChanged), name: UIAccessibility.reduceMotionStatusDidChangeNotification,
      object: nil)
  }

  /// The row's geometry for where it stands: the field card's band or the status pill.
  func fit(_ layout: FieldStatusFit) {
    layout.swap(band: bandFit, pill: pillFit)
    label.setContentCompressionResistancePriority(layout == .pill ? .required : .defaultLow, for: .vertical)
  }

  private func applyFont() {
    label.font = Fonts.text(.footnote, weight: .medium)
  }

  /// The field's recording; `nil` (or an idle view) hides the row.
  func render(_ next: VoiceView?) {
    guard let next, next.active else {
      view = nil
      isHidden = true
      showWave(false)
      return
    }
    view = next
    label.text = UICopy.voiceStatus(next)
    dot.backgroundColor = next.phase == .recording ? Palette.err : Palette.wait
    isHidden = false
    showWave(next.phase == .recording)
  }

  /// The shown sentence, for the tests (`nil` = hidden).
  var sentence: String? { isHidden ? nil : label.text }

  /// A microphone frame's peak (0…1) enters the wave on the right (`VoiceWaveView.push`); a peak under the silence
  /// threshold is a dot. Under Reduce Motion the wave stands still; the red dot and the sentence say it records.
  func level(_ peak: Float) {
    guard !wave.isHidden else { return }
    wave.push(peak: peak, reduceMotion: UIAccessibility.isReduceMotionEnabled)
  }

  /// Shows or hides the wave; a wave that appears starts from silence (the still picture under Reduce Motion).
  private func showWave(_ visible: Bool) {
    guard wave.isHidden == visible else { return }
    wave.isHidden = !visible
    waveGap.constant = visible ? 8 : 0
    waveWidth.constant = visible ? VoiceWave.width : 0
    if visible { wave.reset(reduceMotion: UIAccessibility.isReduceMotionEnabled) }
  }

  @objc private func reduceMotionChanged() {
    if !wave.isHidden { wave.reset(reduceMotion: UIAccessibility.isReduceMotionEnabled) }
  }
}
#endif

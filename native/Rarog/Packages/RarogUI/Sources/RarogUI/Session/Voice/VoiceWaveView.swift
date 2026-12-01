import CoreGraphics
#if os(iOS)
import UIKit
#endif

// The dictation wave in the status row (`VoiceStatusView.swift`): eight bars that draw the recording's level.
// Owner: dictation.

/// The wave's geometry and the level → bar heights rule. Plain values without UIKit, so the logic tests on macOS
/// check the rule (`VoiceWaveTests`).
enum VoiceWave {
  /// The wave's shape: each bar's full height, the tallest one the wave's height. The bars keep these proportions
  /// as they rise and fall, so the wave reads as a voice, not as a meter.
  private static let shape: [CGFloat] = [6, 12, 18, 10, 14, 8, 12, 5]
  /// At silence each bar keeps this share of its full height.
  private static let floorShare: CGFloat = 0.35

  static var barCount: Int { shape.count }
  static let barWidth: CGFloat = 2.5
  static let gap: CGFloat = 2
  /// The tallest bar at a loud voice.
  static var height: CGFloat { shape.max() ?? 0 }
  static var width: CGFloat { CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * gap }

  /// Heights of the eight bars for a level (0 silence … 1 loud; clamped, an undefined level is silence). Under
  /// Reduce Motion the bars stand still at their full shape, whatever the level: the red dot and the sentence
  /// still say that it records.
  static func heights(level: CGFloat, reduceMotion: Bool) -> [CGFloat] {
    if reduceMotion { return shape.map { max(barWidth, $0) } }
    let clamped = level.isNaN ? 0 : min(1, max(0, level))
    let share = floorShare + (1 - floorShare) * clamped
    return shape.map { max(barWidth, $0 * share) }
  }
}

#if os(iOS)
/// The eight bars, centred on the view's vertical middle; `show(level:reduceMotion:)` sets their heights.
@MainActor
final class VoiceWaveView: UIView {
  private let bars: [UIView] = (0..<VoiceWave.barCount).map { _ in UIView() }
  private var heights = VoiceWave.heights(level: 0, reduceMotion: false)

  override init(frame: CGRect) {
    super.init(frame: frame)
    accessibilityIdentifier = "composer.voice.wave"
    // The sentence beside the wave says that it records; the bars only draw the level.
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    isUserInteractionEnabled = false
    alpha = 0.8
    for bar in bars {
      bar.backgroundColor = Palette.text2
      addSubview(bar)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  /// The bars' heights as laid out, left to right (for tests).
  var barHeights: [CGFloat] { bars.map(\.bounds.height) }

  /// Draws the level; a level change animates briefly, Reduce Motion sets the still shape at once.
  func show(level: CGFloat, reduceMotion: Bool) {
    let next = VoiceWave.heights(level: level, reduceMotion: reduceMotion)
    guard next != heights else { return }
    heights = next
    if reduceMotion || window == nil {
      layoutBars()
    } else {
      UIView.animate(withDuration: 0.1, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
        self.layoutBars()
      }
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layoutBars()
  }

  private func layoutBars() {
    let midY = bounds.midY
    for (index, bar) in bars.enumerated() {
      let height = heights[index]
      let x = CGFloat(index) * (VoiceWave.barWidth + VoiceWave.gap)
      bar.frame = CGRect(x: x, y: midY - height / 2, width: VoiceWave.barWidth, height: height)
      // A capsule: half of the shorter side, so a short bar at silence stays round too.
      bar.layer.cornerRadius = min(VoiceWave.barWidth, height) / 2
    }
  }
}
#endif

import CoreGraphics
import Foundation
#if os(iOS)
import UIKit
#endif

// The dictation wave in the recording's row at the top of the field card (`DictationBandRow.swift`): a moving history
// of the recording's level, like a voice memo. Each microphone frame adds a bar on the right and pushes the older bars
// one place left; a frame under the silence threshold is a dot, so silence reads as a flat line of dots.
// Owner: dictation.

/// The wave's geometry and the level → bar height rule. Plain values without UIKit, so the logic tests on macOS
/// check the rule (`VoiceWaveTests`).
enum VoiceWave {
  /// Bars in the history: with a frame every 100 ms (`PCMFramer`) the wave shows the last 1.4 seconds.
  static let barCount = 14
  static let barWidth: CGFloat = 2.5
  static let gap: CGFloat = 2
  /// The tallest bar, at a loud voice.
  static let height: CGFloat = 18
  /// A silent frame: a round dot as tall as the bar is wide.
  static var dot: CGFloat { barWidth }
  /// Distance between the left edges of two neighbouring bars; the history moves by it with every frame.
  static var pitch: CGFloat { barWidth + gap }
  static var width: CGFloat { CGFloat(barCount) * barWidth + CGFloat(barCount - 1) * gap }
  /// The frame peak under which the recorder hears no speech (`voiceSilencePeak`): the wave draws a dot there.
  static var silencePeak: Float { voiceSilencePeak }
  /// The level of a peak at the silence threshold: a voiced frame always stands taller than a dot.
  private static let voicedFloor: CGFloat = 0.1

  /// The level of a frame's peak (0…1): 0 under the silence threshold (and for an undefined peak); above it the
  /// loudness in decibels, from the threshold (`voicedFloor`) up to full scale (1), so quiet and loud speech both
  /// move the bars instead of a loud voice pinning them to the ceiling.
  static func level(peak: Float) -> CGFloat {
    guard !peak.isNaN, peak >= silencePeak else { return 0 }
    let decades = CGFloat(log10(min(1, peak) / silencePeak) / -log10(silencePeak))
    return min(1, voicedFloor + (1 - voicedFloor) * decades)
  }

  /// One bar's height for a level (0 silence … 1 loud; clamped, an undefined level is silence): the dot at silence,
  /// the wave's height at a loud voice.
  static func barHeight(level: CGFloat) -> CGFloat {
    let clamped = level.isNaN ? 0 : min(1, max(0, level))
    return dot + (height - dot) * clamped
  }

  /// The picture under Reduce Motion: the bars stand still in a voice-like shape, whatever the level; the red dot
  /// and the sentence still say that it records.
  static var still: [CGFloat] {
    let shape: [CGFloat] = [6, 12, 18, 10, 14, 8, 12, 5]
    return (0..<barCount).map { shape[$0 % shape.count] }
  }
}

/// The last `VoiceWave.barCount` levels, oldest first: `push(peak:)` drops the oldest and adds the newest on the right.
struct VoiceWaveHistory: Equatable {
  private(set) var levels = [CGFloat](repeating: 0, count: VoiceWave.barCount)

  mutating func push(peak: Float) {
    levels.removeFirst()
    levels.append(VoiceWave.level(peak: peak))
  }

  /// The bars' heights, left to right.
  var heights: [CGFloat] { levels.map(VoiceWave.barHeight(level:)) }
}

#if os(iOS)
/// The bars, centred on the view's vertical middle. `push(peak:reduceMotion:)` adds a frame on the right and slides
/// the older bars left; `reset(reduceMotion:)` starts over from silence (the still picture under Reduce Motion).
@MainActor
final class VoiceWaveView: UIView {
  /// The bars move inside this strip: a new frame lays them out one pitch to the right and slides the strip back.
  private let strip = UIView()
  private let bars: [UIView] = (0..<VoiceWave.barCount).map { _ in UIView() }
  private var history = VoiceWaveHistory()
  private var reduceMotion = false

  override init(frame: CGRect) {
    super.init(frame: frame)
    accessibilityIdentifier = "composer.voice.wave"
    // The sentence beside the wave says that it records; the bars only draw the level.
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    isUserInteractionEnabled = false
    clipsToBounds = true
    alpha = 0.8
    addSubview(strip)
    for bar in bars {
      bar.backgroundColor = Palette.text2
      strip.addSubview(bar)
    }
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) unused")
  }

  /// The bars' heights as laid out, left to right (for tests).
  var barHeights: [CGFloat] { bars.map(\.bounds.height) }

  /// Starts over: silence (all dots), or the still picture under Reduce Motion.
  func reset(reduceMotion: Bool) {
    self.reduceMotion = reduceMotion
    history = VoiceWaveHistory()
    strip.layer.removeAllAnimations()
    strip.transform = .identity
    layoutBars()
  }

  /// Adds a frame's peak on the right; the older bars slide one place left over the frame's time. Under Reduce
  /// Motion the picture stands still.
  func push(peak: Float, reduceMotion: Bool) {
    guard reduceMotion == self.reduceMotion else {
      reset(reduceMotion: reduceMotion)
      return
    }
    guard !reduceMotion else { return }
    history.push(peak: peak)
    strip.layer.removeAllAnimations()
    layoutBars()
    guard window != nil else { return }
    // The bars already stand at their new places; the strip starts one pitch to the right (where they stood before
    // the frame) and slides back, so the history moves evenly instead of jumping.
    strip.transform = CGAffineTransform(translationX: VoiceWave.pitch, y: 0)
    UIView.animate(withDuration: 0.1, delay: 0, options: [.curveLinear, .allowUserInteraction]) {
      self.strip.transform = .identity
    }
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    layoutBars()
  }

  private func layoutBars() {
    strip.bounds = bounds
    strip.center = CGPoint(x: bounds.midX, y: bounds.midY)
    let heights = reduceMotion ? VoiceWave.still : history.heights
    let midY = bounds.midY
    for (index, bar) in bars.enumerated() {
      let height = heights[index]
      let x = CGFloat(index) * VoiceWave.pitch
      bar.frame = CGRect(x: x, y: midY - height / 2, width: VoiceWave.barWidth, height: height)
      // A capsule: half of the shorter side, so a dot stays round.
      bar.layer.cornerRadius = min(VoiceWave.barWidth, height) / 2
    }
  }
}
#endif

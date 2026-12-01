import CoreGraphics
@testable import RarogUI
import Testing

// The dictation wave (`Session/Voice/VoiceWaveView.swift`): a moving history of the recording's level. Each frame adds
// a bar on the right and pushes the older ones left; a frame under the silence threshold is a dot. Relations only.

@Suite("dictation wave: a moving history of the level")
struct VoiceWaveTests {
  static let levels: [CGFloat] = stride(from: 0, through: 1, by: 0.05).map { CGFloat($0) }

  @Test("an empty history and pure silence draw only dots")
  func silenceIsDots() {
    var history = VoiceWaveHistory()
    #expect(history.heights.count == VoiceWave.barCount)
    #expect(history.heights.allSatisfy { $0 == VoiceWave.dot }, "a wave that just appeared")
    for _ in 0..<(VoiceWave.barCount * 2) {
      history.push(peak: 0)
      history.push(peak: VoiceWave.silencePeak / 2)
    }
    #expect(history.heights.allSatisfy { $0 == VoiceWave.dot }, "silence under the threshold: \(history.heights)")
  }

  @Test("a new level appears on the right and moves one bar left with every frame")
  func newLevelEntersOnTheRight() {
    var history = VoiceWaveHistory()
    history.push(peak: 0.2)
    let voiced = history.heights.last ?? 0
    #expect(voiced > VoiceWave.dot, "the newest bar is the rightmost one")
    #expect(history.heights.dropLast().allSatisfy { $0 == VoiceWave.dot }, "older bars stay silent")
    for step in 1..<VoiceWave.barCount {
      history.push(peak: 0)
      let heights = history.heights
      let index = VoiceWave.barCount - 1 - step
      #expect(heights[index] == voiced, "after \(step) frames the bar stands \(step) places from the right")
      #expect(heights.enumerated().allSatisfy { $0.offset == index || $0.element == VoiceWave.dot })
    }
    history.push(peak: 0)
    #expect(history.heights.allSatisfy { $0 == VoiceWave.dot }, "the bar leaves on the left")
  }

  @Test("a bar grows with the level, from the dot up to the wave's height, and never past it")
  func barFollowsTheLevel() {
    for (lower, higher) in zip(Self.levels, Self.levels.dropFirst()) {
      #expect(VoiceWave.barHeight(level: lower) <= VoiceWave.barHeight(level: higher), "\(lower) → \(higher)")
    }
    #expect(VoiceWave.barHeight(level: 0) == VoiceWave.dot)
    #expect(VoiceWave.barHeight(level: 1) == VoiceWave.height)
    #expect(VoiceWave.barHeight(level: 3) == VoiceWave.height, "clamped")
    #expect(VoiceWave.barHeight(level: -1) == VoiceWave.dot, "clamped")
    #expect(VoiceWave.barHeight(level: .nan) == VoiceWave.dot, "an undefined level is silence")
  }

  @Test("a peak at the silence threshold already draws a bar taller than a dot")
  func thresholdIsVoice() {
    #expect(VoiceWave.level(peak: VoiceWave.silencePeak) > 0)
    #expect(VoiceWave.level(peak: VoiceWave.silencePeak / 2) == 0)
    #expect(VoiceWave.level(peak: .nan) == 0)
    #expect(VoiceWave.level(peak: 5) == 1)
    #expect(VoiceWave.level(peak: 1) == 1)
  }

  @Test("louder speech stands taller, and speech short of full scale stays under the ceiling")
  func speechSpreadsOverTheHeight() {
    let peaks: [Float] = [0.02, 0.05, 0.1, 0.2, 0.3, 0.5]
    for (lower, higher) in zip(peaks, peaks.dropFirst()) {
      #expect(VoiceWave.level(peak: lower) < VoiceWave.level(peak: higher), "\(lower) → \(higher)")
    }
    #expect(VoiceWave.barHeight(level: VoiceWave.level(peak: 0.5)) < VoiceWave.height)
  }

  @Test("the still picture for Reduce Motion fits the wave and is not a flat line")
  func stillPicture() {
    let still = VoiceWave.still
    #expect(still.count == VoiceWave.barCount)
    #expect(still.allSatisfy { $0 >= VoiceWave.dot && $0 <= VoiceWave.height })
    #expect(Set(still).count > 1)
  }
}

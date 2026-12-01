import CoreGraphics
@testable import RarogUI
import Testing

// The dictation wave (`Session/Voice/VoiceWaveView.swift`): the recording's level as the heights of eight bars.
// Relations only: silence is the floor, a loud voice the ceiling, and the bars never move under Reduce Motion.

@Suite("dictation wave: level to bar heights")
struct VoiceWaveTests {
  static let levels: [CGFloat] = stride(from: 0, through: 1, by: 0.05).map { CGFloat($0) }

  @Test("eight bars at every level, with and without Reduce Motion")
  func eightBars() {
    for level in Self.levels + [-1, 2] {
      #expect(VoiceWave.heights(level: level, reduceMotion: false).count == VoiceWave.barCount)
      #expect(VoiceWave.heights(level: level, reduceMotion: true).count == VoiceWave.barCount)
    }
  }

  @Test("silence draws every bar at its floor, lower than any louder level")
  func silenceIsTheFloor() {
    let silence = VoiceWave.heights(level: 0, reduceMotion: false)
    let loud = VoiceWave.heights(level: 1, reduceMotion: false)
    for index in 0..<VoiceWave.barCount {
      #expect(silence[index] < loud[index], "bar \(index)")
      #expect(silence[index] >= VoiceWave.barWidth, "bar \(index) never thinner than it is wide")
    }
  }

  @Test("a loud voice raises the tallest bar to the wave's height and no bar past it")
  func loudIsTheCeiling() {
    let loud = VoiceWave.heights(level: 1, reduceMotion: false)
    #expect(loud.max() == VoiceWave.height)
    #expect(loud.allSatisfy { $0 <= VoiceWave.height })
  }

  @Test("every bar grows with the level and never shrinks")
  func monotonic() {
    for (lower, higher) in zip(Self.levels, Self.levels.dropFirst()) {
      let low = VoiceWave.heights(level: lower, reduceMotion: false)
      let high = VoiceWave.heights(level: higher, reduceMotion: false)
      for index in 0..<VoiceWave.barCount {
        #expect(low[index] <= high[index], "bar \(index) at \(lower) → \(higher)")
      }
    }
  }

  @Test("a level outside 0…1 is clamped; an undefined level is silence")
  func clamped() {
    #expect(VoiceWave.heights(level: -0.5, reduceMotion: false) == VoiceWave.heights(level: 0, reduceMotion: false))
    #expect(VoiceWave.heights(level: 3, reduceMotion: false) == VoiceWave.heights(level: 1, reduceMotion: false))
    #expect(VoiceWave.heights(level: .infinity, reduceMotion: false) == VoiceWave.heights(level: 1, reduceMotion: false))
    #expect(VoiceWave.heights(level: .nan, reduceMotion: false) == VoiceWave.heights(level: 0, reduceMotion: false))
  }

  @Test("under Reduce Motion the bars stand still at any level, inside the wave's height")
  func reduceMotionStandsStill() {
    let still = VoiceWave.heights(level: 0, reduceMotion: true)
    for level in Self.levels + [-1, 2, .nan] {
      #expect(VoiceWave.heights(level: level, reduceMotion: true) == still, "level \(level)")
    }
    #expect(still.allSatisfy { $0 >= VoiceWave.barWidth && $0 <= VoiceWave.height })
  }
}
